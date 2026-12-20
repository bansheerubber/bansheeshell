#!/usr/bin/env python3
"""Turns timezone boundaries into the SVG map that widgets/WorldClock.qml reads.

The input is a GeoJSON file of IANA time zones with a `tzid` property on each
feature, such as timezone-boundary-builder's "timezones-with-oceans" release
(https://github.com/evansiroky/timezone-boundary-builder/releases), simplified
first so the map stays small, for example with mapshaper:

    npx mapshaper combined-with-oceans.json \\
        -clip bbox=-180,-60,180,85 \\
        -simplify 1.5% keep-shapes planar -filter-slivers \\
        -o simplified.json format=geojson precision=0.05

    python scripts/generate-timezone-map.py simplified.json > timezones.svg

The map is equirectangular, at ten SVG units to a degree, from 85°N to 60°S.
Each zone is one <path> with its IANA name in `data-tzid`, and each path's `d`
uses only absolute M, L and Z commands, which is all the widget's parser reads.
"""

import json
import sys

SCALE = 10
NORTH = 85
SOUTH = -60
WIDTH = 360 * SCALE
HEIGHT = (NORTH - SOUTH) * SCALE


def ring_path(ring):
    points = []
    for lon, lat in ring:
        point = (round((lon + 180) * SCALE), round((NORTH - lat) * SCALE))
        # Rounding to whole units folds near points together.
        if not points or points[-1] != point:
            points.append(point)
    if len(points) > 1 and points[0] == points[-1]:
        points.pop()
    if len(points) < 3:
        return ""
    head, *rest = points
    return f"M{head[0]} {head[1]}" + "".join(f"L{x} {y}" for x, y in rest) + "Z"


def feature_path(geometry):
    if geometry["type"] == "Polygon":
        polygons = [geometry["coordinates"]]
    elif geometry["type"] == "MultiPolygon":
        polygons = geometry["coordinates"]
    else:
        return ""
    return "".join(ring_path(ring) for polygon in polygons for ring in polygon)


def main():
    with open(sys.argv[1]) as file:
        features = json.load(file)["features"]

    print(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {WIDTH} {HEIGHT}" '
          f'width="{WIDTH}" height="{HEIGHT}" fill-rule="evenodd">')
    for feature in sorted(features, key=lambda f: f["properties"]["tzid"]):
        if not feature.get("geometry"):
            continue
        path = feature_path(feature["geometry"])
        if path:
            tzid = feature["properties"]["tzid"]
            print(f'<path data-tzid="{tzid}" d="{path}"/>')
    print("</svg>")


if __name__ == "__main__":
    main()
