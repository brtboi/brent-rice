import QtQuick
import QtQuick.Effects

// Liquid-glass light for a rounded glass shape (fill its parent): a soft
// sheen across the top half, and a rim that catches light at the top edge
// and again, fainter, at the bottom. Its strength comes from a glass
// material (services/Materials.qml; Glass sets it), or these defaults.
Item {
    id: root
    property real radius: parent?.radius ?? 0
    property var material: null
    property real rimWidth: material?.rimWidth ?? 1.5
    property real rimTop: material?.rimTop ?? 0.55       // rim brightness at the top edge
    property real rimBottom: material?.rimBottom ?? 0.28 // ...and the bottom one
    property real sheen: material?.sheen ?? 0.10         // white wash at the top
    anchors.fill: parent

    Rectangle {
        anchors.fill: parent
        radius: root.radius
        gradient: Gradient {
            GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, root.sheen) }
            GradientStop { position: 0.5; color: Qt.rgba(1, 1, 1, root.sheen * 0.2) }
            GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0.0) }
        }
    }
    Rectangle {
        anchors.fill: parent
        visible: root.rimWidth > 0
        radius: root.radius
        gradient: Gradient {
            GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, root.rimTop) }
            GradientStop { position: 0.35; color: Qt.rgba(1, 1, 1, root.rimTop * 0.22) }
            GradientStop { position: 0.7; color: Qt.rgba(1, 1, 1, root.rimTop * 0.11) }
            GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, root.rimBottom) }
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
