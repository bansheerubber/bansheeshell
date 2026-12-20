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

Everything is simplified before it is cut, so the land zones and the ocean
zones are cut with the very same coastline. Simplifying afterwards simplifies
each side of a coast differently, and the two cross over each other in
thousands of places.

Cut back to the coast, many island zones (the Maldives, Kiribati, Bermuda, ...)
are far smaller than a pixel, so they couldn't be seen or hovered. Zones that
come out missing or smaller than --min-area are taken instead from an uncut
copy given with --small-zones, where their 12 miles of sea make them small dots.
They are drawn over the ocean zones.

    npx mapshaper -i ne_10m_land.geojson ne_10m_minor_islands.geojson \\
        combine-files -merge-layers force \\
        -clip bbox=-180,-60,180,85 \\
        -simplify interval=3km keep-shapes \\
        -o land.json format=geojson
    npx mapshaper combined-with-oceans.json \\
        -clip bbox=-180,-60,180,85 \\
        -simplify interval=3km keep-shapes \\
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
    npx mapshaper zones.json \\
        -proj natearth densify \\
        -o projected-uncut.json format=geojson precision=0.1

    python scripts/generate-timezone-map.py --projected \\
        --small-zones projected-uncut.json projected.json > maps/timezones.svg

Any of mapshaper's projections works the same way (`-proj robinson`,
`-proj eqearth`, ...). `densify` adds points along long edges before projecting,
so that lines like the ocean zones' meridians, stored as just their two ends,
bend with the projection rather than staying straight. With `--projected`, the
coordinates are taken as already projected, with y pointing north, and scaled
to fit the map's width.

Without `--projected`, the coordinates are taken as longitude and latitude, and
the map is equirectangular, from 85°N to 60°S (leave out `-proj` above).

Either way the map is 36000 SVG units wide. Coordinates are whole numbers, so
the width sets their precision; at 3600 units wide, small islands were only a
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


def ring_area(points):
    """The signed area a ring encloses, in SVG units."""
    return sum(points[i - 1][0] * points[i][1] - points[i][0] * points[i - 1][1]
               for i in range(len(points))) / 2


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
    parser.add_argument("--small-zones", metavar="FILE",
                        help="GeoJSON time zones, in the same coordinates, to take zones from when "
                             "they are missing from the input or smaller than --min-area there")
    parser.add_argument("--min-area", type=float, default=7000,
                        help="the smallest area a zone may have before it is taken from --small-zones, "
                             "in SVG units (default 7000: about 3 by 3 pixels on a 1300 pixel wide map)")
    arguments = parser.parse_args()

    def read(path):
        with open(path) as file:
            return [feature for feature in json.load(file)["features"] if feature.get("geometry")]

    features = read(arguments.input)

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

    if arguments.small_zones:
        small = {}
        for feature in read(arguments.small_zones):
            small.setdefault(feature["properties"]["tzid"], []).extend(zone_rings(feature["geometry"], project))
        for tzid, rings in small.items():
            area = abs(sum(ring_area(ring) for ring in zones.get(tzid, [])))
            if area < arguments.min_area and rings:
                zones[tzid] = rings

    print(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {WIDTH} {height}" '
          f'width="{WIDTH}" height="{height}" fill-rule="evenodd">')
    # The ocean zones first, so that the small islands from --small-zones,
    # which overlap them, are drawn on top.
    for tzid in sorted(zones, key=lambda tzid: (not tzid.startswith("Etc/"), tzid)):
        if zones[tzid]:
            print(f'<path data-tzid="{tzid}" d="{path_data(zones[tzid])}"/>')
    print("</svg>")


if __name__ == "__main__":
    main()
