// Seats.aero Proxy Worker (seats-proxy)
//
// Deployed by Cloudflare Workers Builds from this folder on every change to
// worker/ on main. Nothing secret is written here: every key, token and
// address below is a variable or secret set on the Worker in Cloudflare
// (Settings → Variables and Secrets), which deploys keep.
//
//   SEATS_API_KEY        Partner-Authorization key (award search, trips)
//   SEATS_CLIENT_ID      OAuth client ID
//   SEATS_CLIENT_SECRET  OAuth client secret
//   AFSS_PASSCODE        admin passcode
//   GITHUB_TOKEN         commits the upgrade data (/update-csv)
//   RESEND_API_KEY       sends the emails and texts
//   NOTIFY_PHONE         number for the email-to-text gateway
//   ADMIN_EMAIL          where access requests and update requests go

var CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization",
  "Access-Control-Expose-Headers": "x-ratelimit-remaining",
  "Content-Type": "application/json"
};

var PARTNER_PATHS = ["availability", "search", "routes", "trips"];

// The Firebase web key. Not a secret: the same key is in index.html.
var FIREBASE_KEY = "AIzaSyD9lN9LHSsofgb7iyanon6DIJ06L898Ews";
var FIRESTORE = "https://firestore.googleapis.com/v1/projects/afss-df164/databases/(default)/documents/";

addEventListener("fetch", function(event) {
  event.respondWith(handleRequest(event.request));
});

