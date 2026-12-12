import QtQuick
import QtQuick.Layouts
import Quickshell
import ".."

// A month calendar that hangs centred below whichever bar item it is anchored
// to. It starts hidden; call `toggle()` to show it. It always opens on the
// current month, and the arrows either side of the title step a month at a time.
// Clicking a day swaps the month for a list of that day's events.
PopupWindow {
    id: root

    // The month on show, as a year and a 0-based month index.
    property int shownYear: clock.date.getFullYear()
    property int shownMonth: clock.date.getMonth()

    // The grid covers every week the shown month touches, so the month is
    // padded with the end of the previous month and the start of the next.
    readonly property var gridRange: CalendarFetcher.gridRange(shownYear, shownMonth)
    readonly property date gridStart: gridRange.start
    readonly property string gridStartKey: Qt.formatDate(gridStart, "yyyy-MM-dd")
    // Rounded, as a daylight saving change makes the range an hour off whole days.
    readonly property int gridDays: Math.round((gridRange.end - gridRange.start) / (24 * 60 * 60 * 1000))

    // The Google Calendar events on the days in the grid, as lists keyed by
    // "yyyy-MM-dd" day; days without events are missing. All fetching and
    // caching is CalendarFetcher's.
    readonly property var dayEvents: CalendarFetcher.eventsFor(shownMonth, shownYear)

    // The day whose events are on show instead of the month, as "yyyy-MM-dd",
    // or "" while the month is on show.
    property string selectedDay: ""

    readonly property real cellSize: 30 * Theme.controlPanelScale

    implicitWidth: content.implicitWidth + 16 * Theme.controlPanelScale
    implicitHeight: content.implicitHeight + 16 * Theme.controlPanelScale

    visible: false
    color: "transparent"

    grabFocus: true

    function toggle() {
        if (!visible) {
            showCurrentMonth();
            selectedDay = "";
        }
        visible = !visible;
    }

    // The local date of a "yyyy-MM-dd" day.
    function dayDate(key) {
        const parts = key.split("-");
        return new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]));
    }

    // When an event happens, as shown under its title in the day view. Times
    // on a day other than the selected one also show their date.
    function eventTime(event) {
        if (event.allDay) {
            return "All day";
        }
        const format = time => {
            const text = Qt.formatTime(time, "h:mm AP");
            return Qt.formatDate(time, "yyyy-MM-dd") === selectedDay
                ? text
                : `${Qt.formatDate(time, "MMM d")} ${text}`;
        };
        return `${format(new Date(event.start))} – ${format(new Date(event.end))}`;
    }

    function showCurrentMonth() {
        shownYear = clock.date.getFullYear();
        shownMonth = clock.date.getMonth();
    }

    // Moves the shown month by `delta` months, carrying into the year.
    function stepMonth(delta) {
        const total = shownYear * 12 + shownMonth + delta;
        shownYear = Math.floor(total / 12);
        shownMonth = total - shownYear * 12;
    }

    // Open below the anchored item, centred on it.
    anchor.edges: Edges.Bottom
    anchor.gravity: Edges.Bottom
    anchor.margins.bottom: -3

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    // Ask for the shown month's events when it changes or the calendar opens;
    // CalendarFetcher skips the fetch if it has them fresh or prefetched.
    // Called later, so stepping across a year (which changes the year and the
    // month separately) asks once, for the month it ends on.
    onGridStartKeyChanged: Qt.callLater(requestShownMonth)
    onVisibleChanged: if (visible) Qt.callLater(requestShownMonth)

    function requestShownMonth() {
        CalendarFetcher.requestMonth(shownMonth, shownYear);
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.background
        border.color: Theme.border
        border.width: 1.5

        ColumnLayout {
            id: content

            anchors.centerIn: parent
            spacing: 6 * Theme.controlPanelScale

            // Month and year, flanked by the arrows that browse them.
            RowLayout {
                visible: root.selectedDay === ""
                Layout.fillWidth: true

                CalendarArrow {
                    icon: "../icons/pan-start.svg"
                    onClicked: root.stepMonth(-1)
                }

                // The title stays centred; the spinner hangs off its right
                // side while events are loading.
                Item {
                    Layout.fillWidth: true
                    implicitHeight: title.implicitHeight

                    BarText {
                        id: title
                        anchors.centerIn: parent
                        text: Qt.formatDate(new Date(root.shownYear, root.shownMonth, 1), "MMMM yyyy")
                        color: Theme.foregroundBold
                        font.family: Theme.controlPanelFontFamily
                        font.pixelSize: Theme.controlPanelFontSize
                    }

                    CalendarSpinner {
                        anchors.left: title.right
                        anchors.leftMargin: 6 * Theme.controlPanelScale
                        anchors.verticalCenter: title.verticalCenter
                        visible: CalendarFetcher.fetching
                    }
                }

                CalendarArrow {
                    icon: "../icons/pan-end.svg"
                    onClicked: root.stepMonth(1)
                }
            }

            Grid {
                visible: root.selectedDay === ""
                columns: 7

                // Weekday initials, starting on Sunday.
                Repeater {
                    model: ["S", "M", "T", "W", "T", "F", "S"]

                    BarText {
                        required property string modelData
                        width: root.cellSize
                        height: root.cellSize
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: modelData
                        color: Theme.muted
                        font.family: Theme.controlPanelFontFamily
                        font.pixelSize: Theme.controlPanelFontSize * 0.75
                    }
                }

                // One cell per day in the grid's range.
                Repeater {
                    model: {
                        const cells = [];
                        for (let i = 0; i < root.gridDays; i++) {
                            // Days past the end of a month roll into the next.
                            const date = new Date(root.gridStart.getFullYear(), root.gridStart.getMonth(), root.gridStart.getDate() + i);
                            cells.push({
                                year: date.getFullYear(),
                                month: date.getMonth(),
                                day: date.getDate(),
                                key: Qt.formatDate(date, "yyyy-MM-dd"),
                            });
                        }
                        return cells;
                    }

                    Rectangle {
                        required property var modelData

                        // Capped at four, the most dots that fit.
                        readonly property int eventCount: Math.min((root.dayEvents[modelData.key] || []).length, 4)
                        readonly property bool inShownMonth: modelData.month === root.shownMonth
                        readonly property bool isToday: modelData.year === clock.date.getFullYear()
                            && modelData.month === clock.date.getMonth()
                            && modelData.day === clock.date.getDate()

                        width: root.cellSize
                        height: root.cellSize
                        color: isToday ? Theme.activeBackground
                             : dayMouse.containsMouse ? Theme.hoverBackground
                             : "transparent"

                        MouseArea {
                            id: dayMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: root.selectedDay = parent.modelData.key
                            cursorShape: Qt.PointingHandCursor
                        }

                        // One dot per event on the day, up to four, in a row.
                        Row {
                            id: eventDots

                            readonly property color dotColor: parent.inShownMonth || parent.isToday ? Theme.foreground : Theme.muted

                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.margins: 3 * Theme.controlPanelScale
                            spacing: 2 * Theme.controlPanelScale

                            Repeater {
                                model: eventDots.parent.eventCount

                                Rectangle {
                                    width: 4 * Theme.controlPanelScale
                                    height: width
                                    radius: width / 2
                                    color: eventDots.dotColor
                                }
                            }
                        }

                        BarText {
                            anchors.centerIn: parent
                            text: parent.modelData.day
                            color: parent.isToday ? Theme.foregroundBold
                                 : parent.inShownMonth ? Theme.foreground
                                 : Theme.muted
                            font.family: Theme.controlPanelFontFamily
                            font.pixelSize: Theme.controlPanelFontSize * 0.8
                        }
                    }
                }
            }

            // The selected day, with an arrow back to the month.
            RowLayout {
                visible: root.selectedDay !== ""
                // As wide as the month grid, so the popup keeps its width.
                Layout.preferredWidth: 7 * root.cellSize

                CalendarArrow {
                    icon: "../icons/pan-start.svg"
                    onClicked: root.selectedDay = ""
                }

                BarText {
                    id: dayTitle
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: root.selectedDay === "" ? "" : Qt.formatDate(root.dayDate(root.selectedDay), "ddd, MMMM d")
                    color: Theme.foregroundBold
                    font.family: Theme.controlPanelFontFamily
                    font.pixelSize: Theme.controlPanelFontSize
                }

                // Balances the arrow, so the title stays centred.
                Item {
                    implicitWidth: root.cellSize
                }
            }

            // The selected day's events, each with its time under its title.
            Column {
                visible: root.selectedDay !== ""
                Layout.preferredWidth: 7 * root.cellSize
                spacing: 8 * Theme.controlPanelScale
                // The title sits centred in the arrow's height, leaving space
                // above it; the same space below the last event balances it.
                bottomPadding: (root.cellSize - dayTitle.implicitHeight) / 2

                Repeater {
                    model: root.dayEvents[root.selectedDay] || []

                    Column {
                        required property var modelData

                        width: parent.width
                        leftPadding: 8 * Theme.controlPanelScale
                        rightPadding: 8 * Theme.controlPanelScale

                        BarText {
                            width: parent.width - parent.leftPadding - parent.rightPadding
                            text: parent.modelData.summary
                            wrapMode: Text.Wrap
                            font.family: Theme.controlPanelFontFamily
                            font.pixelSize: Theme.controlPanelFontSize * 0.8
                        }

                        BarText {
                            text: root.eventTime(parent.modelData)
                            color: Theme.muted
                            font.family: Theme.controlPanelFontFamily
                            font.pixelSize: Theme.controlPanelFontSize * 0.65
                        }
                    }
                }

                BarText {
                    visible: (root.dayEvents[root.selectedDay] || []).length === 0
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: "No events"
                    color: Theme.muted
                    font.family: Theme.controlPanelFontFamily
                    font.pixelSize: Theme.controlPanelFontSize * 0.8
                }
            }
        }
    }

    // A three-quarter ring that spins while it is visible.
    component CalendarSpinner: Canvas {
        id: spinner

        width: 10 * Theme.controlPanelScale
        height: width

        onPaint: {
            const context = getContext("2d");
            const lineWidth = 1.5 * Theme.controlPanelScale;
            context.reset();
            context.strokeStyle = Theme.muted;
            context.lineWidth = lineWidth;
            context.lineCap = "round";
            context.beginPath();
            context.arc(width / 2, height / 2, (width - lineWidth) / 2, 0, 1.5 * Math.PI);
            context.stroke();
        }

        RotationAnimator on rotation {
            running: spinner.visible
            from: 0
            to: 360
            duration: 800
            loops: Animation.Infinite
        }
    }

    component CalendarArrow: Rectangle {
        id: arrow

        // An Adwaita chevron, recoloured to the theme's foreground.
        property url icon
        signal clicked()

        implicitWidth: root.cellSize
        implicitHeight: root.cellSize
        color: mouse.containsMouse ? Theme.hoverBackground : "transparent"

        Image {
            anchors.centerIn: parent
            source: arrow.icon
            sourceSize: Qt.size(16 * Theme.controlPanelScale, 16 * Theme.controlPanelScale)
        }

        MouseArea {
            id: mouse
            anchors.fill: parent
            hoverEnabled: true
            onClicked: arrow.clicked()
            cursorShape: Qt.PointingHandCursor
        }
    }
}
