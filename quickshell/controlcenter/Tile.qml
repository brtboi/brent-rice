import QtQuick
import "../components"
import "../services"

// Rounded control-center card. In the control center it's glass: the
// tiles' material (Settings > Glass; services/Materials.qml) gives its
// tint, outline and rim light, and niri's blur behind it (each tile
// registers with its control center window, which blurs just behind the
// tiles; the blur around them is a separate backdrop surface, the "cc"
// surface). The Settings app reuses these pages: there it's a plain card.
Rectangle {
    id: tile
    radius: 18
    readonly property bool glass: ccWin !== null
    readonly property var material: Materials.forSurface("tiles")
    color: glass ? Qt.alpha(Materials.tintColor(material), material.tintOpacity)
                 : Qt.alpha(Colors.surfaceText, 0.08)
    border.width: glass && material.outline > 0 ? 1 : 0
    border.color: Qt.alpha(Colors.outlineVariant, material.outline)

    RimLight { visible: tile.glass && tile.material.rimWidth > 0 && Materials.rimOn("tiles"); material: tile.material }

    property var ccWin: null
    Component.onCompleted: {
        let p = parent;
        while (p && p.ccWin === undefined) p = p.parent;
        if (p && p.ccWin) { ccWin = p.ccWin; ccWin.addTile(tile); }
    }
    Component.onDestruction: if (ccWin) ccWin.removeTile(tile)
}
