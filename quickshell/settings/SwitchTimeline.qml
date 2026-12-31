import QtQuick
import "../components"
import "../services"
import "SwitchCurves.js" as Curves

// Settings > Animations: when each workspace moves, as two bars on a
// 0..1 timeline (the switch's duration). Drag a bar's ends to change when
// it starts and stops, or its middle to slide it; the line inside is its
// easing curve. Drag on the ruler to scrub the preview.
Item {
    id: root

    property var anim: ({})
    property real progress: 0
    property string selected: "outgoing"
    signal trackEdited(string track, real start, real end)
    signal scrubbed(real p)
    signal picked(string track)

    readonly property int labelW: 92
    readonly property int rowH: 40
    readonly property real span: width - labelW - 8
    function xOf(t) { return labelW + t * span; }
    function tOf(x) { return Math.max(0, Math.min(1, (x - labelW) / span)); }
    function snap(t) { return Math.round(t * 40) / 40; }      // 2.5 % steps

    implicitHeight: 22 + 2 * (rowH + 6) + 4

    // Ruler (0 % … 100 %, in ms), drag to scrub.
    Item {
        id: ruler
        x: root.labelW; width: root.span; height: 20
        Repeater {
            model: 5
            Item {
                required property int index
                x: index / 4 * ruler.width
                Rectangle { width: 1; height: 6; y: 14; color: Qt.alpha(Colors.fixed.surfaceText, 0.3) }
                Label {
                    y: 0
                    x: index === 0 ? 0 : index === 4 ? -width : -width / 2
                    text: Math.round(index / 4 * (root.anim["duration-ms"] ?? 350)) + " ms"
                    secondary: true
                    font.pixelSize: 10
                }
            }
        }
        MouseArea {
            anchors.fill: parent
            anchors.bottomMargin: -(root.height - 20)        // the rows too, outside the bars
            z: -1
            cursorShape: Qt.SizeHorCursor
            onPressed: m => root.scrubbed(m.x / ruler.width)
            onPositionChanged: m => { if (pressed) root.scrubbed(Math.max(0, Math.min(1, m.x / ruler.width))); }
        }
    }

    Repeater {
        model: [["outgoing", "Leaving", Colors.primary], ["incoming", "Arriving", Colors.tertiary]]
        Item {
            id: row
            required property var modelData
            required property int index
            readonly property string track: modelData[0]
            readonly property var t: root.anim[track] ?? {}
            readonly property real s: t.start ?? 0
            readonly property real e: t.end ?? 1
            readonly property bool sel: root.selected === track
            y: 22 + index * (root.rowH + 6)
            width: root.width
            height: root.rowH

            Rectangle {
                x: root.labelW; width: root.span; height: parent.height
                radius: 10
                color: Qt.alpha(Colors.fixed.surfaceText, 0.04)
            }
            Label {
                width: root.labelW - 10
                anchors.verticalCenter: parent.verticalCenter
                text: row.modelData[1]
                font.pixelSize: 13
                font.weight: row.sel ? Font.DemiBold : Font.Normal
                color: row.sel ? row.modelData[2] : Colors.fixed.surfaceText
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.picked(row.track) }
            }

            Rectangle {
                id: bar
                x: root.xOf(row.s)
                width: Math.max(4, root.xOf(row.e) - root.xOf(row.s))
                y: 3; height: parent.height - 6
                radius: 9
                color: Qt.alpha(row.modelData[2], row.sel ? 0.28 : 0.16)
                border.width: row.sel ? 1.5 : 1
                border.color: Qt.alpha(row.modelData[2], row.sel ? 0.9 : 0.5)

                // The easing curve, left to right.
                Canvas {
                    id: cv
                    anchors.fill: parent
                    anchors.margins: 6
                    property string curveName: row.t.curve ?? "ease-out-cubic"
                    onCurveNameChanged: requestPaint()
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()
                    onPaint: {
                        const g = getContext("2d");
                        g.reset();
                        g.strokeStyle = row.modelData[2];
                        g.lineWidth = 1.6;
                        g.beginPath();
                        for (let i = 0; i <= 40; i++) {
                            const x = i / 40;
                            const y = Curves.curve(curveName, x);
                            const px = x * width, py = height - y * height;
                            if (i === 0) g.moveTo(px, py); else g.lineTo(px, py);
                        }
                        g.stroke();
                    }
                }

                // Middle: slide the whole bar.
                MouseArea {
                    anchors.fill: parent
                    anchors.leftMargin: 10; anchors.rightMargin: 10
                    cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                    property real grabT: 0
                    property real s0: 0
                    property real e0: 0
                    onPressed: m => { root.picked(row.track); grabT = root.tOf(mapToItem(root, m.x, 0).x); s0 = row.s; e0 = row.e; }
                    onPositionChanged: m => {
                        if (!pressed) return;
                        let d = root.snap(root.tOf(mapToItem(root, m.x, 0).x) - grabT);
                        d = Math.max(-s0, Math.min(1 - e0, d));
                        root.trackEdited(row.track, s0 + d, e0 + d);
                    }
                }
                // Ends: start and stop.
                Repeater {
                    model: 2
                    MouseArea {
                        required property int index
                        x: index === 0 ? -6 : bar.width - 10
                        width: 16; height: bar.height
                        cursorShape: Qt.SizeHorCursor
                        Rectangle { anchors.centerIn: parent; width: 4; height: parent.height * 0.5; radius: 2; color: row.modelData[2]; opacity: row.sel ? 1 : 0.6 }
                        onPressed: root.picked(row.track)
                        onPositionChanged: m => {
                            if (!pressed) return;
                            const t = root.snap(root.tOf(mapToItem(root, m.x, 0).x));
                            if (index === 0) root.trackEdited(row.track, Math.min(t, row.e), row.e);
                            else root.trackEdited(row.track, row.s, Math.max(t, row.s));
                        }
                    }
                }
            }
        }
    }

    // Playhead.
    Rectangle {
        x: root.xOf(root.progress) - 1
        y: 16
        width: 2
        height: root.height - 16
        radius: 1
        color: Colors.fixed.surfaceText
        opacity: 0.8
    }
}
