import Quickshell
import QtQuick
import "../services"

// Asks niri to blur behind a bar pill (Settings > Glass > Bar). Put one
// inside the pill: it adds a region for `target` (its parent by default)
// to the bar window's pillRegions, which Bar.qml hands to niri as the
// bar's blur region. niri rounds each piece to the pill's shape
// (region-corner-radius in config.kdl), so the gaps between pills stay
// clear. `active` false (a pill that's faded out) drops it.
Item {
    id: bb

    property Item target: parent
    property bool active: true

    visible: false
    readonly property var barWindow: bb.QsWindow.window
    // Where the pill really is on the bar, worked out here rather than with
    // Region's `item` (that follows the pill's own size, not its row
    // reflowing around it or sliding by a transform). Re-measured on the bar
    // window's blurTick, which runs every frame for a moment after any
    // window/workspace change (Bar.qml), and whenever the pill or anything
    // around it moves.
    readonly property bool on: Materials.barGlass && bb.active && bb.target !== null && bb.target.visible
    readonly property rect geo: {
        const t = bb.target;
        void (barWindow?.blurTick ?? 0);
        if (!t || !bb.on) return Qt.rect(0, 0, 0, 0);
        // Depend on the position of the pill and everything it sits in, so
        // any reflow (a Row placing its cells late, a strip sliding) moves
        // the blur too. Transforms (Translate) don't notify: blurTick covers them.
        void (t.width + t.height);
        for (let p = t; p; p = p.parent) void (p.x + p.y);
        return t.mapToItem(null, 0, 0, t.width, t.height);
    }
    readonly property Region region: Region {
        x: Math.round(bb.geo.x)
        y: Math.round(bb.geo.y)
        width: Math.round(bb.geo.width)
        height: Math.round(bb.geo.height)
    }

    Component.onCompleted: {
        if (barWindow && barWindow.pillRegions !== undefined)
            barWindow.pillRegions = barWindow.pillRegions.concat([region]);
    }
    Component.onDestruction: {
        if (barWindow && barWindow.pillRegions !== undefined)
            barWindow.pillRegions = barWindow.pillRegions.filter(r => r !== region);
    }
}
