# United upgrade data

## The four exports

| File | Class | Cabin |
|---|---|---|
| `PNPZ_Data_PZ.csv` | PZ | Polaris |
| `PNPZ_Data_PN.csv` | PN | GS Polaris |
| `PNPZ_Data_RN.csv` | RN | Premium Plus |
| `PNPZ_Data_IN.csv` | IN | Award Polaris |

Each comes from the same Seat Aero endpoint with a different `fare_class`:

```
https://seats.aero/_api/pnpz?fare_class=PZ&origin_region=Anywhere&destination_region=Anywhere&csv=true
```

The request is authenticated by the `__Host-session` cookie, so it only works
from a logged-in browser or with that cookie supplied as a header.

Only PZ is required. The Hub Scan table renders a column per class that has a
published file and names the missing ones underneath, so the app degrades
cleanly while some are absent.

## Who reads it

The app reads the file for its searches, by its latest commit: the file on `main`
can be served up to five minutes stale. The Worker's upgrade emails read it too
when it was saved within the last hour, and the iPhone widget's checks (hourly,
and on a tap of its plane) when it was saved within the last 10 minutes; otherwise
they ask seats.aero live, which counts toward the connected account's 1,000
calls a day (`legFlights` in `worker/index.js`). The widget also takes a file up to an hour old when it can't
ask live: no account connected, or its 600 calls for the day used up.

## Refreshing by hand (works today)

Sign in as the admin and open **Admin → Upgrade data**.

1. Tap **⬇ PZ**, **⬇ PN**, **⬇ RN**, **⬇ IN** in turn. Each jumps to Safari and
   downloads that class using your logged-in Seat Aero session. Four taps,
   because Seat Aero has no multi-class export and iOS hands one download per
   trip to Safari.
2. Tap **Load CSVs** once and select all four together. Each file is filed by
   the class its rows declare, so the picker order and the filenames don't
   matter.

Every file loads into the app immediately and is committed to the repo in one
go, so it is still there on the next load. The status line under the buttons
reports each file's row count and whether the commit succeeded.

## Refreshing with one Shortcut (iPhone)

The four downloads and the import can be one action from Safari's share sheet.
The Shortcut runs a script **inside a seats.aero tab**, so its requests carry
Safari's own login and Cloudflare clearance. That is what a server can't get:
GitHub Actions was tested on 2026-12-12 and got Cloudflare's "Just a moment..."
challenge on every attempt. The script is
[`docs/shortcut/refresh-upgrades.js`](shortcut/refresh-upgrades.js).

### Using it

1. Open any seats.aero page in Safari, logged in. **Admin → Upgrade data → Open
   data site in Safari** does this from the app.
2. Tap **Share**, then **Refresh Upgrades**.
3. A notification shows the Worker's reply, or which class failed and why.
   The app picks the new data up on its next load.

It saves only if **all four** classes arrive and each is a real export. A
logged-out session, a Cloudflare page or one failed class saves nothing, and the
notification says which class failed and why. All-or-nothing matters because the
app stores one combined file, so a partial save would delete the missing classes.

### Building it (once)

iOS won't import an unsigned Shortcut file, so this is built by hand in the
Shortcuts app. Before you start, open
`docs/shortcut/refresh-upgrades.js` on GitHub on the phone, tap **Raw**, and copy
the whole file.

1. **New Shortcut**, named `Refresh Upgrades`.
2. Tap the **ⓘ** button, turn on **Show in Share Sheet**, and set
   **Receives** to **Safari web pages** only.
3. Add **Run JavaScript on Web Page**. Its input should read *Shortcut Input*.
   Replace its sample code with the copied script.
4. Add **If** directly after it, so its input fills in as *JavaScript Result*.
   Set the condition to **begins with** and type `ERROR`.
5. Between **If** and **Otherwise**, add **Show Notification** with
   *JavaScript Result* as its text. That's the failure message.
