// Throwaway Cloudflare Worker: can a Worker reach Seat Aero's PNPZ export?
//
// GitHub Actions and other datacenter IPs get a Cloudflare block page from
// seats.aero/_api/pnpz before any login is checked. A Worker's requests leave
// from Cloudflare's own network, which Seat Aero's firewall may score
// differently. This finds out, with no login and no secrets: the block happens
// before the login matters, so an unauthenticated request answers the question.
//
// Deploy as a NEW Worker (Workers & Pages -> Create -> Hello World -> Edit code),
// paste this over the sample, Deploy, then open the Worker's URL.

export default {
  async fetch() {
    const url = "https://seats.aero/_api/pnpz?fare_class=PZ&origin_region=Anywhere" +
                "&destination_region=Anywhere&csv=true";
    const res = await fetch(url, {
      redirect: "manual",
      headers: {
        "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) " +
                      "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
        "Accept": "text/csv,text/html,*/*",
      },
    });
    const body = await res.text();
    const title = (body.match(/<title>([^<]*)/i) || [])[1] || "";
    let verdict;
    if (/Attention Required|Just a moment|cf-error-details|challenge-platform/i.test(body) ||
        res.headers.get("cf-mitigated")) {
      verdict = "BLOCKED by Cloudflare: a Worker can't reach the export either.";
    } else if (body.startsWith("departure_date,")) {
      verdict = "REACHED, and it even answered without a login.";
    } else {
      verdict = "REACHED: Seat Aero itself answered (it wants a login). " +
                "A Worker with the session cookie should be able to pull the export.";
    }
    return new Response(
      [verdict, "", "status: " + res.status, "title: " + title,
       "location: " + (res.headers.get("location") || ""), "", body.slice(0, 400)].join("\n"),
      { headers: { "content-type": "text/plain; charset=utf-8" } });
  },
};
