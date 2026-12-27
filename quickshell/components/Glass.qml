import QtQuick
import "../services"

// The visible part of a glass panel: its material's tint, outline and rim
// light, rounded. The blur itself is niri's: the panel's window asks niri
// to blur behind exactly this area with BackgroundEffect.blurRegion (see
// DESIGN.md), so it stays live and follows every animation; how strong and
// bright that blur is comes from the same material (materials.kdl).
//
// `surface` picks the material (services/Materials.qml: light or dark,
// per surface, set in Settings > Glass).
Rectangle {
    id: glass
    property string surface: "popouts"
    property string materialName: ""   // or a material by name ("light"/"dark")
    readonly property var material: materialName ? Materials.of(materialName) : Materials.forSurface(surface)
    property color tint: Materials.tintColor(material)
    property real tintOpacity: material.tintOpacity
    property bool rim: true            // false: draw the rim yourself (above a film, say)

    radius: 22
    color: Qt.alpha(tint, tintOpacity)
    border.width: material.outline > 0 ? 1 : 0
    border.color: Qt.alpha(Colors.outlineVariant, material.outline)

    RimLight {
        visible: glass.rim && glass.material.rimWidth > 0 && (glass.materialName !== "" || Materials.rimOn(glass.surface))
        material: glass.material
    }
}