6. Between **Otherwise** and **End If**:
   1. **Get Contents of URL**: `https://seats-proxy.erikchardin.workers.dev/update-csv`.
      Expand it, set **Method** to `POST`, **Request Body** to `JSON`, and
      add three **Text** fields: `content`, whose value is *JavaScript Result*;
      `key`, whose value is the key from **Admin → Upgrade data → With the
      Shortcut → Copy Shortcut key**; and `trigger`, whose value is `shortcut`,
      so **Recent runs** can name it.
   2. **Show Notification**: `Upgrades saved` followed by *Contents of URL*,
      which is the Worker's reply and should contain `"ok":true`.
7. The first run asks permission for the shortcut to run JavaScript on
   seats.aero and to connect to workers.dev. Allow both, choosing **Always
   Allow**. If it says scripts aren't allowed, turn on **Settings → Apps →
   Shortcuts → Advanced → Allow Running Scripts**.

The script returns plain text, the CSV or a message starting `ERROR`, so the
Shortcut needs no dictionaries or variables.

The combined export is about 12 MB and roughly 210,000 rows, the same size the
manual import already sends, so the Worker handles it today.

### Why not fully automatic

Running JavaScript on a web page needs a Safari page as input, so this can't run
from a time-of-day automation. An automation would have to use **Get Contents
of URL**, which doesn't share Safari's cookies, and whether Cloudflare lets that
request through from a phone has not been tested. The share-sheet version
works for the same reason the manual downloads work: it's real Safari.

## Refreshing from the iPhone app

The Hardin Flights iPhone app (`ios/`, see [`ios/README.md`](../ios/README.md)) does what
the Shortcut does, from its own hidden browser view: it opens seats.aero, pulls
all four classes with the app's seats.aero login, and posts the combined export
to `/update-csv`. Cloudflare lets it through for the same reason it lets Safari
through. It is the Shortcut's script, all-or-nothing included
(`ios/AFSS/ExportScript.swift`).

- **Admin → Upgrade data → In the app → Refresh now** runs it. The first time,
  it asks you to sign in to seats.aero with the emailed code.
- After one successful refresh, the app also refreshes **on its own whenever
  it's opened and the data is over two hours old**, and asks iOS for
  background refreshes. iOS decides when those run (often a few times a day,
  never after the app is swiped away), so they're a bonus, not a schedule.
- Signed out, or stopped by a Cloudflare check it can't pass on its own, it
  says so in the card (and once with an alert when you open the app), and
  **Refresh now** shows the seats.aero page so you can sign in or pass the
  check.

- The app saves with the upload key (below), which the page hands it whenever the
  admin is signed in. An app that never had the admin signed in doesn't refresh.

## Who may save

`POST /update-csv` takes either the admin's Google sign-in (the manual import) or
the upload key (the app and the Shortcut, which run with no sign-in at hand). The
Worker makes the key once, keeps it in `SEATMAP_KV` as `upload-key`, and gives it only
to the admin. It can do nothing but save upgrade data and log a
run that failed. To replace it, delete
`upload-key` in Cloudflare, open the app once, and update the Shortcut.

## Recent runs

**Admin → Upgrade data → Recent runs** lists the last 10 runs, what started each
(App opened, Background, Refresh now, Shortcut or Loaded by hand) and what it
saved or why it failed. The Worker logs each save in `SEATMAP_KV` for 90 days, and
the app reports its failures to `POST /update-run`.

- A save that doesn't say what started it, from an app build or Shortcut without
  the `trigger` field, shows as Unknown. So do saves from before the log, which
  come from the file's commits.
- A Shortcut run that fails on the data site never reaches the Worker, so it isn't
  listed. An app failure with no connection isn't either.

## How the phone import persists

`POST /update-csv` on the Worker commits whatever it is given to one fixed
path, and it can't be told to write a second file. That doesn't block anything,
because every row already names its own class in the `inventory` column
(`PZ3`, `RN2`), so the four exports are spliced into one combined CSV, sent as a
single commit, and split back apart on load. `PNPZ_Data_PZ.csv` therefore holds
every class, and `csvUpgradeData` — which backs the Search tab, whose inventory
filter is written in PZ terms — keeps only the PZ rows.

Bytes are unchanged: the app was already fetching all four files, and now
fetches one of the same total size in a single request.

