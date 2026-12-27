#!/usr/bin/env python3
"""Turns timezone boundaries into the SVG map that widgets/WorldClock.qml reads.

The input is a GeoJSON file of IANA time zones with a `tzid` property on each
feature, such as timezone-boundary-builder's "timezones-with-oceans" release
(https://github.com/evansiroky/timezone-boundary-builder/releases), simplified
first so the map stays small. maps/timezones.svg is made with mapshaper, in the
Natural Earth projection.

The land zones in that release reach 12 nautical miles out to sea, which fills
in straits and joins islands to each other and to the mainland (Japan joins
Korea and Sakhalin), so they are cut back to the coast with Natural Earth's land
and minor islands (https://github.com/nvkelso/natural-earth-vector,
geojson/ne_10m_land.geojson and geojson/ne_10m_minor_islands.geojson). The
ocean zones, which are bands 15 degrees wide, are remade as their bands less the
same land, so they meet the land zones at the coast; left as they were, they
stop 12 miles out, and their edges trace the old coastlines.

Some zones in that release overlap, where two times are in use. Asia/Urumqi,
Xinjiang's unofficial local time, lies over the whole of Xinjiang, which is also
in Asia/Shanghai, China's one official time; it is left out, so Xinjiang is
part of China with no border through it. The rest are small disputed areas
(Abyei, Abkhazia, South Ossetia, the West Bank), left as they are; the widget
takes the zone drawn on top there.

Everything is simplified before it is cut, so the land zones and the ocean
zones are cut with the very same coastline. Simplifying afterwards simplifies
each side of a coast differently, and the two cross over each other in
thousands of places.

The map is drawn about 1300 pixels wide, so a pixel is about 30km at the
equator. Lines are simplified to 12km steps, under half a pixel, and islands
under 1000 square kilometres, about a pixel, are dropped, along with the zones
that are only such islands (the Maldives, Kiribati, Bermuda, ...): they were
too small to see or hover. Every point costs time when a zone is highlighted;
at 3km steps, with every island, the map had five times as many points, and the
slowest zone took ten times as long to highlight.

    npx mapshaper -i ne_10m_land.geojson ne_10m_minor_islands.geojson \\
        combine-files -merge-layers force \\
        -clip bbox=-180,-60,180,85 \\
        -filter-islands min-area=1000km2 \\
        -simplify interval=12km \\
        -o land.json format=geojson
    npx mapshaper combined-with-oceans.json \\
        -filter 'tzid !== "Asia/Urumqi"' \\
        -clip bbox=-180,-60,180,85 \\
        -simplify interval=12km \\
        -o zones.json format=geojson
    npx mapshaper zones.json \\
        -filter '!tzid.startsWith("Etc/")' -clip land.json \\
        -o land-zones.json format=geojson
    npx mapshaper zones.json \\
        -filter 'tzid.startsWith("Etc/")' -rectangles -erase land.json \\
        -o ocean-zones.json format=geojson
    npx mapshaper -i land-zones.json ocean-zones.json \\
        combine-files -merge-layers force \\
        -proj natearth densify \\
        -o projected.json format=geojson precision=0.1

    python scripts/generate-timezone-map.py --projected projected.json > maps/timezones.svg

Any of mapshaper's projections works the same way (`-proj robinson`,
`-proj eqearth`, ...). `densify` adds points along long edges before projecting,
so that lines like the ocean zones' meridians, stored as just their two ends,
bend with the projection rather than staying straight. With `--projected`, the
coordinates are taken as already projected, with y pointing north, and scaled
to fit the map's width.

Without `--projected`, the coordinates are taken as longitude and latitude, and
the map is equirectangular, from 85°N to 60°S (leave out `-proj` above).

Either way the map is 36000 SVG units wide. Coordinates are whole numbers, so
the width sets their precision; at 3600 units wide, small features were only a
few units across, and Qt's curve renderer, which draws the highlighted zones,
misjudged their fill and left black streaks beside them.

Each zone is one <path> with its IANA name in `data-tzid`, and each path's `d`
uses only absolute M, L and Z commands, which is all the widget's parser reads.
"""

