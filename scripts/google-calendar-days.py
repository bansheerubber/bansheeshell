#!/usr/bin/env python3
"""Print the Google Calendar events on each day in a date range, as one line of
JSON, for example
{"start": "2026-11-29", "end": "2027-01-03", "events": {"2026-12-10": [
    {"summary": "Dentist", "allDay": false,
     "start": "2026-12-10T09:00:00-08:00", "end": "2026-12-10T10:00:00-08:00"}]}}.
Days without events are left out. An all day event's start and end are dates,
with the end exclusive. Each day's events are all day ones first, then by start.

Usage: google-calendar-days.py <config dir> <start date> <end date>

Dates are YYYY-MM-DD in local time, and the end date is exclusive. Every
calendar shown in the Google Calendar sidebar is checked. An event marks every
local day it touches, and is listed on each. "start" and "end" echo the requested range so callers
can tell which request a reply belongs to. If anything goes wrong, nothing is
printed and the error goes to stderr; the exit code is always 0 so callers only
have to read stdout.

The config dir holds the OAuth client in google-client-id and
google-client-secret, and the refresh token in google-token, which
google-calendar-auth.py writes. A fresh access token is fetched from the
refresh token on every run, so the files are only read.
"""

import json
import os
import sys
import urllib.parse
import urllib.request
from datetime import date, datetime, time, timedelta

API = "https://www.googleapis.com/calendar/v3"
TOKEN_URL = "https://oauth2.googleapis.com/token"


def read(path):
    with open(path) as file:
        return file.read().strip()


def access_token(config_dir):
    body = urllib.parse.urlencode({
        "client_id": read(os.path.join(config_dir, "google-client-id")),
        "client_secret": read(os.path.join(config_dir, "google-client-secret")),
        "refresh_token": read(os.path.join(config_dir, "google-token")),
        "grant_type": "refresh_token",
    }).encode()
    with urllib.request.urlopen(TOKEN_URL, body, timeout=10) as response:
        return json.load(response)["access_token"]


def get(token, path, params):
    url = f"{API}{path}?{urllib.parse.urlencode(params)}"
    request = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"})
    with urllib.request.urlopen(request, timeout=10) as response:
        return json.load(response)


def get_all(token, path, params):
    """Yields every item of a paged list."""
    params = dict(params)
    while True:
        page = get(token, path, params)
        yield from page.get("items", [])
        if "nextPageToken" not in page:
            return
        params["pageToken"] = page["nextPageToken"]


def event_days(event):
    """Yields every local date an event touches."""
    start, end = event["start"], event["end"]

    if "date" in start:
        # All day; the end date is exclusive.
        first = date.fromisoformat(start["date"])
        last = date.fromisoformat(end["date"]) - timedelta(days=1)
    else:
        start_time = datetime.fromisoformat(start["dateTime"]).astimezone()
        end_time = datetime.fromisoformat(end["dateTime"]).astimezone()
        first = start_time.date()
        last = end_time.date()
        # Ending exactly at midnight doesn't reach into that day.
        if end_time.time() == time(0) and last > first:
            last -= timedelta(days=1)

    day = first
    while day <= last:
        yield day
        day += timedelta(days=1)


def event_entry(event):
    """The parts of an event the calendar shows, and a key that sorts all day
    events first and the rest by start."""
    start, end = event["start"], event["end"]
    all_day = "date" in start
    entry = {
        "summary": event.get("summary", "(No title)"),
        "allDay": all_day,
        "start": start["date"] if all_day else start["dateTime"],
        "end": end["date"] if all_day else end["dateTime"],
    }
    sort_key = (0, 0) if all_day else (1, datetime.fromisoformat(start["dateTime"]).timestamp())
    return entry, sort_key


def main():
    config_dir, start_text, end_text = sys.argv[1:4]
    try:
        start = date.fromisoformat(start_text)
        end = date.fromisoformat(end_text)
        local_zone = datetime.now().astimezone().tzinfo
        time_min = datetime.combine(start, time(0), local_zone).isoformat()
        time_max = datetime.combine(end, time(0), local_zone).isoformat()

        token = access_token(config_dir)
        calendars = [
            calendar["id"]
            for calendar in get_all(token, "/users/me/calendarList", {})
            if calendar.get("selected")
        ]

        days = {}
        for calendar_id in calendars:
            events = get_all(token, f"/calendars/{urllib.parse.quote(calendar_id)}/events", {
                "timeMin": time_min,
                "timeMax": time_max,
                "singleEvents": "true",
                "maxResults": 2500,
            })
            for event in events:
                if event.get("status") == "cancelled":
                    continue
                entry = event_entry(event)
                for day in event_days(event):
                    if start <= day < end:
                        days.setdefault(day.isoformat(), []).append(entry)

    except Exception as error:
        print(f"google-calendar-days: {error}", file=sys.stderr)
        return

    print(json.dumps({
        "start": start_text,
        "end": end_text,
        "events": {
            day: [entry for entry, _ in sorted(entries, key=lambda pair: pair[1])]
            for day, entries in sorted(days.items())
        },
    }))


if __name__ == "__main__":
    main()
