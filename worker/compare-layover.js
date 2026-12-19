// ─────────────────────────────────────────────────────────────────────────────
// Compare tab: layover lookup route for the seats-proxy worker.
//
// HOW TO ADD IT (Cloudflare dashboard → Workers → seats-proxy → Edit code):
//   1. Paste the "ROUTE" block below into handleRequest(), just ABOVE the line
//        // GET only below this point
//   2. Paste the "HELPERS" block at the very end of the script.
//   2b. Pass the event to handleRequest so the lookup can finish after the
//       response starts: handleRequest(event.request, event), and
//       async function handleRequest(request, ctx) {
//   3. Settings → Variables and Secrets → add a Secret named ANTHROPIC_KEY
//      holding a Claude API key (the same one as the Trips worker, or a new
//      key from platform.claude.com).
//   4. Deploy.
//
// What it does: POST /layover with the user's PIN and the connections at one
// airport. It checks the PIN the same way the app's lock screen does (the admin
// passcode, or an approved_users record), then asks Claude Sonnet 5.5, with web
// search, for each flight's terminal, how to get between terminals and how long
// that takes, and the lounges usable on each connection. Returns JSON.
// ─────────────────────────────────────────────────────────────────────────────


// ===== ROUTE (paste inside handleRequest, above "// GET only below this point") =====

  // -- POST /layover - Compare tab: terminals, switch time and lounges --
  if (path === "layover" && request.method === "POST") {
    var lb;
    try { lb = await request.json(); } catch(e) {
      return new Response(JSON.stringify({ error: "Invalid JSON" }), { status: 400, headers: CORS_HEADERS });
    }
    var pinOk = false;
    try { pinOk = await layoverPinOk(lb.pin); } catch(e) {}
    if (!pinOk) {
      return new Response(JSON.stringify({ error: "Not signed in" }), { status: 401, headers: CORS_HEADERS });
    }
    if (typeof ANTHROPIC_KEY === "undefined" || !ANTHROPIC_KEY) {
      return new Response(JSON.stringify({ error: "ANTHROPIC_KEY secret is not set on the worker" }), { status: 500, headers: CORS_HEADERS });
    }
    var airport = String(lb.airport || "").toUpperCase().replace(/[^A-Z]/g, "").slice(0, 3);
    var conns = Array.isArray(lb.connections) ? lb.connections.slice(0, 6) : [];
    if (airport.length !== 3 || !conns.length) {
      return new Response(JSON.stringify({ error: "airport and connections are required" }), { status: 400, headers: CORS_HEADERS });
    }
    // A lookup can take a minute or more, and the iPhone gives up on a request
    // that sends nothing for about 60 seconds. So answer at once and keep the
    // connection busy with a space every 10 seconds (JSON ignores leading
    // spaces), then send the result. Errors from here on come as {"error": ...}.
    var ts = new TransformStream(), w = ts.writable.getWriter(), enc = new TextEncoder();
    var beat = setInterval(function(){ w.write(enc.encode(" ")).catch(function(){}); }, 10000);
    w.write(enc.encode(" ")).catch(function(){});
    var job = layoverLookup(airport, conns)
      .then(function(result){ return JSON.stringify(result); },
            function(err){ return JSON.stringify({ error: "Lookup failed", detail: String(err && err.message || err) }); })
      .then(function(txt){ clearInterval(beat); return w.write(enc.encode(txt)).then(function(){ return w.close(); }); })
      .catch(function(){ clearInterval(beat); });
    if (ctx && ctx.waitUntil) ctx.waitUntil(job);
    return new Response(ts.readable, { headers: Object.assign({}, CORS_HEADERS, { "Cache-Control": "no-store, no-transform" }) });
  }

// ===== END ROUTE =====


// ===== HELPERS (paste at the end of the script) =====

// The app's lock screen accepts the admin passcode or a PIN on an
// approved_users record; this accepts the same two.
async function layoverPinOk(pin) {
  pin = String(pin || "");
  if (!/^\d{4}$/.test(pin)) return false;
  if (typeof AFSS_PASSCODE !== "undefined" && pin === AFSS_PASSCODE) return true;
  var res = await fetch("https://firestore.googleapis.com/v1/projects/afss-df164/databases/(default)/documents:runQuery?key=AIzaSyD9lN9LHSsofgb7iyanon6DIJ06L898Ews", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ structuredQuery: {
      from: [{ collectionId: "approved_users" }],
      where: { fieldFilter: { field: { fieldPath: "pin" }, op: "EQUAL", value: { stringValue: pin } } },
      limit: 1
    }})
  });
  if (!res.ok) return false;
  var rows = await res.json();
  return Array.isArray(rows) && rows.some(function(r){ return r.document; });
}

