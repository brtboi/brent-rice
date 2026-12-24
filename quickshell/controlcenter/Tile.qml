import QtQuick
import "../components"
import "../services"

// Rounded control-center card: light frosted glass over the control
// center's blurred pane (never dark grey).
//
// Each tile registers with its control center window, whose blur behind
// the tiles (and only the tiles) is toned down by niri so text stays
// readable over bright backgrounds (layer-rule quickshell-cc); the blur
// between and around the tiles is a separate backdrop surface, untouched.
Rectangle {
    id: tile
    radius: 18
    color: Qt.alpha(Colors.surfaceText, 0.08)

    // The launcher search pill's liquid-glass light: sheen + rim. Only in
    // the control center; the Settings app reuses these pages as plain cards.
    RimLight { visible: tile.ccWin !== null }

    property var ccWin: null
    Component.onCompleted: {
        let p = parent;
        while (p && p.ccWin === undefined) p = p.parent;
        if (p && p.ccWin) { ccWin = p.ccWin; ccWin.addTile(tile); }
    }
    Component.onDestruction: if (ccWin) ccWin.removeTile(tile)
}
