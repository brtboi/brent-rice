import QtQuick
import "../components"
import "../services"

// Row in a control-center submenu: leading icon, title/subtitle, trailing icon.
Focusable {
    id: root

    property string icon
    // Faint full glyph drawn behind `icon`, e.g. "wifi" behind "wifi_1_bar":
    // partial-signal glyphs only draw the bottom of the fan, so on their own
    // they look low in the circle.
    property string iconBackdrop: ""
    property bool iconFilled: false
    property bool highlighted: false        // e.g. connected network / active device
    property string title
    property string subtitle: ""
    property string trailingIcon: ""
    property bool busy: false
    // Optional second action (e.g. "remove"): a small button in the trailing
    // slot, shown on hover/focus or while `actionArmed` (red: click again to
    // confirm). Delete on the keyboard triggers it too.
    property string actionIcon: ""
    property bool actionArmed: false
    // actionMouse counts too: hovering it takes the hover from the row's own
    // MouseArea (siblings), which would otherwise hide it again (flicker).
    readonly property bool showAction: actionIcon !== "" && !busy
        && (hovered || actionMouse.containsMouse || activeFocus || actionArmed)
    signal action()

    Keys.onDeletePressed: if (actionIcon !== "" && !busy) action()

    implicitHeight: subtitle ? 48 : 40
    radius: 12
    ringOutset: 0       // ScrollList clips, so the ring goes inside

    // Keep keyboard-focused rows scrolled into view.
    onActiveFocusChanged: if (activeFocus) ensureVisible()
    function ensureVisible() {
        let p = parent;
        while (p && !p.ensureItemVisible) p = p.parent;
        if (p) p.ensureItemVisible(root);
    }

    Rectangle {
        id: badge
        x: 6
        anchors.verticalCenter: parent.verticalCenter
        width: 30
        height: 30
        radius: 15
        color: root.highlighted ? Colors.primary : Colors.surfaceContainerHighest
        Behavior on color { ColorAnimation { duration: 180 } }

        MaterialIcon {
            anchors.centerIn: parent
            visible: root.iconBackdrop !== "" && root.iconBackdrop !== root.icon
            icon: root.iconBackdrop
            size: 17
            fill: 1
            color: root.highlighted ? Colors.primaryText : Colors.surfaceText
            opacity: 0.25
        }
        MaterialIcon {
            anchors.centerIn: parent
            icon: root.icon
            size: 17
            fill: root.iconFilled || root.highlighted ? 1 : 0
            color: root.highlighted ? Colors.primaryText : Colors.surfaceText
        }
    }

    Column {
        anchors.left: badge.right
        anchors.leftMargin: 10
        anchors.right: trailing.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        spacing: 1

        Label { width: parent.width; text: root.title }
        Label { width: parent.width; text: root.subtitle; secondary: true; visible: root.subtitle !== "" }
    }

    Item {
        id: trailing
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        width: 18
        height: 18

        MaterialIcon {
            anchors.centerIn: parent
            visible: !root.busy && !root.showAction
            icon: root.trailingIcon
            size: 18
            color: Colors.surfaceVariantText
        }
        MaterialIcon {
            anchors.centerIn: parent
            visible: root.busy
            icon: "progress_activity"
            size: 18
            color: Colors.primary
            RotationAnimation on rotation { running: root.busy; from: 0; to: 360; duration: 900; loops: Animation.Infinite }
        }
        Rectangle {
            anchors.centerIn: parent
            visible: root.showAction
            width: 28
            height: 28
            radius: 14
            color: root.actionArmed ? Colors.error : Colors.surfaceText
            opacity: root.actionArmed ? 1 : actionMouse.pressed ? 0.16 : actionMouse.containsMouse ? 0.1 : 0
        }
        MaterialIcon {
            anchors.centerIn: parent
            visible: root.showAction
            icon: root.actionIcon
            size: 18
            color: root.actionArmed ? "white" : actionMouse.containsMouse ? Colors.error : Colors.surfaceVariantText
        }
        MouseArea {
            id: actionMouse
            anchors.centerIn: parent
            width: 32
            height: 32
            // Always there while the row has an action (never toggled by
            // its own hover), so hover can't flicker.
            enabled: root.actionIcon !== "" && !root.busy
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.action()
        }
    }
}
