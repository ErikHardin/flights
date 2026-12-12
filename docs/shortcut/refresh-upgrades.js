// Paste this whole file into the "Run JavaScript on Web Page" action of the
// "Refresh Upgrades" iOS Shortcut (see docs/upgrade-data.md).
//
// It runs inside a seats.aero tab in Safari, so its requests are same-origin
// and carry the browser's own login and Cloudflare clearance: the two things a
// server-side fetch can't get. It pulls all four classes, checks each one is a
// real export and, only if all four arrive, splices them into the single
// combined CSV the app already stores, then hands that back to the Shortcut.
//
// The result is the CSV itself, or nothing at all when anything fails, so the
// Shortcut only needs "If JavaScript Result has any value". The Shortcuts
// editor won't offer text conditions on a JavaScript result, so a sentinel
// like "ERROR" can't be tested for there.

var CLASSES = ["PZ", "PN", "RN", "IN"];

function exportUrl(fc) {
  return "/_api/pnpz?fare_class=" + fc +
         "&origin_region=Anywhere&destination_region=Anywhere&csv=true";
}

function fetchClass(fc) {
  return fetch(exportUrl(fc), { credentials: "include" })
    .then(function (res) {
      return res.text().then(function (text) {
        if (!res.ok) throw new Error("HTTP " + res.status);
        // A lapsed login answers 200 with a page, not a CSV.
        if (text.slice(0, 15) !== "departure_date,") throw new Error("not a CSV (logged out?)");
        var lines = text.split("\n").filter(function (l) { return l.trim(); });
        if (lines.length < 2) throw new Error("no rows");
        return { fc: fc, header: lines[0], rows: lines.slice(1) };
      });
    })
    .catch(function (e) { return { fc: fc, error: e.message || String(e) }; });
}

if (location.hostname !== "seats.aero") {
  completion();
} else {
  Promise.all(CLASSES.map(fetchClass)).then(function (results) {
    var header = null, body = [], summary = [], failed = [];
    results.forEach(function (r) {
      if (r.error) { failed.push(r.fc); summary.push(r.fc + ": failed, " + r.error); return; }
      if (header === null) header = r.header;
      body = body.concat(r.rows);
      summary.push(r.fc + ": " + r.rows.length.toLocaleString() + " rows");
    });
    // All four or nothing: the app stores one combined file, so saving a partial
    // pull would quietly delete the classes that failed.
    if (failed.length) {
      console.log("Nothing saved. " + summary.join("; "));
      completion();
      return;
    }
    completion(header + "\n" + body.join("\n") + "\n");
  });
}
