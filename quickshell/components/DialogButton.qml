import QtQuick
import "../services"

// A pill button for the confirmation dialogs (force quit, close workspace):
// a label, an optional key hint, and a real red `danger` variant.
Rectangle {
    id: btn
    property string text
    property string hint: ""
    property bool danger: false
    signal activated()
    width: content.implicitWidth + 32
    height: 40
    radius: 20
    readonly property color fg: danger ? "white" : Colors.surfaceText
    // A real red for the destructive button (the theme's error role is a pale pink).
    color: danger ? "#d32f2f" : Qt.alpha(Colors.surfaceText, 0.08)
    Rectangle {   // state layer
        anchors.fill: parent
        radius: parent.radius
        color: btn.fg
        opacity: ma.pressed ? 0.16 : ma.containsMouse ? 0.10 : 0
        Behavior on opacity { NumberAnimation { duration: 110 } }
    }
    Row {
        id: content
        anchors.centerIn: parent
        spacing: 8
        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: btn.text
            color: btn.fg
            font.pixelSize: 15
            font.weight: Font.DemiBold
        }
        Label {
            anchors.verticalCenter: parent.verticalCenter
            visible: btn.hint !== ""
            text: btn.hint
            color: Qt.alpha(btn.fg, 0.7)
            font.pixelSize: 13
        }
    }
    MouseArea {
        id: ma
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: btn.activated()
    }
}
