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
        anchor.item: clockClick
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
        }
    }

    MouseArea {
        id: clockClick
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: clock.left
        anchors.right: clock.right
        anchors.leftMargin: -10
        anchors.rightMargin: -10
        // The calendar needs Google Calendar set up.
        enabled: CalendarFetcher.available
        onClicked: {
            controlCenter.visible = false;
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
            controlCenter.toggle();
        }
        cursorShape: Qt.PointingHandCursor
    }
}
