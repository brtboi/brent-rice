import Quickshell
import QtQuick
import "../services"

// Rounded control-center card.
//
// On the home page the tiles float on their own (no panel behind them):
// each is its own piece of glass, and ControlCenter asks niri to blur
// behind exactly the tiles (`blurRegion`; MainPage sets `floating`). In a
// submenu they sit on that menu's glass card instead.
Rectangle {
    id: tile
    property bool floating: false
    readonly property Region blurRegion: Region { item: tile; radius: tile.radius }

    radius: 18
    color: floating ? Qt.alpha(Colors.surfaceContainer, Theme.glassOpacity * 0.8)
                    : Qt.alpha(Colors.surfaceContainerHigh, Theme.glassTileOpacity)
    border.width: 1
    border.color: floating ? Qt.alpha(Colors.outlineVariant, Theme.glassOutline)
                           : Qt.alpha(Colors.outlineVariant, 0.4)
}
