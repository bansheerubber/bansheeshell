import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import ".."

// A world map of time zones that hangs centred below whichever bar item it is
// anchored to, showing the time in the zone under the mouse. Clicking a zone
// pins it, so it stays on show whatever the mouse is over, until it is clicked
// again or another zone is clicked. It starts on the local zone. It starts
// hidden; call `toggle()` to show it.
//
// The map is an SVG of one <path> per zone, with the zone's IANA name in
// `data-tzid` and its outline in `d` as absolute M, L and Z commands. See
// scripts/generate-timezone-map.py, which makes maps/timezones.svg.
//
// The map is drawn as an image of the SVG, recoloured to the theme, with
// Shapes only for the highlighted zones. The popup gets a new surface and
// scene graph each time it opens, and each Shape works out its geometry again
// for it: a Shape for every zone held the popup up for about 300ms each time.
PopupWindow {
    id: root

    property url mapSource: Qt.resolvedUrl("../maps/timezones.svg")

    // The map's zones, read from the SVG, as a list of:
    //   tzid: the zone's IANA name
    //   path: its outline, as the SVG's `d`
    //   rings: its outline as lists of x, y pairs flattened into one list
    //   bounds: the box around it, as { left, top, right, bottom }
    // All in the SVG's units.
    property var zones: []
    // The SVG's viewBox size, which the paths are drawn in.
    property size mapSize: Qt.size(1, 1)
    // The SVG's text.
    property string mapText: ""

    // The SVG with every zone coloured as it is when nothing highlights it,
    // as a data URL, for the map's image.
    readonly property string baseMapSource: {
        if (mapText === "") {
            return "";
        }
        // One pixel, whatever the map's scale.
        const coloured = mapText
            .replace(/<svg\b/, `<svg stroke-width="${1 / mapScale}" stroke-linejoin="round"`)
            .replace(/<path data-tzid="([^"]+)"/g, (match, tzid) => tzid.startsWith("Etc/")
                ? `<path fill="${Theme.background}" stroke="${Theme.border}" data-tzid="${tzid}"`
                : `<path fill="${Theme.activeBackground}" stroke="${Theme.background}" data-tzid="${tzid}"`);
        return `data:image/svg+xml;utf8,${encodeURIComponent(coloured)}`;
    }

    // Each zone's current UTC offset, as { offset (minutes), abbreviation }
    // keyed by IANA name, from scripts/timezone-offsets.py.
    property var offsets: ({})
    // The local zone's IANA name, or "" if it isn't known.
    property string localZone: ""

    // The zone under the mouse, and the pinned one; "" for none.
    property string hoveredZone: ""
    property string selectedZone: ""
    // The zone whose time is on show. A pinned zone outranks the hovered one.
    readonly property string shownZone: selectedZone || hoveredZone || localZone
    readonly property var shownOffset: offsets[shownZone] || null

    readonly property real popupWidth: 900 * Theme.controlPanelScale
    // Space either side of the map, inside its frame.
    readonly property real sidePadding: 30
    readonly property real mapWidth: popupWidth - 2 * sidePadding
    readonly property real mapScale: mapWidth / mapSize.width

    // The map's frame runs to the popup's sides and bottom.
    implicitWidth: root.popupWidth
    implicitHeight: content.implicitHeight

    visible: false
    color: "transparent"

    grabFocus: true

    function toggle() {
        if (!visible) {
            hoveredZone = "";
            selectedZone = "";
        }
        visible = !visible;
    }

    // "Pacific/Auckland" as "Auckland", "America/Argentina/Buenos_Aires" as
    // "Buenos Aires", and the ocean zones ("Etc/GMT+5") as "Open ocean".
    function placeName(tzid) {
        if (tzid.startsWith("Etc/")) {
            return "Open ocean";
        }
        const parts = tzid.split("/");
        return parts[parts.length - 1].replace(/_/g, " ");
    }

    // The region a zone is in, such as "Pacific" or "America / Argentina".
    // Ocean zones have none.
    function regionName(tzid) {
        if (tzid.startsWith("Etc/")) {
            return "";
        }
        return tzid.split("/").slice(0, -1).join(" / ").replace(/_/g, " ");
    }

    function pad(number) {
        return number < 10 ? `0${number}` : `${number}`;
    }

    // An offset in minutes as "UTC+05:30".
    function offsetText(minutes) {
        const sign = minutes < 0 ? "−" : "+";
        const absolute = Math.abs(minutes);
        return `UTC${sign}${pad(Math.floor(absolute / 60))}:${pad(absolute % 60)}`;
    }

    // How far a zone's clock is from the local one, as "3h 30m ahead" or "0h 30m behind".
    function differenceText(minutes) {
        const local = -clock.date.getTimezoneOffset();
        const difference = minutes - local;
        const absolute = Math.abs(difference);
        const hours = Math.floor(absolute / 60);
        const rest = absolute % 60;
        // Hours are always given, so no difference reads "0h ahead".
        const amount = rest ? `${hours}h ${rest}m` : `${hours}h`;
        return `${amount} ${difference >= 0 ? "ahead" : "behind"}`;
    }

    // The wall clock time in a zone, as a Date whose UTC fields read as that
    // zone's local time.
    function zoneTime(minutes) {
        return new Date(clock.date.getTime() + minutes * 60 * 1000);
    }

    function timeText(minutes) {
        const time = zoneTime(minutes);
        const hours = time.getUTCHours();
        return `${pad(hours % 12 || 12)}:${pad(time.getUTCMinutes())} ${hours < 12 ? "AM" : "PM"}`;
    }

    function dateText(minutes) {
        const time = zoneTime(minutes);
        const days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
        const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
        return `${days[time.getUTCDay()]} ${time.getUTCDate()} ${months[time.getUTCMonth()]}`;
    }

    // Reads the zones out of the SVG's text.
    function parseMap(text) {
        const viewBox = /viewBox="\s*[-\d.]+[\s,]+[-\d.]+[\s,]+([\d.]+)[\s,]+([\d.]+)\s*"/.exec(text);
        if (viewBox) {
            mapSize = Qt.size(Number(viewBox[1]), Number(viewBox[2]));
        }

        const found = [];
        const pathPattern = /<path\b[^>]*>/g;
        let match;
        while ((match = pathPattern.exec(text)) !== null) {
            const tzid = /\bdata-tzid="([^"]+)"/.exec(match[0]);
            const path = /\bd="([^"]+)"/.exec(match[0]);
            if (tzid && path) {
                found.push(Object.assign({ tzid: tzid[1], path: path[1] }, parsePath(path[1])));
            }
        }
        zones = found;
        mapText = text;
        requestOffsets();
    }

    // A path's rings and the box around them, from its `d`, which is only
    // absolute M, L and Z commands.
    function parsePath(d) {
        const rings = [];
        const bounds = { left: Infinity, top: Infinity, right: -Infinity, bottom: -Infinity };
        for (const part of d.split("M")) {
            const numbers = part.replace(/[LZ]/g, " ").trim().split(/[\s,]+/).filter(n => n !== "").map(Number);
            if (numbers.length < 6) {
                continue;
            }
            for (let i = 0; i < numbers.length; i += 2) {
                bounds.left = Math.min(bounds.left, numbers[i]);
                bounds.right = Math.max(bounds.right, numbers[i]);
                bounds.top = Math.min(bounds.top, numbers[i + 1]);
                bounds.bottom = Math.max(bounds.bottom, numbers[i + 1]);
            }
            rings.push(numbers);
        }
        return { rings: rings, bounds: bounds };
    }

    // Whether a point in the SVG's units is inside a zone, going by the even-odd
    // rule like the drawing, so holes in the zone don't count.
    function zoneContains(zone, x, y) {
        const bounds = zone.bounds;
        if (x < bounds.left || x > bounds.right || y < bounds.top || y > bounds.bottom) {
            return false;
        }
        let inside = false;
        for (const ring of zone.rings) {
            for (let i = 0, j = ring.length - 2; i < ring.length; j = i, i += 2) {
                const xi = ring[i], yi = ring[i + 1];
                const xj = ring[j], yj = ring[j + 1];
                if ((yi > y) !== (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) {
                    inside = !inside;
                }
            }
        }
        return inside;
    }

    function requestOffsets() {
        if (zones.length === 0 || offsetProcess.running) {
            return;
        }
        offsetProcess.command = [
            Qt.resolvedUrl("../scripts/timezone-offsets.py").toString().replace(/^file:\/\//, ""),
        ].concat(zones.map(zone => zone.tzid));
        offsetProcess.running = true;
    }

    // The zone at a point on the map, in the map item's pixels, or "". Where
    // zones overlap, the one drawn last, on top, wins, as small islands are
    // drawn over the ocean around them.
    function zoneAt(x, y) {
        const svgX = x / mapScale;
        const svgY = y / mapScale;
        for (let i = zones.length - 1; i >= 0; i--) {
            if (zoneContains(zones[i], svgX, svgY)) {
                return zones[i].tzid;
            }
        }
        return "";
    }

    // Open below the anchored item, centred on it.
    anchor.edges: Edges.Bottom
    anchor.gravity: Edges.Bottom
    anchor.margins.bottom: -3

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    FileView {
        path: root.mapSource
        onLoaded: root.parseMap(text())
        onLoadFailed: error => console.error("Failed to load time zone map", root.mapSource, error)
    }

    // Offsets change with daylight saving, so they're fetched whenever the map
    // opens, and every 10 minutes while it's open.
    onVisibleChanged: if (visible) requestOffsets()

    Timer {
        interval: 600 * 1000
        running: root.visible
        repeat: true
        onTriggered: root.requestOffsets()
    }

    Process {
        id: offsetProcess

        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const result = JSON.parse(this.text);
                    root.offsets = result.zones;
                    root.localZone = result.local || "";
                } catch (error) {
                    console.error("Failed to get time zone offsets", this.text);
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

    Rectangle {
        anchors.fill: parent
        color: Theme.background
        border.color: Theme.border
        border.width: 1.5

        ColumnLayout {
            id: content

            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 10 * Theme.controlPanelScale

            // The shown zone's name and time, with its date and offset below.
            GridLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 16 * Theme.controlPanelScale
                Layout.rightMargin: 16 * Theme.controlPanelScale
                // The same as the space between the text and the map below it.
                Layout.topMargin: 10 * Theme.controlPanelScale
                columns: 2
                rowSpacing: 0

                BarText {
                    Layout.fillWidth: true
                    text: root.shownZone === "" ? "Loading…" : root.placeName(root.shownZone)
                    color: Theme.foreground
                    elide: Text.ElideRight
                    font.family: Theme.controlPanelFontFamily
                    font.pixelSize: Theme.controlPanelFontSize
                }

                BarText {
                    Layout.alignment: Qt.AlignRight
                    text: root.shownOffset ? root.timeText(root.shownOffset.offset) : ""
                    color: Theme.foreground
                    font.family: Theme.controlPanelFontFamily
                    font.pixelSize: Theme.controlPanelFontSize
                }

                BarText {
                    Layout.fillWidth: true
                    text: {
                        if (!root.shownOffset) {
                            return root.regionName(root.shownZone);
                        }
                        return [
                            root.regionName(root.shownZone),
                            root.offsetText(root.shownOffset.offset),
                            root.shownOffset.abbreviation,
                        ].filter(part => part).join(" - ");
                    }
                    color: Theme.foreground
                    elide: Text.ElideRight
                    font.family: Theme.controlPanelFontFamily
                    font.pixelSize: Theme.controlPanelFontSize * 0.65
                }

                BarText {
                    Layout.alignment: Qt.AlignRight
                    text: root.shownOffset
                        ? `${root.dateText(root.shownOffset.offset)} - ${root.differenceText(root.shownOffset.offset)}`
                        : ""
                    color: Theme.foreground
                    font.family: Theme.controlPanelFontFamily
                    font.pixelSize: Theme.controlPanelFontSize * 0.65
                }
            }

            // The map. Zones whose clocks read the same as the shown zone's
            // are tinted, and the shown zone is highlighted.
            Item {
                id: map

                implicitWidth: root.popupWidth
                implicitHeight: root.mapSize.height * root.mapScale
                clip: true

                // The map itself, inset from the frame's sides.
                Item {
                    x: root.sidePadding
                    width: root.mapWidth
                    height: parent.height

                    // Every zone, unhighlighted. Each new window changes the
                    // device pixel ratio, which redraws the SVG off the GUI thread
                    // (about 250ms); the last drawing stays on show meanwhile.
                    Image {
                        anchors.fill: parent
                        source: root.baseMapSource
                        sourceSize: Qt.size(root.mapWidth, root.mapSize.height * root.mapScale)
                        asynchronous: true
                        retainWhileLoading: true
                        smooth: true
                    }

                    Item {
                        width: root.mapSize.width
                        height: root.mapSize.height
                        transform: Scale {
                            xScale: root.mapScale
                            yScale: root.mapScale
                        }

                        // A Shape over each highlighted zone. The rest have none,
                        // and the Shapes work out their geometry off the GUI thread.
                        Repeater {
                            model: root.zones

                            Loader {
                                id: zoneLoader

                                required property var modelData

                                readonly property bool isOcean: modelData.tzid.startsWith("Etc/")
                                readonly property bool isShown: modelData.tzid === root.shownZone
                                // Under the mouse while another zone is pinned.
                                readonly property bool isHovered: !isShown && modelData.tzid === root.hoveredZone
                                readonly property bool sharesTime: !isShown
                                    && root.shownOffset !== null
                                    && (root.offsets[modelData.tzid] || {}).offset === root.shownOffset.offset

                                active: isShown || isHovered || sharesTime
                                // Drawn over the other zones, so its whole outline shows.
                                z: isShown ? 2 : isHovered ? 1 : 0

                                sourceComponent: Shape {
                                    asynchronous: true
                                    preferredRendererType: Shape.CurveRenderer

                                    ShapePath {
                                        fillRule: ShapePath.OddEvenFill
                                        fillColor: zoneLoader.isShown ? "#8A6597"
                                                 : zoneLoader.isHovered ? "#6B4D78"
                                                 : zoneLoader.sharesTime ? "#583C63"
                                                 : zoneLoader.isOcean ? Theme.background
                                                 : Theme.activeBackground
                                        strokeColor: zoneLoader.isShown ? Theme.foreground
                                                   : zoneLoader.isHovered ? Theme.muted
                                                   : zoneLoader.isOcean ? Theme.border
                                                   : Theme.background
                                        // One pixel, whatever the map's scale.
                                        strokeWidth: 1 / root.mapScale
                                        joinStyle: ShapePath.RoundJoin

                                        PathSvg {
                                            path: zoneLoader.modelData.path
                                        }
                                    }
                                }
                            }
                        }
                    }

                    MouseArea {
                        id: mapMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        onPositionChanged: mouse => root.hoveredZone = root.zoneAt(mouse.x, mouse.y)
                        onExited: root.hoveredZone = ""
                        // Pins the clicked zone, or unpins it if it was pinned.
                        onClicked: mouse => {
                            const zone = root.zoneAt(mouse.x, mouse.y);
                            root.selectedZone = zone === root.selectedZone ? "" : zone;
                        }
                        cursorShape: Qt.PointingHandCursor
                    }
                }

                // A frame over the map's edges.
                Rectangle {
                    anchors.fill: parent
                    color: "transparent"
                    border.color: Theme.border
                    border.width: 1
                }
            }
        }
    }
}
