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
    readonly property Region region: Region {
        item: Materials.barGlass && bb.active && bb.target && bb.target.visible ? bb.target : null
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
