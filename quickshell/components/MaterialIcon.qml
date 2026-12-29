import QtQuick
import QtQuick.Window
import "../services"

// A Material Symbols Rounded glyph, addressed by ligature name ("wifi",
// "settings", ...). The item is exactly `size` × `size`, the glyph's own
// design box, so `anchors.centerIn` centers the icon itself.
//
// Why the offset: the font's line box is 1.2 em tall (ascent 1.1 em,
// descent 0.1 em) while every icon is drawn in the 1 em square just above
// the baseline, so the glyph sits 0.1 em below the top of a plain Text.
// We place it there exactly and render with Qt's own rasterizer, because
// native hinting snaps the glyph to the pixel grid and nudges it off center
// at fractional scales.
Item {
    id: root

    property string icon: ""
    property real size: 16
    property real fill: 0          // 0 = outlined, 1 = filled
    property int weight: 400
    property bool animateFill: true  // false: fill snaps (half-filled frames look broken)
    property bool animateColor: true
    property color color: Colors.surfaceText

    implicitWidth: size
    implicitHeight: size
    // anchors.centerIn rounds to a whole logical pixel by default: a 19 px
    // icon in a 34 px circle would sit half a pixel up-left (almost a whole
    // device pixel at 1.75x). Centered means centered.
    anchors.alignWhenCentered: false

    // Filled icons (the system renderer) land on whole device pixels, outlined
    // ones (Qt's) exactly where they are: at a fractional spot, filling an
    // icon in (selected, open) would nudge it sideways. So both get put on
    // the pixel grid: `snap` is the nudge that lands the glyph on a whole
    // device pixel, worked out when the icon's place or fill changes.
    readonly property real baseX: (width - size) / 2
    readonly property real baseY: (height - size) / 2 - size * 0.1
    property point snap: Qt.point(0, 0)
    function resnap() {
        const dpr = Screen.devicePixelRatio || 1;
        const p = mapToItem(null, baseX, baseY);
        snap = Qt.point(Math.round(p.x * dpr) / dpr - p.x, Math.round(p.y * dpr) / dpr - p.y);
    }
    Component.onCompleted: Qt.callLater(resnap)
    onFillChanged: resnap()
    onXChanged: Qt.callLater(resnap)
    onYChanged: Qt.callLater(resnap)
    onWidthChanged: Qt.callLater(resnap)
    onHeightChanged: Qt.callLater(resnap)
    onVisibleChanged: if (visible) Qt.callLater(resnap)

    Text {
        x: root.baseX + root.snap.x
        y: root.baseY + root.snap.y
        width: root.size
        height: root.size * 1.2
        text: root.icon
        color: root.color
        font.family: "Material Symbols Rounded"
        font.pixelSize: root.size
        font.variableAxes: ({ "FILL": root.fill, "wght": root.weight, "opsz": 20, "GRAD": 0 })
        font.hintingPreference: Font.PreferNoHinting
        // Filled glyphs are built from overlapping shapes, which Qt's own
        // rasterizer draws with gaps (even-odd fill); FreeType fills them
        // whole, so filled icons go through it.
        renderType: root.fill > 0 ? Text.NativeRendering : Text.QtRendering
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignTop
    }

    Behavior on fill { enabled: root.animateFill; NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
    Behavior on color { enabled: root.animateColor; ColorAnimation { duration: 200 } }
}
