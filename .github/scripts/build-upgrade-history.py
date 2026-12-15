#!/usr/bin/env python3
"""Keep a running history of United upgrade space for the Odds view.

Each PNPZ_Data_*.csv download is a snapshot: the space Seat Aero can see right
now. Departure dates that have passed drop out of the next one, and so does
space that opened and was taken in between. This file keeps every row any
snapshot ever held, so Odds can say how often a route actually showed space.

upgrade_history.txt  - one line per route, flight and class, listing every
                       departure date any snapshot showed space on and which
                       snapshots showed it, so Odds can say "in 1 of 70
                       downloads" rather than "ever":
                         origin,destination,flight,class,day@runs day@runs ...
                       day = days since 2026-01-01; runs = "."-joined snapshot
                       indexes (into upgrade_history.json's list) as "a" or
                       "a-b", each with ":seats" when not 1, e.g. 249@3-5:2.9
through_routes.json  - flights that stop under one number (UA152 LAX-HKG-SGN),
                       so the app can count whole-trip space on each leg. See
                       through_routes.py.
upgrade_history.json - which snapshots (commits) are in it and which classes
                       each held (the early ones were PZ only), so a rerun
                       doesn't count one twice and Odds can tell "no space"
                       from "no data".

  build-upgrade-history.py            add the PNPZ_Data_*.csv files as they are
                                      now (one snapshot, keyed by HEAD)
  build-upgrade-history.py --rebuild  start over from every version of those
                                      files in git history (needs a full clone)

A history in the older format (no "@", so no record of which snapshot showed
what) is rebuilt from git history automatically.
"""
import csv, io, json, os, re, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import through_routes
from collections import defaultdict
from datetime import date as Date, datetime, timedelta, timezone

HIST_TXT = "upgrade_history.txt"
BASE = Date(2026, 1, 1)
HIST_META = "upgrade_history.json"
THROUGH = "through_routes.json"
# "PNPZ Data PZ.csv" is the name the first exports were committed under.
DATA_FILES = ["PNPZ_Data_PZ.csv", "PNPZ_Data_PN.csv", "PNPZ_Data_RN.csv", "PNPZ_Data_IN.csv", "PNPZ Data PZ.csv"]
CLASSES = {"PZ", "PN", "RN", "IN"}
INV = re.compile(r"^([A-Z]{2})(\d+)$")
DATE = re.compile(r"^\d{4}-\d{2}-\d{2}$")


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True).stdout


def merge(rows, text, classes):
    """Fold one export into rows: key -> most seats seen, noting each class it
    holds in classes. Returns rows read."""
    n = 0
    for r in csv.DictReader(io.StringIO(text)):
        date = (r.get("departure_date") or "").strip()
        m = INV.match((r.get("inventory") or "").strip().upper())
        o = (r.get("origin_airport") or "").strip().upper()
        d = (r.get("destination_airport") or "").strip().upper()
        flight = (r.get("flight_number") or "").strip().upper()
        if not (DATE.match(date) and m and o and d and flight) or m.group(1) not in CLASSES:
            continue
        key = (date, flight, o, d, m.group(1))
        seats = int(m.group(2))
        if seats > rows.get(key, -1):
            rows[key] = seats
        classes.add(m.group(1))
        n += 1
    return n


def load():
    """rows: key -> {snapshot index: seats}. None when the file is in the older
    format, which kept no record of which snapshot showed what."""
    rows, meta = {}, {"snapshots": []}
    if os.path.exists(HIST_TXT):
        with open(HIST_TXT) as f:
            for line in f:
                if not line.strip() or line.startswith("#"):
                    continue
                o, d, flight, fc, days = line.rstrip("\n").split(",", 4)
                for tok in days.split():
                    day, at, runs = tok.partition("@")
                    if not at:
                        return None, meta
                    date = (BASE + timedelta(days=int(day))).isoformat()
                    rows[(date, flight, o, d, fc)] = decode_runs(runs)
    if os.path.exists(HIST_META):
        with open(HIST_META) as f:
            meta = json.load(f)
    return rows, meta


def decode_runs(text):
    out = {}
    for run in text.split("."):
        span, _, seats = run.partition(":")
        a, _, b = span.partition("-")
        for i in range(int(a), int(b or a) + 1):
            out[i] = int(seats or 1)
    return out


def encode_runs(snaps):
    """{3: 2, 4: 2, 5: 2, 9: 1} -> "3-5:2.9": consecutive snapshots with the
    same seats share one run, which keeps the file about twice the old size."""
    items, out, i = sorted(snaps.items()), [], 0
    while i < len(items):
        a, seats = items[i]
        j = i
        while j + 1 < len(items) and items[j + 1][0] == items[j][0] + 1 and items[j + 1][1] == seats:
            j += 1
        b = items[j][0]
        out.append((str(a) if a == b else f"{a}-{b}") + ("" if seats == 1 else f":{seats}"))
        i = j + 1
    return ".".join(out)