A class published as its own file still wins over whatever the combined export
carried for it, so the two routes mix safely — but don't leave a stale
`PNPZ_Data_PN.csv` lying around, because it will take precedence over a fresher
combined import.

### Optional: a file per class

If the Worker is ever taught to read the `fare_class`/`path` fields the app
already sends:

```json
{ "content": "departure_date,...", "fare_class": "RN", "path": "PNPZ_Data_RN.csv" }
```

```js
const ALLOWED = ["PZ", "PN", "RN", "IN"];
const fareClass = ALLOWED.includes(body.fare_class) ? body.fare_class : "PZ";
const path = `PNPZ_Data_${fareClass}.csv`;   // was hardcoded to PNPZ_Data_PZ.csv
```

...then set `WORKER_FARE_CLASS_ROUTING` to `true` in `index.html` and each class
commits to its own file instead. Tidier, and it keeps the Search tab's file
small, but nothing depends on it.

## Refreshing automatically

`.github/workflows/update-csv.yml` pulls all four and commits whatever it gets.
It is **manual-only** until proven to work — its `schedule:` block is commented
out so a runner that can't reach Seat Aero doesn't fail every four hours. Run it
from the Actions tab, and re-enable the cron once a run succeeds. It needs a repository secret `SEAT_AERO_SESSION` holding the
value of the `__Host-session` cookie from a logged-in seats.aero browser
session. PZ is required; PN/RN/IN are attempted independently and skipped if
Seat Aero won't serve them for the account.

### The real obstacle is Cloudflare, not the cookie

**Tested 2026-12-12: runners are blocked.** All three attempts got HTTP 403 with
Cloudflare's "Just a moment..." challenge page. Use the Shortcut above instead.

Seat Aero sits behind Cloudflare, and its app routes are protected by a WAF rule
that refuses clients it doesn't like — before the session cookie is ever
evaluated. From a datacenter IP:

| Request | Result |
|---|---|
| `GET /` | `200`, the real homepage |
| `GET /pnpz` | `403`, Cloudflare "Attention Required" |
| `GET /_api/pnpz?...` (no cookie) | `403`, Cloudflare "Attention Required" |

The export endpoint answers with a Cloudflare block page rather than a `401` or a
login redirect, and browser-shaped headers didn't change that. So a perfectly
valid cookie can still fail here: the request never reaches the application.
`fetch-pnpz.sh` detects this case by name so the log says "blocked by
Cloudflare" instead of blaming an expired session.

That result is from one datacenter's IPs. GitHub Actions runners are different
addresses, and the WAF may score them differently, so **it is worth one run to
find out** — the script refuses to overwrite anything unless it gets a real
export back, so a blocked attempt costs nothing but a red check. Set the secret,
trigger the workflow by hand, and read the log:

- `Wrote N rows to PNPZ_Data_PZ.csv` — it works; the schedule takes over.
- `BLOCKED BY CLOUDFLARE` — runners are refused too; see the fallbacks below.
- `Response is not a PNPZ CSV` — got through, but the cookie is stale. Re-paste it.

One caveat if it is blocked: when Cloudflare challenges a browser, what proves
the challenge was passed is a `cf_clearance` cookie, and that cookie is bound to
the IP and user-agent that earned it. Copying it out of your browser into the
runner won't work, because the runner has a different address. There is no
cookie you can paste that fixes an IP-level block.

### Fallbacks if the runner is blocked

- **Keep the manual flow.** Four downloads and one import, as above. It works
  because your phone is a real browser on a residential IP.
- **Pull from the Worker.** Cloudflare Workers egress from Cloudflare's own
  network rather than a datacenter range, so it seemed worth a try. **Tested
  2026-12-12: blocked.** A throwaway Worker asking for the export got
  Cloudflare's block page too.
- **Pull from a machine you own.** Anything on a residential connection — a
  cron on a home machine, or an iOS Shortcut — can fetch the four exports and
  POST them to the Worker's `/update-csv`, which is the same path the manual
  import already uses.

Session cookies expire whichever route you take, so the secret needs re-pasting
whenever it lapses.

## The Odds view

