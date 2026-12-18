"""Rebuild ua_schedule.json: United departure and arrival times by flight, route and date.

Run by hand about once a month, from the repo root:

    python3 .github/scripts/build-schedule.py fetch   # ~190 Seat Aero calls, writes schedule_times.tsv
    python3 .github/scripts/build-schedule.py build   # schedule_times.tsv -> ua_schedule.json

Times come from Seat Aero's partner API (cached search, United program, UA metal),
reached through the seats-proxy worker, which adds the API key. Every route in
PNPZ_Data_PZ.csv is searched for one week a month (the 18th-24th of the current
month, then the 1st-7th of each month after), so all seven weekdays are seen,
since some flights leave a few minutes earlier or later on some days.
Fetching every day would take ~540 calls against a 1,000-a-day limit that the
app shares.

Only trips flown under one flight number are kept: nonstops, and through
flights such as UA152 LAX-HKG-SGN, which Seat Aero also lists as LAX-SGN.
Times are local to each airport. Seat Aero marks them "Z", but they are not UTC.

ua_schedule.json maps "UA152 LAX-SGN" to "11:10/23:10" when every sampled date
agrees, or, when the time varies, to each time and the dates (YYMMDD) it was
seen on: {"10:20/16:15": "270201 270203", "10:30/16:15": "270202"}. The app
then uses the nearest sampled date on the same weekday.
"""
import csv, glob, json, os, subprocess, sys
from collections import defaultdict
from datetime import date, timedelta

WORKER = "https://seats-proxy.erikchardin.workers.dev/search"
CSV = "PNPZ_Data_PZ.csv"
TSV = "schedule_times.tsv"          # scratch; not committed
OUT = "ua_schedule.json"
RAW = "schedule_raw"                # scratch; pages are deleted once read


def windows(today):
    yield today, today + timedelta(days=6)
    y, m = today.year, today.month
    for _ in range(11):                 # United sells about 11 months out
        y, m = (y + 1, 1) if m == 12 else (y, m + 1)
        start = date(y, m, 1)
        yield start, start + timedelta(days=6)


def fetch_window(origins, dests, start, end):
    """Page through one cached search, keeping single-flight-number trips."""
    os.makedirs(RAW, exist_ok=True)
    base = (f"{WORKER}?origin_airport={','.join(origins)}&destination_airport={','.join(dests)}"
            f"&start_date={start}&end_date={end}&sources=united&carriers=UA&include_trips=true&take=1000")
    cursor, skip, n = None, 0, 0
    with open(TSV, "a") as out:
        while True:
            n += 1
            fn = f"{RAW}/page.json"
            url = base + (f"&cursor={cursor}&skip={skip}" if cursor else "")
            subprocess.run(["curl", "-s", "--fail", "-D", fn + ".h", "-o", fn, url], check=True)
            left = [l.split(":", 1)[1].strip() for l in open(fn + ".h") if l.lower().startswith("x-ratelimit-remaining")]
            d = json.load(open(fn))
            for a in d["data"]:
                o, de, dt = a["Route"]["OriginAirport"], a["Route"]["DestinationAirport"], a["Date"]
                for t in a.get("AvailabilityTrips") or []:
                    fns = [x.strip() for x in t["FlightNumbers"].split(",")]
                    dep, arr = t.get("DepartsAt") or "", t.get("ArrivesAt") or ""
                    if len(set(fns)) != 1 or dep[:10] != dt or not arr:
                        continue
                    out.write("\t".join([fns[0], o, de, dt, dep[11:16], arr[11:16]]) + "\n")
            print(f"  {start} page {n}: {len(d['data'])} records, {left[0] if left else '?'} calls left today", flush=True)
            if cursor is None:
                cursor = d["cursor"]
            skip += len(d["data"])
            if not d["hasMore"] or not d["data"]:
                break
    for f in glob.glob(f"{RAW}/*"):
        os.remove(f)


def fetch():
    rows = list(csv.DictReader(open(CSV)))
    origins = sorted({r["origin_airport"] for r in rows})
    dests = sorted({r["destination_airport"] for r in rows})
    half = (len(origins) + 1) // 2          # all 276 origins in one URL is refused
    if os.path.exists(TSV):
        os.remove(TSV)
    for start, end in windows(date.today()):
        for part in (origins[:half], origins[half:]):
            fetch_window(part, dests, start, end)


def build():
    seen = defaultdict(dict)                # "UA152 LAX-SGN" -> {date: "dep/arr"}
    for line in open(TSV):
        fn, o, d, dt, dep, arr = line.rstrip("\n").split("\t")[:6]
        seen[f"{fn} {o}-{d}"][dt] = f"{dep}/{arr}"
    out = {}
    for key in sorted(seen):
        by_date = seen[key]
        if len(set(by_date.values())) == 1:
            out[key] = next(iter(by_date.values()))
            continue
        dates_by_time = defaultdict(list)
        for d, t in sorted(by_date.items()):
            dates_by_time[t].append(d[2:].replace("-", ""))      # 2027-02-01 -> 270201
        out[key] = {t: " ".join(ds) for t, ds in dates_by_time.items()}
    json.dump(out, open(OUT, "w"), separators=(",", ":"), sort_keys=True)
    varying = sum(1 for v in out.values() if isinstance(v, dict))
    print(f"{OUT}: {len(out)} flight-routes, {varying} with times that vary by date")


if __name__ == "__main__":
    {"fetch": fetch, "build": build}[sys.argv[1] if len(sys.argv) > 1 else ""]()
