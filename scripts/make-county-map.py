"""Make assets/counties.json, the built-in map of Sweden's counties that the radio check finds the
county in from a position (lib/src/app/companion_guidelines.dart), in the format of
assets/countries.json (lib/src/firstrun/country_map.dart).

    python3 scripts/make-county-map.py ../meshcore-regional-template/assets/se-lan.geojson > assets/counties.json

Input: the county shapes the website's config check uses (se-lan.geojson, properties.scb, [lon, lat]
rings). Output: {"<SCB code>": [[lon, lat, lon, lat, ...], ...]}, one flat list per outer ring,
coordinates rounded to 0.001 degree (about 100 m). Holes are left out.
"""
import json
import sys


def main(path):
    data = json.load(open(path, encoding="utf-8"))
    out = {}
    for feature in data["features"]:
        code = feature["properties"]["scb"]
        geom = feature["geometry"]
        polygons = geom["coordinates"] if geom["type"] == "MultiPolygon" else [geom["coordinates"]]
        for polygon in polygons:
            flat = []
            for lon, lat in polygon[0]:
                flat += [round(lon, 3), round(lat, 3)]
            out.setdefault(code, []).append(flat)
    json.dump(dict(sorted(out.items())), sys.stdout, separators=(",", ":"))


if __name__ == "__main__":
    main(sys.argv[1])
