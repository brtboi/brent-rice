import QtQuick
import "../services"

// Rounded control-center card: light frosted glass over the control
// center's blurred pane (never dark grey).
Rectangle {
    radius: 18
    color: Qt.alpha(Colors.surfaceText, 0.08)
    border.width: 1
    border.color: Qt.alpha(Colors.surfaceText, 0.14)
}
