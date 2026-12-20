import Quickshell
import QtQuick
import QtQuick.Layouts
import "widgets"

PanelWindow {
    id: bar

    surfaceFormat {
        opaque: false
    }

    anchors {
        top: true
        left: true
        right: true
    }

    implicitHeight: Theme.barHeight
    color: Theme.background

    // Left side
    RowLayout {
        anchors.left: parent.left
        anchors.leftMargin: Theme.padding
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.spacing

        Workspaces {
            screen: bar.screen
        }

        NiriMap {
            screenName: bar.screen.name
        }

        PolybarWatcher {
            file: "/home/me/Projects/bansheeshare2/upload-debris"
        }
    }

    Clock {
        id: clock
        anchors.centerIn: parent
    }

    Calendar {
        id: calendar
        anchor.window: bar
        // The whole bar, so the calendar hangs centred on the screen rather
        // than on the date.
        anchor.rect.x: 0
        anchor.rect.y: 0
        anchor.rect.width: bar.width
        anchor.rect.height: bar.height
    }

    WorldClock {
        id: worldClock
        anchor.window: bar
        // The whole bar, so the map hangs centred on the screen rather than
        // on the time.
        anchor.rect.x: 0
        anchor.rect.y: 0
        anchor.rect.width: bar.width
        anchor.rect.height: bar.height
    }

    ControlCenter {
        id: controlCenter
        anchor.window: bar
        anchor.item: rightSideClick
    }

    // Right side
    RowLayout {
        id: rightSide
        anchors.right: parent.right
        anchors.rightMargin: Theme.padding
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.spacing

        Volume {}

        PolybarWatcher {
            port: 15310
            command: "python /home/me/.local/scripts/audio.py get-sink-source"
        }

        Battery {
            hideTooltip: controlCenter.visible
        }

        BarText {
            text: "☰"
            rightPadding: 8
        }
    }

    MouseArea {
        anchors.fill: parent
        onClicked: {
            controlCenter.visible = false;
            calendar.visible = false;
            worldClock.visible = false;
        }
    }

    // The clock's date opens the calendar, and its time the world clock. Each
    // click area takes its half of the space between them. Placed by x and
    // width, as anchors can't reach inside the clock.
    MouseArea {
        id: clockClick
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        x: clock.x + clock.dateItem.x - 10
        width: clock.dateItem.width + 10 + clock.spacing / 2
        // The calendar needs Google Calendar set up.
        enabled: CalendarFetcher.available
        onClicked: {
            controlCenter.visible = false;
            worldClock.visible = false;
            calendar.toggle();
        }
        cursorShape: Qt.PointingHandCursor
    }

    MouseArea {
        id: rightSideClick
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: rightSide.left
        anchors.right: rightSide.right
        anchors.leftMargin: -10
        onClicked: {
            calendar.visible = false;
            worldClock.visible = false;
            controlCenter.toggle();
        }
        cursorShape: Qt.PointingHandCursor
    }

    MouseArea {
        id: worldClockClick
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        x: clock.x + clock.timeItem.x - clock.spacing / 2
        width: clock.timeItem.width + clock.spacing / 2 + 10
        onClicked: {
            calendar.visible = false;
            controlCenter.visible = false;
            worldClock.toggle();
        }
        cursorShape: Qt.PointingHandCursor
    }
}