The third sub-tab on the UA Upgrades tab answers a different question from the
other two. Search and Hub Scan ask "where is there space right now". Odds asks
"how often does this pair show this class at all" — the read you want before
spending PlusPoints, not after.

Enter two airport codes and the dates you could travel, pick a class, and it
reports how often the saved downloads showed space, plus all four classes side
by side, a per-flight breakdown and a day-of-week pattern.

### What the percentage means

**It is a rate per download, not per day.** Every download of the export is
saved (see `upgrade_history.txt` below), and the headline is:

> saved downloads of this class, taken on or before the last date searched,
> that showed space on the pair on any date in the range
> ÷ saved downloads of this class taken on or before that date

So space that turned up in 1 of 70 downloads reads about 1%, however short the
range. (It used to be days-with-space ÷ days-in-range, which made a single
sighting in a two-day range read 50%.) A download taken after the range has
passed can't show it, so it isn't counted. Each class has its own denominator:
the early downloads were PZ only.

The per-flight, per-weekday, per-class and nearby rows use the same rule — the
downloads that showed that flight, weekday, class or route, over the same
downloads — and each prints its raw fraction (`2/74`), because the fraction is
the part that can be checked. The seat minimum is applied to each download's own
seat count.

`upgrade_history.txt` records, for each route, flight, class and date, which
downloads showed space and with how many seats (`249@3-5:2.9` = downloads 3 to 5
with 2 seats, and download 9 with 1). The indexes point into the `snapshots`
list in `upgrade_history.json`. If the history file can't load, Odds falls back
to today's file alone, one download, so it can only say yes or no.

### Why the range matters

United loads upgrade space close in, so a date a year out is in far fewer
downloads than next week is. Keep the range near the dates you would really
travel. A zero a year out mostly means United has not published anything there
yet.

### Nearby alternatives

When the pair shows nothing for the chosen class, or when a neighbouring airport
beats it by **2x the downloads and at least 5 percentage points**, a *Nearby instead*
card lists the better options — swapping either end, so "fly from LGA" and "fly
to IAH" both appear. Only options that actually beat your pair are listed, five
at most.

There are no coordinates anywhere in the app, so "nearby" is three tiers built
from tables that already exist:

| Tier | Source | Example |
|---|---|---|
| Same city | `AIRPORT_CITIES`, normalized | EWR -> LGA |
| Same time zone | `AIRPORT_TZ`, full value | LHR -> EDI, GLA |
| Same region | `AIRPORT_TZ` continent prefix | LHR -> CDG, AMS, FRA |

Two rules keep it honest:

- **The region tier is skipped when the region holds more than 40 airports.** In
  the current data that is Europe 26, Asia 16, Pacific 8, Africa 5, Australia 3 —
  and America **156**. Anywhere-in-the-Americas is not a neighbourhood, so US
  queries stop at the time zone tier.
- **Results are ordered by tier first, then by rate.** Ranking on rate alone puts
  ATL above LGA for a JFK query, and Atlanta is not a New York substitute.

`AIRPORT_TZ` covered 214 of the 296 airports in the export until December 2026,
when the missing ones were added; it now covers every airport in the export. A
new airport without an entry gets no suggestions for that end of the route. The
two ends are scoped independently, so a search *from* such an airport still
offers alternative destinations. (The tier counts above predate that addition.)

An airport absent from the export entirely is handled separately: JFK is a real
airport United publishes no upgrade space at, so it reports that and points at
EWR and LGA rather than calling it a typo.

### Other behaviour worth knowing

- A pair that never shows the chosen class reports **Never** rather than 0%, and
  names what it does show — other classes on the pair, and the reverse direction
  if that does better, which it often does.
- An airport absent from the whole export is called out as a likely typo, since
  the file only covers United's own flights.
- A range outside the export's dates names the span the file actually holds.
- Bars in each table are scaled to that table's own maximum, not to 100% — these
  rates sit in single digits, so a bar drawn against 100% is flat on every row.
  The percentage beside it carries the absolute.
- Classes with no published export get a dimmed, inert chip rather than a 0%.
- The date range defaults to today through 30 days out, so both pickers open near
  today and the first result is a real rate rather than a one-day sample.
