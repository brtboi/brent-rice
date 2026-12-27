import Quickshell
import Quickshell.Wayland
import QtQuick
import "../components"
import "../services"

// Settings > Glass's live preview: a light and a dark glass card side by
// side at the bottom of the screen Settings is on, over whatever is
// really there. Each card is its own surface (quickshell-preview-light /
// -dark), so niri gives it that material's blur; slider changes show up at
// once (the tint/rim here, the blur when niri reloads materials.kdl).
// Click-through; exists only while the Glass page is open (shell.qml).
Scope {
    id: root
    readonly property var targetScreen: {
        const out = Niri.workspaces.find(w => w.is_focused)?.output;
        return Quickshell.screens.find(s => s.name === out) ?? Quickshell.screens[0];
    }
    readonly property int cardWidth: 300
    readonly property int cardHeight: 156
    readonly property int gap: 24

    component Card: PanelWindow {
        id: card
        required property string material
        required property int index
        screen: root.targetScreen
        anchors { bottom: true; left: true }
        margins {
            bottom: 72
            left: Math.round(((screen?.width ?? 1280) - root.cardWidth * 2 - root.gap) / 2) + index * (root.cardWidth + root.gap)
        }
        implicitWidth: root.cardWidth
        implicitHeight: root.cardHeight
        mask: Region {}
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "quickshell-preview-" + material
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        // A plain rectangle: niri rounds it (region-corner-radius 22).
        BackgroundEffect.blurRegion: Region { item: glass }

        Glass {
            id: glass
            anchors.fill: parent
            radius: 22
            materialName: card.material
        }
        Column {
            x: 18; y: 16
            width: parent.width - 36
            spacing: 10
            Row {
                spacing: 10
                Rectangle {
                    width: 30; height: 30; radius: 15
                    color: Colors.primary
                    MaterialIcon { anchors.centerIn: parent; icon: card.material === "light" ? "light_mode" : "dark_mode"; size: 17; fill: 1; color: Colors.primaryText }
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    Label { text: card.material === "light" ? "Light glass" : "Dark glass"; font.weight: Font.DemiBold }
                    Label { text: "Used by " + Materials.surfaceNames.filter(n => Materials.surfaces[n[0]] === card.material).length + " surfaces"; secondary: true }
                }
            }
            // A sample list row: plain, and one highlighted like a selection.
            Repeater {
                model: [["apps", "Sample row", false], ["search", "Highlighted row", true]]
                Rectangle {
                    required property var modelData
                    width: parent.width; height: 36; radius: 12
                    color: modelData[2] ? Qt.alpha(Colors.surfaceContainerHighest, Theme.glassTileOpacity) : "transparent"
                    Row {
                        x: 10; anchors.verticalCenter: parent.verticalCenter
                        spacing: 10
                        MaterialIcon { icon: parent.parent.modelData[0]; size: 18; color: Colors.surfaceText }
                        Label { anchors.verticalCenter: parent.verticalCenter; text: parent.parent.modelData[1] }
                    }
                }
            }
        }
    }

    Card { material: "light"; index: 0 }
    Card { material: "dark"; index: 1 }
}
