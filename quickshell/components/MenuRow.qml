import Quickshell.Widgets
import QtQuick
import "../services"

// A row in our glass menus (tray menus, the window pills' right-click menu):
// optional Material icon or app icon, label, optional trailing icon.
Item {
    id: mr
    property string label
    property string leading: ""        // Material icon (checkbox, radio, back)
    property string iconSource: ""     // app-provided icon
    property string trailing: ""
    property bool secondaryText: false
    signal activated()

    width: parent?.width ?? 0
    height: 32

    Rectangle {
        anchors.fill: parent
        anchors.leftMargin: 2
        anchors.rightMargin: 2
        radius: 10
        color: Colors.surfaceText
        opacity: !mr.enabled ? 0 : mrMouse.pressed ? 0.14 : mrMouse.containsMouse ? 0.08 : 0
        Behavior on opacity { NumberAnimation { duration: 110 } }
    }

    Row {
        anchors.left: parent.left
        anchors.leftMargin: 10
        anchors.right: trail.left
        anchors.rightMargin: 6
        anchors.verticalCenter: parent.verticalCenter
        spacing: 10

        Item {
            width: 18; height: 18
            anchors.verticalCenter: parent.verticalCenter
            visible: mr.leading !== "" || mr.iconSource !== ""
            MaterialIcon {
                anchors.centerIn: parent
                visible: mr.leading !== ""
                icon: mr.leading
                size: 18
                fill: mr.leading.includes("checked") || mr.leading === "check_box" ? 1 : 0
                color: mr.leading.includes("check") && !mr.leading.includes("blank") && !mr.leading.includes("unchecked")
                       ? Colors.primary : Colors.surfaceVariantText
            }
            IconImage {
                anchors.centerIn: parent
                visible: mr.leading === "" && mr.iconSource !== ""
                implicitSize: 16
                source: mr.iconSource
            }
        }
        Label {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - (parent.children[0].visible ? 28 : 0)
            text: mr.label
            secondary: mr.secondaryText
        }
    }

    MaterialIcon {
        id: trail
        anchors.right: parent.right
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        visible: mr.trailing !== ""
        width: visible ? implicitWidth : 0
        icon: mr.trailing
        size: 18
        color: Colors.surfaceVariantText
    }

    MouseArea {
        id: mrMouse
        anchors.fill: parent
        hoverEnabled: true
        enabled: mr.enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: mr.activated()
    }
}
