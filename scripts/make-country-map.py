"""Make assets/countries.json, the small built-in world map Stafett finds the phone's country in
when the phone has no mobile network to ask (lib/src/firstrun/country_map.dart).

    python3 scripts/make-country-map.py ne_50m_admin_0_countries.geojson > assets/countries.json

Input: Natural Earth's 1:50m Admin 0 countries, public domain
(https://github.com/nvkelso/natural-earth-vector, v5.1.2, geojson/ne_50m_admin_0_countries.geojson).
The 1:110m map is smaller but has no Gotland, Åland or Bornholm.
Output: {"<ISO 3166-1 alpha-2>": [[lon, lat, lon, lat, ...], ...]}, one flat list per outer ring,
coordinates rounded to 0.01 degree. Holes are left out: at this scale they are lakes and enclaves
whose country the surrounding one is close enough to. Countries without a code are left out.
"""
import json
import sys

# Areas Natural Earth gives a code of their own that belong to a country's mesh: Åland (AX) is Finland's.
PART_OF = {"AX": "FI"}


def main(path):
    data = json.load(open(path, encoding="utf-8"))
    out = {}
    for feature in data["features"]:
        props = feature["properties"]
        code = props.get("ISO_A2_EH") or props.get("ISO_A2")
        if not code or code == "-99" or len(code) != 2:
            continue
        geom = feature["geometry"]
        polygons = geom["coordinates"] if geom["type"] == "MultiPolygon" else [geom["coordinates"]]
        for polygon in polygons:
            ring = polygon[0]
            flat = []
            for lon, lat in ring:
                flat += [round(lon, 2), round(lat, 2)]
            code = PART_OF.get(code.upper(), code.upper())
            out.setdefault(code, []).append(flat)
    json.dump(dict(sorted(out.items())), sys.stdout, separators=(",", ":"))


if __name__ == "__main__":
    main(sys.argv[1])
