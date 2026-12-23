/// Runs inside seats.aero in the refresher's web view, so its requests are
/// same-origin and carry the app's login. It is the Shortcut's script
/// (docs/shortcut/refresh-upgrades.js) as an async function body for
/// callAsyncJavaScript: all four classes or nothing, because the app stores one
/// combined file and a partial save would drop the missing classes.
enum ExportScript {
    static let source = #"""
    const CLASSES = ["PZ", "PN", "RN", "IN"];
    if (!/(^|\.)seats\.aero$/.test(location.hostname)) {
      return { ok: false, error: "The refresher wasn't on the data site." };
    }

    async function pull(fc) {
      try {
        const res = await fetch("/_api/pnpz?fare_class=" + fc +
          "&origin_region=Anywhere&destination_region=Anywhere&csv=true", { credentials: "include" });
        const text = await res.text();
        const head = text.slice(0, 3000);
        // What came back, shortened, so a failure says more than a status code.
        const snippet = head.replace(/<[^>]*>/g, " ").replace(/\s+/g, " ").trim().slice(0, 80);
        if (res.headers.get("cf-mitigated") ||
            /<title>\s*(just a moment|attention required)|cf-error-details|challenge-platform/i.test(head)) {
          return { fc: fc, challenge: true, error: "Cloudflare check (HTTP " + res.status + ")" };
        }
        // seats.aero answers a request with no login with 401 or 403.
        if (res.status === 401 || res.status === 403) {
          return { fc: fc, signedOut: true, error: "HTTP " + res.status + (snippet ? " " + snippet : "") };
        }
        if (!res.ok) return { fc: fc, error: "HTTP " + res.status + (snippet ? " " + snippet : "") };
        // A lapsed login answers 200 with a page, not a CSV.
        if (text.slice(0, 15) !== "departure_date,") {
          return { fc: fc, signedOut: true, error: "not a CSV (signed out?)" };
        }
        const lines = text.split("\n").filter(function (l) { return l.trim(); });
        if (lines.length < 2) return { fc: fc, error: "no rows" };
        return { fc: fc, header: lines[0], rows: lines.slice(1) };
      } catch (e) {
        return { fc: fc, error: String((e && e.message) || e) };
      }
    }

    const results = await Promise.all(CLASSES.map(pull));
    const failed = results.filter(function (r) { return r.error; });
    if (failed.length) {
      return {
        ok: false,
        signedOut: failed.some(function (r) { return r.signedOut; }),
        challenge: failed.some(function (r) { return r.challenge; }),
        error: "Nothing saved. " + failed.map(function (r) { return r.fc + ": " + r.error; }).join(", ")
      };
    }

    let body = [];
    results.forEach(function (r) { body = body.concat(r.rows); });
    return {
      ok: true,
      csv: results[0].header + "\n" + body.join("\n") + "\n",
      summary: results.map(function (r) { return r.fc + " " + r.rows.length.toLocaleString("en-US"); }).join(" · ") + " rows"
    };
    """#
}
