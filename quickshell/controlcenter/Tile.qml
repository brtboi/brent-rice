import QtQuick
import "../components"
import "../services"

// Rounded control-center card: light frosted glass over the control
// center's blurred pane (never dark grey).
Rectangle {
    radius: 18
    color: Qt.alpha(Colors.surfaceText, 0.08)

    // The launcher search pill's liquid-glass light: sheen + rim.
    RimLight {}
}
