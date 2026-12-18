"""Find flights that make a stop under one flight number, for the history build.

Seat Aero lists a one-stop flight three ways: UA152 is LAX->HKG, HKG->SGN, and
the whole trip LAX->SGN. Space on the whole trip is space on each leg, but a
view looking for LAX->HKG never sees a row filed as LAX->SGN. This works out
which flights those are, so the app can count A->C space on A->B and B->C.

A flight number counts as A->B->C when the data holds all three pairs under it,
A->C and A->B share a departure date at least once, and B is genuinely on the
way (the legs are at most 25% longer than flying A->C direct). The last two
throw out flight numbers reused for unrelated routes, which domestic numbers
often are.

The second leg leaves B on a later date when the first leg crosses midnight or
the date line (UA152 leaves LAX on the 23rd and HKG on the 24th). The offset is
estimated from the first leg's departure time in ua_schedule.json (noon when it
has none), the great-circle flight time and both airports' time zones.
"""
import json, math, re
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo


def _airport_tz(index_html="index.html"):
    s = open(index_html, encoding="utf-8").read()
    i = s.index("var AIRPORT_TZ = {")
    return dict(re.findall(r'"([A-Z]{3})"\s*:\s*"([^"]+)"', s[i:s.index("};", i)]))


def _km(a, b):
    la1, lo1, la2, lo2 = map(math.radians, (a[0], a[1], b[0], b[1]))
    h = math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2
    return 6371 * 2 * math.asin(math.sqrt(h))


def _utc_offset_hours(code, coords, tzmap, when):
    tz = tzmap.get(code)
    if tz:
        try:
            return ZoneInfo(tz).utcoffset(when).total_seconds() / 3600
        except Exception:
            pass
    return round(coords[code][1] / 15)          # solar time: close enough for a day count


def leg2_offset(flight, a, b, coords, tzmap, schedule, ref=datetime(2027, 1, 15, 12)):
    val = schedule.get(f"{flight} {a}-{b}") or "12:00/"
    if isinstance(val, dict):                               # times vary by date: any sample will do
        val = next(iter(val))
    dep = val.split("/")[0]
    try:
        hh, mm = map(int, dep.split(":"))
    except ValueError:
        hh, mm = 12, 0
    depart = ref.replace(hour=hh, minute=mm)
    hours = _km(coords[a], coords[b]) / 830 + 0.6          # cruise plus taxi, climb and descent
    off = _utc_offset_hours(b, coords, tzmap, ref) - _utc_offset_hours(a, coords, tzmap, ref)
    leave_b = depart + timedelta(hours=hours + off + 1.0)  # at least an hour on the ground
    return (leave_b.date() - depart.date()).days


def find(pairs_by_flight, route_map="route_map.json", schedule_path="ua_schedule.json", index_html="index.html"):
    """pairs_by_flight: flight -> {(origin, destination): set of departure dates}.
    Returns {flight: [[A, B, C, days_until_leg2], ...]}."""
    coords = {k: (v[0], v[1]) for k, v in json.load(open(route_map))["airports"].items()}
    schedule = json.load(open(schedule_path))
    tzmap = _airport_tz(index_html)
    out = {}
    for flight, pairs in pairs_by_flight.items():
        for a, c in pairs:
            for a2, b in pairs:
                if a2 != a or b == c or (b, c) not in pairs:
                    continue
                if not all(x in coords for x in (a, b, c)) or not (pairs[(a, c)] & pairs[(a, b)]):
                    continue
                direct = _km(coords[a], coords[c])
                if direct < 200 or _km(coords[a], coords[b]) + _km(coords[b], coords[c]) > 1.25 * direct:
                    continue
                out.setdefault(flight, []).append([a, b, c, leg2_offset(flight, a, b, coords, tzmap, schedule)])
    return {f: sorted(v) for f, v in sorted(out.items())}
