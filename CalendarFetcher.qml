pragma Singleton

import Quickshell
import QtQuick
import Quickshell.Io

// Fetches and caches the Google Calendar events on each day, for the calendar.
//
// Every 10 minutes it prefetches the calendar grids of the current month and
// the 12 months either side. Months outside that are fetched one at a time when
// the calendar asks for them with `requestMonth`, unless a prefetch covers them
// or their own fetch is under 10 minutes old. Both kinds of fetch are stored in
// the same cache.
Singleton {
    id: fetcher

    // How long a single month fetch stays fresh, in seconds.
    readonly property int lifetime: 600

    // Whether a fetch is running.
    readonly property bool fetching: prefetchProcess.running || monthProcess.running

    // Whether Google Calendar is set up, going by the google-client-id file.
    // Nothing is fetched, and the calendar can't be opened, without it.
    property bool available: false

    FileView {
        path: Qt.resolvedUrl("./google-client-id")
        onLoaded: fetcher.available = true
        onLoadFailed: fetcher.available = false
    }

    PersistentProperties {
        id: persistentState

        // The cache, as a list of entries:
        //   data: the events, as lists keyed by "yyyy-MM-dd" day (see
        //     google-calendar-days.py); days without events are missing
        //   lastFetch: when it was fetched, in seconds
        //   isPrefetched: whether it came from the 10 minute prefetch
        //   startMonthYear, endMonthYear: the first and last months whose
        //     calendar grids it covers, as [0-based month, year]
        // Replaced rather than changed in place, so bindings on it update.
        property var cache: []
    }

    // The cache's entries; empty while the shell starts, before the persisted
    // cache is a list.
    readonly property var entries: Array.isArray(persistentState.cache) ? persistentState.cache : []

    // The range the running prefetch is fetching, as { startMonthYear,
    // endMonthYear }.
    property var prefetchRange: null

    // A month asked for while a month fetch was running, as [month, year],
    // fetched once that one finishes. Only the latest is kept.
    property var waitingMonth: null

    // A [month, year] as a count of months, so months compare in order.
    function monthIndex(monthYear) {
        return monthYear[1] * 12 + monthYear[0];
    }

    // Whether a cache entry covers a month.
    function entryCovers(entry, month, year) {
        const index = monthIndex([month, year]);
        return monthIndex(entry.startMonthYear) <= index && index <= monthIndex(entry.endMonthYear);
    }

    // The cache entry for a month: a prefetch covering it if there is one,
    // otherwise its single month fetch, otherwise null.
    function entryFor(month, year) {
        let found = null;
        for (const entry of entries) {
            if (!entryCovers(entry, month, year)) {
                continue;
            }
            if (entry.isPrefetched) {
                return entry;
            }
            found = entry;
        }
        return found;
    }

    // The events on the days of a month's calendar grid, as lists keyed by
    // "yyyy-MM-dd" day. Empty until the month has been fetched.
    function eventsFor(month, year) {
        const entry = entryFor(month, year);
        return entry ? entry.data : {};
    }

    // Fetches a month on its own, unless a prefetch covers it or its own fetch
    // is under 10 minutes old. A stale entry stays on show until the new one
    // replaces it.
    function requestMonth(month, year) {
        if (!available) {
            return;
        }

        const entry = entryFor(month, year);
        if (entry && (entry.isPrefetched || Date.now() / 1000 - entry.lastFetch < lifetime)) {
            return;
        }

        if (monthProcess.running) {
            waitingMonth = [month, year];
            return;
        }

        monthProcess.command = command({ startMonthYear: [month, year], endMonthYear: [month, year] });
        monthProcess.running = true;
    }

    // The script command fetching from the first day of the first month's grid
    // to the end of the last month's.
    function command(range) {
        const start = gridRange(range.startMonthYear[1], range.startMonthYear[0]).start;
        const end = gridRange(range.endMonthYear[1], range.endMonthYear[0]).end;
        return [
            Qt.resolvedUrl("./scripts/google-calendar-days.py").toString().replace(/^file:\/\//, ""),
            Qt.resolvedUrl(".").toString().replace(/^file:\/\//, ""),
            Qt.formatDate(start, "yyyy-MM-dd"),
            Qt.formatDate(end, "yyyy-MM-dd"),
        ];
    }

    // Adds a fetch's output to the cache. A prefetch replaces the previous one
    // and any single month fetches inside its range; a single month fetch
    // replaces that month's previous one. Returns whether the output parsed.
    //
    // A single month fetch's month is read from the output, whose start is the
    // first day of the month's grid, rather than remembered: the next month
    // fetch can start before this one's output is in.
    function store(text, range, isPrefetched) {
        let result;
        try {
            result = JSON.parse(text);
        } catch (error) {
            console.error("Failed to fetch calendar", text);
            return false;
        }

        if (!range) {
            // A grid starts at most 6 days before the 1st, so 6 days after its
            // start is always in the month.
            const parts = result.start.split("-");
            const inMonth = new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]) + 6);
            const monthYear = [inMonth.getMonth(), inMonth.getFullYear()];
            range = { startMonthYear: monthYear, endMonthYear: monthYear };
        }

        const entry = {
            data: result.events,
            lastFetch: Date.now() / 1000,
            isPrefetched: isPrefetched,
            startMonthYear: range.startMonthYear,
            endMonthYear: range.endMonthYear,
        };
        const kept = entries.filter(other => {
            if (isPrefetched) {
                return !other.isPrefetched && !entryCovers(entry, other.startMonthYear[0], other.startMonthYear[1]);
            }
            return other.isPrefetched || monthIndex(other.startMonthYear) !== monthIndex(entry.startMonthYear);
        });
        persistentState.cache = kept.concat([entry]);
        return true;
    }

    // The calendar grid for a 0-based month: every week the month touches,
    // from the Sunday on or before the 1st. `end` is exclusive.
    function gridRange(year, month) {
        const leading = new Date(year, month, 1).getDay();
        const days = new Date(year, month + 1, 0).getDate();
        const count = Math.ceil((leading + days) / 7) * 7;
        return {
            start: new Date(year, month, 1 - leading),
            end: new Date(year, month, 1 - leading + count),
        };
    }

    // The prefetch of the current month and the 12 months either side.
    Process {
        id: prefetchProcess

        stdout: StdioCollector {
            onStreamFinished: {
                console.log("Calendar prefetched");

                if (fetchTimer.interval !== 600 * 1000) {
                    fetchTimer.interval = 600 * 1000;
                    fetchTimer.restart();
                }

                // probably not connected to the internet
                if (!fetcher.store(this.text, fetcher.prefetchRange, true) && this.text === "") {
                    fetchTimer.interval = 10 * 1000; // try again in 10 seconds
                    fetchTimer.restart();
                }
            }
        }

        stderr: StdioCollector {
            onStreamFinished: {
                if (this.text !== "") {
                    console.error(this.text.trim());
                }
            }
        }
    }

    // Single month fetches, for months outside the prefetch.
    Process {
        id: monthProcess

        // Fetch the month asked for meanwhile, if any. On exit rather than when
        // the output is in, as the process can't be restarted until it exits.
        onExited: {
            const waiting = fetcher.waitingMonth;
            fetcher.waitingMonth = null;
            if (waiting) {
                fetcher.requestMonth(waiting[0], waiting[1]);
            }
        }

        stdout: StdioCollector {
            onStreamFinished: {
                console.log("Calendar month fetched");
                fetcher.store(this.text, null, false);
            }
        }

        stderr: StdioCollector {
            onStreamFinished: {
                if (this.text !== "") {
                    console.error(this.text.trim());
                }
            }
        }
    }

    Timer {
        id: fetchTimer

        interval: 600 * 1000
        // Starts, and so first fires, once the client ID file is found.
        running: fetcher.available
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            for (const entry of fetcher.entries) {
                if (entry.isPrefetched && Date.now() / 1000 - entry.lastFetch < fetchTimer.interval / 1000) {
                    return;
                }
            }
            if (prefetchProcess.running) {
                return;
            }

            // Date rolls the out of range months into the neighbouring years.
            const now = new Date();
            const first = new Date(now.getFullYear(), now.getMonth() - 12, 1);
            const last = new Date(now.getFullYear(), now.getMonth() + 12, 1);
            fetcher.prefetchRange = {
                startMonthYear: [first.getMonth(), first.getFullYear()],
                endMonthYear: [last.getMonth(), last.getFullYear()],
            };
            prefetchProcess.command = fetcher.command(fetcher.prefetchRange);
            prefetchProcess.running = true;
        }
    }
}