- A zero with no better neighbour says so explicitly. That is a finding in itself:
  it means the whole area is dry, not just your route.

## Saved searches

Every view on the UA Upgrades tab (Search, Hub Scan, Odds) has a **☆ Save** button
beside its results count. Name the search and it lands in a **Saved** drawer above
that view's controls; tapping a row refills every control and re-runs it. The drawer
only lists saves belonging to the view you are looking at.

### Rolling vs fixed dates

A saved search records its date range one of two ways, decided automatically:

- **Started on the day you saved it** → stored as a length ("next 31 days") and
  re-anchored to today whenever you recall it. This is what keeps a watchlist entry
  useful weeks later.
- **Started on any other day** → stored exactly. A December trip stays in December.

Hub Scan has a single date plus a ± window, so it is rolling when that date is today.

On recall the dates are clamped to the range the export actually covers, and the
result says so when a saved range had to be trimmed — otherwise the date input
silently refuses a value outside its bounds and the search would run on something
other than what it displayed.

### Where they live

Keyed by your Firestore **document id**, so changing the email on a record keeps its
saves.

**The local mirror is namespaced per account** — `afss_searches_<userDocId>`. An earlier version used one shared
`afss_searches` key, which showed one person's searches to the next person who
unlocked on the same device, and then wrote them into that second account when they
saved. The shared key is deleted on load, and three rules keep accounts apart:

- switching account clears the in-memory list before anything is painted;
- with no account resolved, nothing is shown and nothing can be saved;
- a cloud answer that arrives after a different account has signed in is discarded.

If you saved anything while the bug was live, that account's document may contain
entries belonging to someone else. Delete them with the ✕ in the drawer; the fix
stops new cross-account writes but cannot know which existing rows were misfiled.

| | |
|---|---|
| Cloud | `saved_searches/<userDocId>`, one document per user, the whole list JSON-encoded into a single `searches` field |
| Local | `afss_searches`, the offline mirror |

`fbSet` only encodes strings, numbers and booleans, which is why the list is
stringified. It gets its own collection because `approved_users` is the admin's to write.

Saves are written locally first and pushed to Firestore fire-and-forget, so saving
never blocks on the network and works offline.

## Compare tab: saved and shared comparisons

Every comparison is kept, each in its own document `saved_searches/cmp_<id>`. It
lives in `saved_searches`, where the Worker's `dbAllowed` lets only its owner and the
people it's shared with at it.

| Field | |
|---|---|
| `type` | `"comparison"` |
| `owner`, `ownerName` | the account that made it |
| `name` | what the owner called it; empty means "use the route" |
| `data` | JSON: `slots` (flights A, B, C) and the finished layover `lookups` |
| `created`, `updated` | ms; sharing doesn't change `updated` |
| `sharedWith` | JSON `[{id, name}]` |
| `to_<account id>` | `"1"` for each person it's shared with |

The owner's list is a query on `owner`; "Shared with me" is a query on
`to_<my id> == "1"`. Only the owner writes the document. Someone it's shared with
can view it, and **Remove from my list** (`leave` on `/db`) blanks their `to_` field and takes them out
of `sharedWith`. The share sheet gets only first and last names.

The device keeps a mirror (`afss_compares_<scope>`), which also notes which shared
ones were opened (the orange dot) and deletions still to send. A change made offline
is marked and wins over the cloud copy when it's next sent.

