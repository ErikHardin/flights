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

Usage: build-route-map.py [output path]   (default: route_map.json)
"""
import datetime
import json
import sys
import urllib.request

SRC = "https://raw.githubusercontent.com/Jonty/airline-route-data/main/airline_routes.json"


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


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "route_map.json")
