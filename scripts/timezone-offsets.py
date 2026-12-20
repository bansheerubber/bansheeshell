#!/usr/bin/env python3
"""Print the current UTC offset of each IANA time zone named on the command
line, and the local zone, as one line of JSON, for example
{"local": "Pacific/Auckland", "zones": {"Pacific/Auckland": {"offset": 780,
"abbreviation": "NZDT"}, "Asia/Kolkata": {"offset": 330, "abbreviation": "IST"}}}

Offsets are in minutes east of UTC and take daylight saving into account.
Abbreviations that are only a number, like "+05", are left out. Zones that the
system's time zone database doesn't know are missing. `local` is null if the
local zone can't be named.
"""

import datetime
import json
import os
import sys
import zoneinfo


def local_zone():
    name = os.environ.get("TZ", "").lstrip(":")
    if name:
        return name
    try:
        target = os.path.realpath("/etc/localtime")
    except OSError:
        return None
    marker = "/zoneinfo/"
    if marker in target:
        return target.split(marker, 1)[1]
    return None


def main():
    now = datetime.datetime.now(datetime.timezone.utc)
    zones = {}
    for name in sys.argv[1:]:
        try:
            zone = zoneinfo.ZoneInfo(name)
        except (zoneinfo.ZoneInfoNotFoundError, ValueError):
            continue
        local = now.astimezone(zone)
        abbreviation = local.tzname() or ""
        zones[name] = {
            "offset": round(local.utcoffset().total_seconds() / 60),
            "abbreviation": abbreviation if abbreviation.isalpha() else "",
        }
    print(json.dumps({"local": local_zone(), "zones": zones}))


if __name__ == "__main__":
    main()