import argparse
import json
import math

WIDTH = 36000

# The equirectangular map's latitude range.
NORTH = 85
SOUTH = -60


def rings_of(geometry):
    if geometry["type"] == "Polygon":
        return list(geometry["coordinates"])
    if geometry["type"] == "MultiPolygon":
        return [ring for polygon in geometry["coordinates"] for ring in polygon]
    return []


def cross(origin, a, b):
    return (a[0] - origin[0]) * (b[1] - origin[1]) - (a[1] - origin[1]) * (b[0] - origin[0])


def remove_straight_points(points):
    """Drops each point that lies on a straight line through its neighbours:
    points partway along a straight edge, and the tips of zero-width spikes
    and fold-backs, which rounding to whole units leaves behind. None of them
    change the shape's area, but Qt's curve renderer, which draws the
    highlighted zones, is very slow on the spikes and fold-backs: they took
    Asia/Shanghai 2.5s to process, rather than 10ms."""
    changed = True
    while changed and len(points) >= 3:
        changed = False
        kept = []
        for i, point in enumerate(points):
            previous = kept[-1] if kept else points[i - 1]
            following = points[(i + 1) % len(points)]
            if cross(previous, point, following) == 0:
                changed = True
            else:
                kept.append(point)
        points = kept
    return points


def zone_rings(geometry, project):
    """A zone's rings in SVG units, ready to write; rings that come to nothing
    are left out."""
    return [points for points in (ring_points(ring, project) for ring in rings_of(geometry))
            if points]


def ring_points(ring, project):
    points = []
    for coordinate in ring:
        point = project(coordinate[0], coordinate[1])
        # Rounding to whole units folds near points together.
        if not points or points[-1] != point:
            points.append(point)
    if len(points) > 1 and points[0] == points[-1]:
        points.pop()
    points = remove_straight_points(points)
    return points if len(points) >= 3 else []


def path_data(rings):
    return "".join(
        f"M{head[0]} {head[1]}" + "".join(f"L{x} {y}" for x, y in rest) + "Z"
        for head, *rest in rings)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("input", help="GeoJSON time zones, with a tzid property on each feature")
    parser.add_argument("--projected", action="store_true",
                        help="the coordinates are already projected, rather than longitude and latitude")
    arguments = parser.parse_args()

    with open(arguments.input) as file:
        features = [feature for feature in json.load(file)["features"] if feature.get("geometry")]

    if arguments.projected:
        xs = [c[0] for f in features for ring in rings_of(f["geometry"]) for c in ring]
        ys = [c[1] for f in features for ring in rings_of(f["geometry"]) for c in ring]
        left, right, bottom, top = min(xs), max(xs), min(ys), max(ys)
        scale = WIDTH / (right - left)
        height = math.ceil((top - bottom) * scale)

        def project(x, y):
            return (round((x - left) * scale), round((top - y) * scale))
    else:
        scale = WIDTH / 360
        height = round((NORTH - SOUTH) * scale)

        def project(lon, lat):
            return (round((lon + 180) * scale), round((NORTH - lat) * scale))

    # Each zone's rings, keyed by IANA name. A zone split over several
    # features has its rings gathered into one path.
    zones = {}
    for feature in features:
        zones.setdefault(feature["properties"]["tzid"], []).extend(zone_rings(feature["geometry"], project))

    print(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {WIDTH} {height}" '
          f'width="{WIDTH}" height="{height}" fill-rule="evenodd">')
    for tzid in sorted(zones):
        if zones[tzid]:
            print(f'<path data-tzid="{tzid}" d="{path_data(zones[tzid])}"/>')
    print("</svg>")


if __name__ == "__main__":
    main()
