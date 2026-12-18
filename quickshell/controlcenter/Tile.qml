import QtQuick
import "../services"

// Rounded control-center card.
//
// On the home page the tiles float (MainPage sets `floating`): no panel
// tint behind them, just niri's blur of the whole control-center area, so
// they're light glass of their own. In a submenu they sit on that menu's
// glass card instead.
Rectangle {
    property bool floating: false

    radius: 18
    // Floating: a light frosted tint over the blur, not dark grey.
    color: floating ? Qt.alpha(Colors.surfaceText, 0.08)
                    : Qt.alpha(Colors.surfaceContainerHigh, Theme.glassTileOpacity)
    border.width: 1
    border.color: floating ? Qt.alpha(Colors.surfaceText, 0.14)
                           : Qt.alpha(Colors.outlineVariant, 0.4)
}
