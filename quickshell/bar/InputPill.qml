import Quickshell
import QtQuick
import QtQuick.Layouts
import "../components"
import "../controlcenter"
import "../services"

// Input method (typing language): EN / 拼 ... Click opens the list of input
// methods (pick one; more can be added in fcitx5's settings); right click
// switches to the next one. Super+` does the same inside a text field.
// Hidden when fcitx5 isn't running.
Pill {
    id: root

    property string screenName
    readonly property bool open: Ui.popout === "inputmethod" && Ui.popoutOutput === screenName

    visible: Fcitx.available && Fcitx.shortLabel !== ""
    padding: 0
    // Fixed width (fits "EN" with room), so switching to 拼 never shifts
    // the rest of the bar; the label is centered in it.
    implicitWidth: Theme.pillHeight + 18
    animateWidth: false
    color: open ? Qt.alpha(Colors.primary, 0.22) : Qt.alpha(Colors.surfaceContainer, Theme.pillOpacity)
    Behavior on color { ColorAnimation { duration: 150 } }

    Item {
        Layout.preferredWidth: root.implicitWidth
        Layout.preferredHeight: root.implicitHeight

        Rectangle {
            anchors.fill: parent
            anchors.margins: 3
            radius: height / 2
            color: Colors.surfaceText
            opacity: mouse.pressed ? 0.14 : mouse.containsMouse ? 0.08 : 0
            Behavior on opacity { NumberAnimation { duration: 120 } }
        }
        Text {
            id: label
            anchors.fill: parent
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: Fcitx.shortLabel
            color: Fcitx.current.startsWith("keyboard-") ? Colors.surfaceText : Colors.primary
            font.family: Theme.font
            font.pixelSize: Theme.fontSize
            font.weight: Font.DemiBold
        }
        MouseArea {
            id: mouse
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: Qt.PointingHandCursor
            onClicked: m => {
                if (m.button === Qt.RightButton) root.quietNext();
                else Ui.togglePopout("inputmethod", root.screenName);
            }
        }
    }

    // Right click: switch while the bar holds the keyboard for a moment.
    // Otherwise the app behind still has a "focused" text field, and fcitx
    // shows its switch label at that app's last caret, wherever that is.
    // (Picking in the popout is already like this: it takes the keyboard.)
    function quietNext() {
        Ui.keyboardGrabOutput = root.screenName;
        grabSwitch.restart();
    }
    Timer { id: grabSwitch; interval: 80; onTriggered: { Fcitx.next(); grabRelease.restart(); } }
    Timer { id: grabRelease; interval: 200; onTriggered: if (Ui.keyboardGrabOutput === root.screenName) Ui.keyboardGrabOutput = "" }

    BarPopout {
        anchorItem: root
        screen: Quickshell.screens.find(s => s.name === root.screenName) ?? null
        open: root.open
        cardWidth: 280
        onDismissed: Ui.popout = ""

        Column {
            width: parent.width
            spacing: 8

            Label {
                leftPadding: 4
                text: "Typing language"
                font.pixelSize: Theme.fontSize + 2
                font.weight: Font.DemiBold
            }

            Column {
                width: parent.width
                spacing: 2
                Repeater {
                    model: Fcitx.methods
                    ListRow {
                        required property var modelData
                        width: parent.width
                        // The language's own short label in the badge (EN, 拼).
                        icon: ""
                        title: modelData.display
                        highlighted: modelData.name === Fcitx.current
                        trailingIcon: highlighted ? "check" : ""
                        onActivated: Fcitx.set(modelData.name)
                        Text {
                            x: 6; width: 30
                            anchors.verticalCenter: parent.verticalCenter
                            horizontalAlignment: Text.AlignHCenter
                            text: modelData.short
                            color: parent.highlighted ? Colors.primaryText : Colors.surfaceText
                            font.family: Theme.font
                            font.pixelSize: Theme.subtextSize + 1
                            font.weight: Font.DemiBold
                        }
                    }
                }
            }

            Rectangle { width: parent.width; height: 1; color: Colors.outlineVariant }

            ListRow {
                width: parent.width
                icon: "add"
                title: "Add languages…"
                onActivated: { Ui.popout = ""; Fcitx.openSettings(); }
            }

            Label {
                width: parent.width
                leftPadding: 4
                secondary: true
                text: "Super+` switches while typing"
            }
        }
    }
}
