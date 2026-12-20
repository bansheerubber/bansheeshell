import Quickshell
import QtQuick
import ".."

// The date and time, as two separate pieces of text so each can be clicked on
// its own. They read as one line, "Saturday 19 Dec, 10:42 PM".
Row {
    // The date and time texts, for anchoring click areas to.
    readonly property alias dateItem: dateText
    readonly property alias timeItem: timeText

    // A space's width, so the two texts sit as if they were one.
    spacing: space.advanceWidth

    TextMetrics {
        id: space
        font: dateText.font
        text: " "
    }

    BarText {
        id: dateText
        text: `${Qt.formatDateTime(clock.date, "dddd d MMM")},`
    }

    BarText {
        id: timeText
        text: `${Qt.formatDateTime(clock.date, "hh:mm AP")}${Theme.clockSuffix}`
    }

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }
}