var LAYOVER_SYSTEM =
  "You research airport connections for a traveller comparing flights. Use web search to find current, " +
  "specific facts: which terminal each flight uses at the connecting airport on that date (from the airline " +
  "or airport's own pages where possible), how a passenger gets from the arriving terminal to the departing " +
  "terminal, and the passenger lounges the traveller can actually use on each connection.\n\n" +
  "Switch time is the realistic time to get from the arrival gate area to the departure gate area: walking, " +
  "trains or buses between terminals, and going through security again when that is required. Do NOT include " +
  "collecting bags or checking in again; the traveller handles that. If both flights use the same terminal, " +
  "the switch time is the walk (usually 5-15 minutes). Note immigration or preclearance only when the " +
  "connection requires it.\n\n" +
  "Lounges: list only lounges the traveller can reach on these connections: airside lounges in the terminal " +
  "or concourse the departing flight leaves from, plus any they pass on the way from the arrival gate to the " +
  "departure gate without leaving security. Skip terminals and concourses they will not go through. Include " +
  "lounges whoever runs them (airline, alliance, card or independent). For each, give the terminal, where it " +
  "is (near which gates or concourse), opening hours if published, and the ids of the connections it serves.\n\n" +
  "If you cannot confirm something, give your best estimate and say so in the note; use null only when you " +
  "have nothing. Keep text fields short.\n\n" +
  "Finish with ONLY one JSON object, no prose before or after it, in exactly this shape:\n" +
  "{\"airport\":\"EWR\",\"airportName\":\"Newark Liberty International\",\"connections\":[{\"id\":\"<id given>\"," +
  "\"arriveTerminal\":\"C\",\"departTerminal\":\"B\",\"sameTerminal\":false,\"howToSwitch\":\"AirTrain, then " +
  "security again\",\"switchMinutes\":45,\"note\":\"\"}],\"lounges\":[{\"name\":\"United Polaris Lounge\"," +
  "\"terminal\":\"C\",\"location\":\"Near gate C120\",\"hours\":\"5:00 AM - 11:00 PM\",\"connections\":[\"<id given>\"]}]}";

async function layoverLookup(airport, conns) {
  var lines = conns.map(function(c) {
    return "- id " + String(c.id || "").slice(0, 8) + ": arrive on " + String(c.arriveFlight || "?").slice(0, 12) +
      " from " + String(c.arriveFrom || "?").slice(0, 3) + " at " + String(c.arriveTime || "?").slice(0, 25) +
      " into " + String(c.arriveAirport || airport).slice(0, 3) +
      "; leave on " + String(c.departFlight || "?").slice(0, 12) + " from " + String(c.departAirport || airport).slice(0, 3) +
      " to " + String(c.departTo || "?").slice(0, 3) + " at " + String(c.departTime || "?").slice(0, 25);
  });
  var messages = [{ role: "user", content:
    "Connecting airport: " + airport + "\nConnections (times are local):\n" + lines.join("\n") +
    "\n\nFor each connection give the arriving and departing terminals, how to switch and the switch time. " +
    "Then list the lounges the traveller can use on each connection, and which connection ids each serves." }];

  var resp = null, containerId = null;
  for (var turn = 0; turn < 4; turn++) {
    var body = {
      model: "claude-sonnet-5-5",
      max_tokens: 16000,
      output_config: { effort: "medium" },
      fallbacks: "default",
      system: LAYOVER_SYSTEM,
      tools: [{ type: "web_search_20260318", name: "web_search", max_uses: 6 }],
      messages: messages
    };
    if (containerId) body.container = containerId;
    var r = await fetch("https://api.anthropic.com/v1/messages", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-api-key": ANTHROPIC_KEY,
        "anthropic-version": "2026-10-21",
        "anthropic-beta": "server-side-fallback-2026-07-01"
      },
      body: JSON.stringify(body)
    });
    if (!r.ok) throw new Error("Claude API " + r.status + ": " + (await r.text()).slice(0, 300));
    resp = await r.json();
    if (resp.container && resp.container.id) containerId = resp.container.id;
    if (resp.stop_reason !== "pause_turn") break;
    // The server-side search loop paused: send the turn back unchanged to resume.
    messages = messages.concat([{ role: "assistant", content: resp.content }]);
  }
  if (!resp) throw new Error("No response");
  if (resp.stop_reason === "refusal") throw new Error("Claude declined this lookup");
  if (resp.stop_reason === "pause_turn") throw new Error("Lookup took too many steps");

  // The answer is the JSON object in the text after the last search.
  var text = (resp.content || []).filter(function(b){ return b.type === "text"; })
    .map(function(b){ return b.text; }).join("");
  var a = text.indexOf("{"), z = text.lastIndexOf("}");
  if (a < 0 || z <= a) throw new Error("No JSON in Claude's answer");
  var parsed = JSON.parse(text.slice(a, z + 1));
  if (!parsed || !Array.isArray(parsed.connections)) throw new Error("Unexpected answer shape");
  if (!Array.isArray(parsed.lounges)) parsed.lounges = [];
  parsed.airport = airport;
  parsed.lookedUpAt = new Date().toISOString();
  return parsed;
}

// ===== END HELPERS =====