def fold(rows, snapshot, idx):
    """Record one snapshot's rows (key -> seats) as snapshot idx."""
    for key, seats in snapshot.items():
        rows.setdefault(key, {})[idx] = seats


def save(rows, meta):
    groups = defaultdict(list)
    for (date, flight, o, d, fc), snaps in rows.items():
        groups[(o, d, flight, fc)].append(((Date.fromisoformat(date) - BASE).days, encode_runs(snaps)))
    with open(HIST_TXT, "w") as f:
        f.write("# United upgrade space ever seen, for the Odds view. Built by .github/scripts/build-upgrade-history.py\n")
        f.write("# origin,destination,flight,class,day@runs  (day = days since 2026-01-01; runs = snapshot indexes a or a-b, :n = seats when not 1)\n")
        for key in sorted(groups):
            days = " ".join(f"{day}@{runs}" for day, runs in sorted(groups[key]))
            f.write(",".join(key) + "," + days + "\n")
    # Not re-sorted: the runs index this list, so it stays in the order the
    # snapshots were added, which is commit order.
    snaps = meta["snapshots"]
    meta = {
        "count": len(snaps),
        "first": snaps[0]["at"][:10] if snaps else "",
        "last": snaps[-1]["at"][:10] if snaps else "",
        "rows": len(rows),
        "snapshots": snaps,
    }
    with open(HIST_META, "w") as f:
        json.dump(meta, f, indent=1)
        f.write("\n")
    print(f"{len(snaps)} snapshots, {len(rows):,} rows")

    pairs = defaultdict(lambda: defaultdict(set))
    for (date, flight, o, d, fc) in rows:
        pairs[flight][(o, d)].add(date)
    found = through_routes.find(pairs)
    with open(THROUGH, "w") as f:
        f.write("{\n" + ",\n".join(json.dumps(k) + ":" + json.dumps(v) for k, v in found.items()) + "\n}\n")
    print(f"{sum(len(v) for v in found.values())} through routes")


def blobs_at(commit):
    """The data files' content ids at a commit: two commits with the same ids
    are the same download committed twice, and count once."""
    out = []
    for path in DATA_FILES:
        try:
            out.append(git("rev-parse", "--short", f"{commit}:{path}").decode().strip())
        except subprocess.CalledProcessError:
            pass
    return " ".join(out)


def add_current(rows, meta):
    commit = git("rev-parse", "--short", "HEAD").decode().strip()
    blobs = blobs_at("HEAD")
    if any(s["commit"] == commit or s.get("blobs") == blobs for s in meta["snapshots"]):
        print(f"{commit}: this download is already in the history")
        return False
    n, classes, snap = 0, set(), {}
    for path in DATA_FILES:
        if os.path.exists(path):
            with open(path, newline="") as f:
                n += merge(snap, f.read(), classes)
    if not n:
        print("No upgrade rows found")
        return False
    fold(rows, snap, len(meta["snapshots"]))
    at = git("log", "-1", "--format=%cI", "HEAD").decode().strip()
    meta["snapshots"].append({"commit": commit, "at": to_utc(at), "rows": n,
                              "classes": sorted(classes), "blobs": blobs})
    return True


def rebuild():
    rows, meta = {}, {"snapshots": []}
    log = git("log", "--reverse", "--format=%h %cI", "--", *DATA_FILES).decode().split("\n")
    seen = set()
    for line in filter(None, log):
        commit, at = line.split(" ", 1)
        blobs = blobs_at(commit)
        if blobs in seen:
            print(f"{commit} {at[:10]}: same files as an earlier commit, skipped")
            continue
        seen.add(blobs)
        n, classes, snap = 0, set(), {}
        for path in DATA_FILES:
            try:
                text = git("show", f"{commit}:{path}").decode("utf-8", "replace")
            except subprocess.CalledProcessError:
                continue  # that file didn't exist at this commit
            n += merge(snap, text, classes)
        if n:
            fold(rows, snap, len(meta["snapshots"]))
            meta["snapshots"].append({"commit": commit, "at": to_utc(at), "rows": n,
                                      "classes": sorted(classes), "blobs": blobs})
            print(f"{commit} {at[:10]}: {n:,} rows")
    return rows, meta


def to_utc(iso):
    return datetime.fromisoformat(iso).astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


if __name__ == "__main__":
    if "--rebuild" in sys.argv:
        save(*rebuild())
    else:
        rows, meta = load()
        if rows is None:
            print("History is in the older format; rebuilding from git history")
            save(*rebuild())
        elif add_current(rows, meta):
            save(rows, meta)
