import QtQuick
import QtQuick.Effects

// Liquid-glass light for a rounded glass shape (fill its parent): a soft
// sheen across the top half, and a rim that catches light at the top edge
// and again, fainter, at the bottom. Used by the launcher's search pill and
// the control center's tiles.
Item {
    id: root
    property real radius: parent?.radius ?? 0
    property real rimWidth: 1.5
    anchors.fill: parent

    Rectangle {
        anchors.fill: parent
        radius: root.radius
        gradient: Gradient {
            GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.10) }
            GradientStop { position: 0.5; color: Qt.rgba(1, 1, 1, 0.02) }
            GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0.0) }
        }
    }
    Rectangle {
        anchors.fill: parent
        radius: root.radius
        gradient: Gradient {
            GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.55) }
            GradientStop { position: 0.35; color: Qt.rgba(1, 1, 1, 0.12) }
            GradientStop { position: 0.7; color: Qt.rgba(1, 1, 1, 0.06) }
            GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0.28) }
        }
        layer.enabled: true
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: rimMask
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1.0
        }
    }
    Rectangle {
        id: rimMask
        anchors.fill: parent
        radius: root.radius
        color: "transparent"
        border.width: root.rimWidth
        border.color: "white"
        visible: false
        layer.enabled: true
    }
}