async function handleRequest(request) {
  if (request.method === "OPTIONS") {
    return new Response(null, { headers: CORS_HEADERS });
  }

  var url = new URL(request.url);
  var path = url.pathname.replace(/^\//, "");

  // -- POST /token - exchange code for access token --
  if (path === "token" && request.method === "POST") {
    var body;
    try { body = await request.json(); } catch(e) {
      return new Response(JSON.stringify({ error: "Invalid JSON" }), { status: 400, headers: CORS_HEADERS });
    }

    // Build form body manually - do NOT use URLSearchParams as it encodes
    // colons in seats:cid: and seats:cse: credentials as %3A which seats.aero rejects
    var formParts = [
      "grant_type=authorization_code",
      "code=" + (body.code || ""),
      "redirect_uri=" + encodeURIComponent(body.redirect_uri || ""),
      "client_id=" + SEATS_CLIENT_ID,
      "client_secret=" + SEATS_CLIENT_SECRET,
    ];
    if (body.state) formParts.push("state=" + encodeURIComponent(body.state || ""));
    var formBody = formParts.join("&");

    try {
      var tokenRes = await fetch("https://seats.aero/oauth2/token", {
        method: "POST",
        headers: {
          "Content-Type": "application/x-www-form-urlencoded",
          "Accept": "application/json"
        },
        body: formBody
      });
      var tokenText = await tokenRes.text();
      return new Response(tokenText, { status: tokenRes.status, headers: CORS_HEADERS });
    } catch(err) {
      return new Response(JSON.stringify({ error: "Token exchange failed", detail: err.message }), {
        status: 502, headers: CORS_HEADERS
      });
    }
  }

  // -- POST /verify - passcode check --
  if (path === "verify" && request.method === "POST") {
    var body;
    try { body = await request.json(); } catch(e) {
      return new Response(JSON.stringify({ ok: false }), { status: 400, headers: CORS_HEADERS });
    }
    var ok = (body.passcode === AFSS_PASSCODE);
    return new Response(JSON.stringify({ ok: ok }), {
      status: ok ? 200 : 401,
      headers: CORS_HEADERS
    });
  }

  // -- POST /refresh - refresh access token --
  if (path === "refresh" && request.method === "POST") {
    var body;
    try { body = await request.json(); } catch(e) {
      return new Response(JSON.stringify({ error: "Invalid JSON" }), { status: 400, headers: CORS_HEADERS });
    }

    var refreshParts = [
      "grant_type=refresh_token",
      "refresh_token=" + encodeURIComponent(body.refresh_token || ""),
      "client_id=" + SEATS_CLIENT_ID,
      "client_secret=" + SEATS_CLIENT_SECRET
    ];

    try {
      var refreshRes = await fetch("https://seats.aero/oauth2/token", {
        method: "POST",
        headers: {
          "Content-Type": "application/x-www-form-urlencoded",
          "Accept": "application/json"
        },
        body: refreshParts.join("&")
      });
      var refreshText = await refreshRes.text();
      return new Response(refreshText, { status: refreshRes.status, headers: CORS_HEADERS });
    } catch(err) {
      return new Response(JSON.stringify({ error: "Refresh failed", detail: err.message }), {
        status: 502, headers: CORS_HEADERS
      });
    }
  }

  // -- POST /update-csv - commit fresh CSV to GitHub --
  if (path === "update-csv" && request.method === "POST") {
    try {
      var body = await request.json();
      var csvContent = body.content || "";

      // Get current file SHA (required for update)
      var shaRes = await fetch("https://api.github.com/repos/ErikHardin/flights/contents/PNPZ_Data_PZ.csv", {
        headers: {
          "Authorization": "Bearer " + GITHUB_TOKEN,
          "Accept": "application/vnd.github+json",
          "User-Agent": "AFSS-App"
        }
      });
      var shaData = await shaRes.json();
      var sha = shaData.sha || "";

      // Base64 encode the CSV content
      var encoded = btoa(unescape(encodeURIComponent(csvContent)));

      // Commit the file
      var commitRes = await fetch("https://api.github.com/repos/ErikHardin/flights/contents/PNPZ_Data_PZ.csv", {
        method: "PUT",
        headers: {
          "Authorization": "Bearer " + GITHUB_TOKEN,
          "Accept": "application/vnd.github+json",
          "Content-Type": "application/json",
          "User-Agent": "AFSS-App"
        },
        body: JSON.stringify({
          message: "Update PNPZ data " + new Date().toISOString(),
          content: encoded,
          sha: sha
        })
      });
      var commitData = await commitRes.json();
      if (commitRes.status === 200 || commitRes.status === 201) {
        return new Response(JSON.stringify({ ok: true }), { headers: CORS_HEADERS });
      } else {
        return new Response(JSON.stringify({ ok: false, error: commitData }), { status: 500, headers: CORS_HEADERS });
      }
    } catch(err) {
      return new Response(JSON.stringify({ ok: false, error: err.message }), { status: 502, headers: CORS_HEADERS });
    }
  }

  // -- POST /notify-registration - notify admin of new registration request --
  if (path === "notify-registration" && request.method === "POST") {
    try {
      var body = await request.json();
      var smsEmail = NOTIFY_PHONE + "@vtext.com";
      var approveUrl = url.origin + "/approve-user?id=" + encodeURIComponent(body.userId) + "&token=" + AFSS_PASSCODE;
      var emailBody = "New access request:\n\nName: " + body.firstName + " " + body.lastName + "\nEmail: " + body.email + "\nRequested PIN: " + body.pin + "\n\nApprove: " + approveUrl;
      var smsBody = "AFSS request: " + body.firstName + " " + body.lastName + " PIN:" + body.pin;
      // Email admin instantly
      await fetch("https://api.resend.com/emails", {
        method: "POST",
        headers: { "Authorization": "Bearer " + RESEND_API_KEY, "Content-Type": "application/json" },
        body: JSON.stringify({ from: "support@ech-technicalsolutions.com", to: [ADMIN_EMAIL], subject: "AFSS Access Request: " + body.firstName + " " + body.lastName, text: emailBody })
      });
      // SMS backup
      var res = await fetch("https://api.resend.com/emails", {
        method: "POST",
        headers: { "Authorization": "Bearer " + RESEND_API_KEY, "Content-Type": "application/json" },
        body: JSON.stringify({ from: "support@ech-technicalsolutions.com", to: [smsEmail], subject: "AFSS request", text: smsBody })
      });
      return new Response(JSON.stringify({ ok: res.ok }), { headers: CORS_HEADERS });
    } catch(err) {
      return new Response(JSON.stringify({ ok: false, error: err.message }), { status: 502, headers: CORS_HEADERS });
    }
  }

  // -- GET /approve-user - approve a pending user --
  if (path === "approve-user" && request.method === "GET") {
    try {
      var token = url.searchParams.get("token");
      var userId = url.searchParams.get("id") || url.searchParams.get("userId");
      if (token !== AFSS_PASSCODE) return new Response("Unauthorized", { status: 401 });

      // Get pending user from Firebase
      var fbRes = await fetch(FIRESTORE + "pending_users/" + userId + "?key=" + FIREBASE_KEY);
      var fbData = await fbRes.json();
      if (!fbData.fields) return new Response("User not found", { status: 404, headers: { "Content-Type": "text/html" } });

      var fields = fbData.fields;
      var firstName = fields.firstName.stringValue;
      var lastName = fields.lastName.stringValue;
      var email = fields.email ? fields.email.stringValue : null;
      var pin = fields.pin.stringValue;

      // Move to approved_users
      await fetch(FIRESTORE + "approved_users/" + userId + "?key=" + FIREBASE_KEY, {
        method: "PATCH",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ fields: {
          firstName: { stringValue: firstName }, lastName: { stringValue: lastName },
          email: { stringValue: email || "" },
          pin: { stringValue: pin }, approvedAt: { stringValue: new Date().toISOString() },
          tempPin: { booleanValue: false }
        }})
      });

      // Delete from pending
      await fetch(FIRESTORE + "pending_users/" + userId + "?key=" + FIREBASE_KEY, { method: "DELETE" });

      // Get user email from Firebase data
      var userEmail = fields.email ? fields.email.stringValue : null;
      if (userEmail) {
        var welcomeHtml = "<div style='font-family:sans-serif;max-width:500px;margin:0 auto;padding:24px;'>" +
          "<h2 style='color:#1a1a2e;'>Welcome to Advanced Flight Seat Search! ✈</h2>" +
          "<p>Hi " + firstName + ",</p>" +
          "<p>Your account has been approved. Here's your PIN:</p>" +
          "<div style='background:#f0f4ff;border-radius:12px;padding:20px;text-align:center;margin:20px 0;'>" +
            "<div style='font-size:32px;font-weight:700;letter-spacing:8px;color:#1e5a9c;'>" + pin + "</div>" +
          "</div>" +
          "<p><strong>What you can do:</strong></p>" +
          "<ul>" +
            "<li><strong>Region Search</strong> - Search award availability across entire regions (e.g. US to Europe) across all major programs</li>" +
            "<li><strong>Route Search</strong> - Search a specific origin and destination with date range</li>" +
            "<li><strong>United Upgrades</strong> - Browse PlusPoints upgrade availability across United's network</li>" +
          "</ul>" +
          "<p><strong>Tips:</strong></p>" +
          "<ul>" +
            "<li>Select your cabin class (Economy, Business, First) before searching</li>" +
            "<li>Tap a result to see all routing options at that price</li>" +
            "<li>Use the Share button to send a great find to someone</li>" +
            "<li>You can change your PIN anytime from the app header</li>" +
          "</ul>" +
          "<a href='https://ech-technicalsolutions.com/flights/' style='display:inline-block;background:#1e5a9c;color:white;padding:12px 24px;border-radius:8px;text-decoration:none;font-weight:600;margin-top:8px;'>Open the App</a>" +
          "<p style='color:#999;font-size:12px;margin-top:24px;'>Advanced Flight Seat Search &bull; ech-technicalsolutions.com</p>" +
          "</div>";
        await fetch("https://api.resend.com/emails", {
          method: "POST",
          headers: { "Authorization": "Bearer " + RESEND_API_KEY, "Content-Type": "application/json" },
          body: JSON.stringify({ from: "support@ech-technicalsolutions.com", to: [userEmail], subject: "Welcome to Advanced Flight Seat Search!", html: welcomeHtml })
        });
      }

      return new Response("<html><body style='font-family:sans-serif;text-align:center;padding:40px'><h2>✅ User Approved!</h2><p>" + firstName + " " + lastName + " has been approved and notified.</p></body></html>", { status: 200, headers: { "Content-Type": "text/html" } });
    } catch(err) {
      return new Response("Error: " + err.message, { status: 500 });
    }
  }

  // -- POST /notify-user - send email to a user (forgot PIN) --
  if (path === "notify-user" && request.method === "POST") {
    try {
      var body = await request.json();
      var forgotHtml = "<div style='font-family:sans-serif;max-width:500px;margin:0 auto;padding:24px;'>" +
        "<h2 style='color:#1a1a2e;'>Your Temporary PIN ✈</h2>" +
        "<p>Hi " + (body.firstName || "there") + ",</p>" +
        "<p>Here is your temporary PIN for Advanced Flight Seat Search:</p>" +
        "<div style='background:#f0f4ff;border-radius:12px;padding:20px;text-align:center;margin:20px 0;'>" +
          "<div style='font-size:32px;font-weight:700;letter-spacing:8px;color:#1e5a9c;'>" + body.tempPin + "</div>" +
        "</div>" +
        "<p>Please log in and change your PIN right away using the <strong>Change PIN</strong> option in the app header.</p>" +
        "<a href='https://ech-technicalsolutions.com/flights/' style='display:inline-block;background:#1e5a9c;color:white;padding:12px 24px;border-radius:8px;text-decoration:none;font-weight:600;margin-top:8px;'>Open the App</a>" +
        "<p style='color:#999;font-size:12px;margin-top:24px;'>Advanced Flight Seat Search &bull; ech-technicalsolutions.com</p>" +
        "</div>";
      var res = await fetch("https://api.resend.com/emails", {
        method: "POST",
        headers: { "Authorization": "Bearer " + RESEND_API_KEY, "Content-Type": "application/json" },
        body: JSON.stringify({ from: "support@ech-technicalsolutions.com", to: [body.email], subject: "Your Temporary PIN - Advanced Flight Seat Search", html: forgotHtml })
      });
      return new Response(JSON.stringify({ ok: res.ok }), { headers: CORS_HEADERS });
    } catch(err) {
      return new Response(JSON.stringify({ ok: false, error: err.message }), { status: 502, headers: CORS_HEADERS });
    }
  }

  // -- POST /send-notification - send SMS via Resend + Verizon gateway --
  if (path === "send-notification" && request.method === "POST") {
    try {
      var body = {};
      try { body = await request.json(); } catch(e) {}
      var requestTime = body.requestTime || "Unknown time";
      var location = body.location || "Unknown location";
      var lastUpdate = body.lastUpdate || "Unknown";
      var smsEmail = NOTIFY_PHONE + "@vtext.com";
      var message = "Update requested " + requestTime + " from " + location + ". Last update: " + lastUpdate;
      var res = await fetch("https://api.resend.com/emails", {
        method: "POST",
        headers: {
          "Authorization": "Bearer " + RESEND_API_KEY,
          "Content-Type": "application/json"
        },
        body: JSON.stringify({
          from: "support@ech-technicalsolutions.com",
          to: [smsEmail, ADMIN_EMAIL],
          subject: "Flight data update needed",
          text: message
        })
      });
      var data = await res.json();
      if (res.ok) {
        return new Response(JSON.stringify({ ok: true }), { headers: CORS_HEADERS });
      } else {
        return new Response(JSON.stringify({ ok: false, error: data }), { status: 500, headers: CORS_HEADERS });
      }
    } catch(err) {
      return new Response(JSON.stringify({ ok: false, error: err.message }), { status: 502, headers: CORS_HEADERS });
    }
  }

  // GET only below this point
  if (request.method !== "GET") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), { status: 405, headers: CORS_HEADERS });
  }

  // -- GET /pnpz - upgrade finder (OAuth bearer token) --
  if (path === "pnpz") {
    var authHeader = request.headers.get("Authorization") || "";
    if (!authHeader.startsWith("Bearer ")) {
      return new Response(JSON.stringify({ error: "Missing bearer token" }), { status: 401, headers: CORS_HEADERS });
    }
    try {
      var pnpzRes = await fetch("https://seats.aero/_api/pnpz?" + url.searchParams.toString(), {
        headers: { "Authorization": authHeader, "Accept": "application/json" }
      });
      var quota = pnpzRes.headers.get("x-ratelimit-remaining") || "";
      var pnpzBody = await pnpzRes.text();
      return new Response(pnpzBody, {
        status: pnpzRes.status,
        headers: Object.assign({}, CORS_HEADERS, { "x-ratelimit-remaining": quota })
      });
    } catch(err) {
      return new Response(JSON.stringify({ error: "pnpz failed", detail: err.message }), { status: 502, headers: CORS_HEADERS });
    }
  }

  // -- GET /trips/:id - flight segment details --
  // -- GET /search, /availability, /routes - partner API --
  if (PARTNER_PATHS.some(function(p){ return path === p || path.startsWith(p + "/"); })) {
    try {
      var apiRes = await fetch("https://seats.aero/partnerapi/" + path + "?" + url.searchParams.toString(), {
        headers: { "Partner-Authorization": SEATS_API_KEY, "Accept": "application/json" }
      });
      var quota = apiRes.headers.get("x-ratelimit-remaining") || "";
      var apiBody = await apiRes.text();
      return new Response(apiBody, {
        status: apiRes.status,
        headers: Object.assign({}, CORS_HEADERS, { "x-ratelimit-remaining": quota })
      });
    } catch(err) {
      return new Response(JSON.stringify({ error: "Upstream failed", detail: err.message }), { status: 502, headers: CORS_HEADERS });
    }
  }

  return new Response(JSON.stringify({ error: "Not found" }), { status: 404, headers: CORS_HEADERS });
}
