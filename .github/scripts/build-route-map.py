#!/usr/bin/env python3
"""Build route_map.json for the Route Map tab.

Source: Jonty/airline-route-data on GitHub, a weekly scrape of every
passenger airport's outbound nonstop routes and the airlines flying them.
The upstream file is ~23 MB of pretty JSON; this packs it to ~1.6 MB
(~600 KB gzipped) so a phone can load it in one go:

  airports: {IATA: [lat, lon, city, country_code, name, continent]}
  carriers: {IATA: name}
  routes:   {IATA: [[dest, km, minutes, "AA UA"], ...]}   outbound only
  updated:  ISO date of the build

It also writes airport_regions.json beside it: just each airport's region,
{"NA": "ABE ABQ …", "EU": …}, ~20 KB, so the rest of the app can place an
airport in a region without loading the route data. A "USA" key lists the
United States' airports (country code US, so Alaska and Hawaii but not
Puerto Rico or Guam) for the "USA" choice beside the regions; an airport
there is in NA too, so readers that want one region per airport skip it.
A "countries" key maps each country code to its airports, {"JP": "CTS FUK …"},
for the country boxes under a region in UA Upgrades.

Usage: build-route-map.py [output path]   (default: route_map.json)
"""
import datetime
import json
import os
import sys
import urllib.request

SRC = "https://raw.githubusercontent.com/Jonty/airline-route-data/main/airline_routes.json"

# Upstream's continent tags are uneven: some airports are tagged differently
# from the rest of their country (an Indian airport in North America, a
# Brazilian one in Europe), some not at all, and all of Russia is Europe.
# So each airport
# takes its country's region (the tag most of that country's airports
# carry), with these exceptions:
#   - territories whose upstream majority is wrong: the Dutch Caribbean is
#     tagged Europe, American Samoa North America, Timor-Leste Oceania;
#   - Turkey and Cyprus are Europe (the app's lists already had Turkey);
#   - Russia east of the Urals (60°E) is Asia.
COUNTRY_REGION = {"SX": "NA", "CW": "NA", "BQ": "NA", "AS": "OC", "TL": "AS", "TR": "EU", "CY": "EU"}
URALS_LON = 60


def fix_regions(airports):
    """Set each airport's region (index 5) by the rules above, in place.
    Returns the codes whose region changed."""
    votes = {}
    for a in airports.values():
        if a[5]:
            votes.setdefault(a[3], {}).setdefault(a[5], 0)
            votes[a[3]][a[5]] += 1
    region = {cc: max(sorted(v), key=lambda k: v[k]) for cc, v in votes.items()}
    region.update(COUNTRY_REGION)
    changed = []
    for code, a in airports.items():
        cc, r = a[3], region.get(a[3], a[5])
        if cc == "RU":
            r = "AS" if a[1] >= URALS_LON else "EU"
        if r != a[5]:
            changed.append(code)
            a[5] = r
    return changed


def main(out_path):
    with urllib.request.urlopen(SRC, timeout=120) as r:
        data = json.load(r)

    airports, carriers, routes = {}, {}, {}
    for code, a in data.items():
        try:
            lat, lon = float(a["latitude"]), float(a["longitude"])
        except (KeyError, TypeError, ValueError):
            continue  # an airport with no position can't go on the map
        airports[code] = [round(lat, 3), round(lon, 3), a.get("city_name") or "",
                          a.get("country_code") or "", a.get("name") or "",
                          a.get("continent") or ""]
        out = []
        for rt in a.get("routes") or []:
            codes = []
            for c in rt.get("carriers") or []:
                if c.get("iata"):
                    carriers.setdefault(c["iata"], c.get("name") or c["iata"])
                    codes.append(c["iata"])
            if rt.get("iata") and codes:
                out.append([rt["iata"], rt.get("km") or 0, rt.get("min") or 0, " ".join(codes)])
        if out:
            routes[code] = out

    fix_regions(airports)

    # A sanity floor: a truncated or broken download must not replace good data.
    n = sum(len(v) for v in routes.values())
    if len(airports) < 2000 or n < 30000:
        sys.exit(f"refusing to write: only {len(airports)} airports / {n} routes")

    doc = {"updated": datetime.date.today().isoformat(), "airports": airports,
           "carriers": carriers, "routes": routes}
    # Keep the old date when nothing else changed, so an unchanged week
    # doesn't make a commit just to bump it.
    try:
        with open(out_path, encoding="utf-8") as f:
            old = json.load(f)
        if all(old.get(k) == doc[k] for k in ("airports", "carriers", "routes")):
            doc["updated"] = old.get("updated", doc["updated"])
    except (OSError, ValueError):
        pass
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(doc, f, separators=(",", ":"), ensure_ascii=False, sort_keys=True)
    print(f"{out_path}: {len(airports)} airports, {len(carriers)} airlines, {n} routes")
    write_regions(airports, os.path.join(os.path.dirname(out_path), "airport_regions.json"))


def write_regions(airports, path):
    by, countries = {}, {}
    for code in sorted(airports):
        if airports[code][5]:
            by.setdefault(airports[code][5], []).append(code)
        if airports[code][3] == "US":
            by.setdefault("USA", []).append(code)
        if airports[code][3]:
            countries.setdefault(airports[code][3], []).append(code)
    doc = {r: " ".join(c) for r, c in by.items()}
    doc["countries"] = {k: " ".join(c) for k, c in countries.items()}
    with open(path, "w", encoding="utf-8") as f:
        json.dump(doc, f, separators=(",", ":"), sort_keys=True)
        f.write("\n")
    print(f"{path}: {sum(len(c) for k, c in by.items() if k != 'USA')} airports, {len(by.get('USA', []))} in the USA")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "route_map.json")