The single comparison the tab held before (`afss_compare_<scope>` and the `compare`
field on the account's record) becomes the first saved one the first time the tab
loads, and the `compare` field is then cleared.

## Search tab: classes and regions

The **Upgrade Class** chips choose which classes the Search tab reads. Any
combination can be on; PZ alone is the default.

The **Origin Region** and **Dest Region** filters place each airport in this
order:

1. Its country, from `COUNTRY_AIRPORTS`, mapped through `REGION_COUNTRIES`.
   Hawaii counts as North America.
2. Otherwise its time zone, from `AIRPORT_TZ` (`searchRegionOf` in
   `index.html`). `America/` splits into North and South America by city;
   `Pacific/Honolulu` is North America; other `Pacific/` zones, Guam included,
   are Oceania; `Atlantic/` is Europe apart from Bermuda and Cape Verde.

Each end can hold several regions. A save keeps them comma-joined in
`originRegion` / `destRegion` (`"Europe,Asia"`) and every ticked country in one
list, `originCountries` / `destCountries` (`["JP","KR"]`). A region with none of
the ticked countries in it counts whole, so that example is all of Europe plus
Japan and South Korea. The same rule is in three places: `upgInPick` and
`AlertMatch` in `index.html`, and `geoSource` in `worker/index.js`.

An airport with neither is never dropped silently. If a flight passes every
other filter but touches such an airport, the results say how many flights were
left out and name the airports, so a new code Seat Aero starts using shows up
immediately. Add it to `AIRPORT_TZ` to place it.

DJT is Palm Beach, Florida: the airport was renamed and recoded from PBI in
August 2026.

## Upgrade alerts

A bell on a saved upgrade search (Search, Hub Scan or Odds) turns on an alert
for it. The **New since your last visit** card at the top of UA Upgrades lists
the flights those searches show now that they didn't when you last tapped
**Mark all seen**. A search starts from what it shows when its bell is turned
on, so only space that opens later counts as new. Past dates never count.

**Alert settings** in that card choose between email and the app only, and set
a minimum number of seats for every alert. Email sends the scheduled summary
described under [Upgrade summary emails](#upgrade-summary-emails).

Everything is stored on the person's `saved_searches` record, beside their
searches: `alertSeen`, `alertDelivery` (`app` or `email`), `alertMin` and
`alertTz` (the device's time zone when the settings were last saved), each
written on its own field mask. Older records may still hold `alertPhone`,
`alertCarrier`, `alertDaily` and `alertTexted` from when alerts were texted;
nothing reads them now.

## When space opens

In **Odds**, tap a flight under **Which flights carry it** to see, for each
class, the share of saved downloads that showed space on that flight by how
far ahead the departure was. It uses every download in `upgrade_history.txt`,
not only the dates searched. The departures counted are the dates the flight
has shown any class of space on, since the data has no schedule of the days it
flies. A download only counts for as far ahead as its export reached, and a
window with fewer than 10 downloads shows a dash.

## Upgrade summary emails

At 8 AM, 12 PM, 4 PM and 8 PM in each user's own time zone the Worker emails each
approved user who chose **Email** under Alert settings a summary of upgrade
space on their saved searches that have an alert on, to the email address on
their `approved_users` record. It asks seats.aero's upgrade tool live, using
the seat map sign-in (Admin → Upgrade data → Live seat maps), so it doesn't
wait for a new CSV. It leads with what opened or closed since that user's
last email. The Cron Trigger in
`worker/wrangler.toml` fires hourly, since Cloudflare schedules in UTC; each
run emails only the people for whom it's one of `SEND_HOURS` locally, so
daylight saving doesn't move it. A user's time zone is `alertTz` on their
`saved_searches` record, saved from their device whenever they save Alert
settings; until then it's `EMAIL_TIME_ZONE` (Mountain time). The subject shows
the time in their zone.

- The email is HTML with a plain-text copy. Its subject is "UA Upgrade Update"
  with the date and time in `EMAIL_TIME_ZONE` (`worker/index.js`, Mountain
  time). The Worker lays out the email itself: an at-a-glance row, what
  changed, and every search's flights. Flight times under each
  route are the ones the app shows: the same `ua_schedule.json` lookup as
  `getFlightTimes` in `index.html`.
- **Admin → Upgrade data → Upgrade emails → Send emails now** runs it on
  demand and lists who got an email, who was skipped and any errors.
- Every email the Worker sends (these, welcomes, access and
  data update requests) is logged in `SEATMAP_KV` under `email-log:`, with who,
  subject and time but never the body. **Admin → Email history** shows the last
  200, and each user's page shows theirs.
- The app sends no texts. Carriers are shutting down their email-to-text
  gateways (Verizon's `vtext.com` and `vzwpix.com` both bounced as "recipient
  not found" on 2026-12-21), so real texts would need a texting service such as
  Twilio, with toll-free verification.
