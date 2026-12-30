import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import QtQuick
import "../components"
import "../services"

// The close workspace confirmation (Super+Shift+W, see
// services/CloseWorkspace.qml): the force quit card (ForceQuitDialog.qml)
// naming the workspace and listing its windows (icon and title), with Cancel
// and a red Close button. Super+Shift+W again (or Close) closes it; any
// other key, a click outside the buttons, or the 30 s countdown cancels.
//
// Same surface model as the picker: 1x1 while closed, full screen while
// open (the empty area catches the cancelling click), niri blurs the card.
PanelWindow {
    id: win

    // One per screen (Variants in shell.qml), like the control center:
    // moving one window between screens crashes Qt Wayland.
    required property var modelData
    readonly property var targetScreen: modelData
    readonly property bool here: (Quickshell.screens.find(s => s.name === CloseWorkspace.output) ?? Quickshell.screens[0])?.name === modelData?.name
    readonly property bool isOpen: CloseWorkspace.open && here
    readonly property bool shown: win.isOpen || progress > 0
    readonly property var t: CloseWorkspace.target

    screen: targetScreen
    anchors { top: true; left: true }
    implicitWidth: shown ? (targetScreen?.width ?? 1) : 1
    implicitHeight: shown ? (targetScreen?.height ?? 1) : 1
    mask: shown ? null : noInput
    Region { id: noInput }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-closews"
    WlrLayershell.keyboardFocus: win.isOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    property real progress: win.isOpen ? 1 : 0
    Behavior on progress {
        NumberAnimation {
            duration: win.isOpen ? 160 : 130
            easing.type: win.isOpen ? Easing.OutQuint : Easing.OutCubic
        }
    }

    // The open "pop": scale overshoots a little (OutBack), then settles.
    property real pop: 1
    NumberAnimation {
        id: popAnim
        target: win; property: "pop"
        from: 0.86; to: 1
        duration: 200
        easing.type: Easing.OutBack
        easing.overshoot: 2.2
    }
    Connections {
        target: CloseWorkspace
        function onOpenChanged() {
            if (!win.isOpen) return;
            keys.forceActiveFocus();
            popAnim.restart();
        }
    }

    // Keys: lone modifiers do nothing (Super+Shift are still held from the
    // first press), everything else cancels. A second Super+Shift+W never
    // gets here: it's niri's bind, which calls CloseWorkspace.ask() again.
    Item {
        id: keys
        focus: true
        Keys.onPressed: e => {
            e.accepted = true;
            if ([Qt.Key_Shift, Qt.Key_Control, Qt.Key_Alt, Qt.Key_AltGr, Qt.Key_Meta,
                 Qt.Key_Super_L, Qt.Key_Super_R, Qt.Key_Hyper_L, Qt.Key_Hyper_R, Qt.Key_CapsLock].includes(e.key)) return;
            CloseWorkspace.cancel();
        }
    }

    // Any click outside the buttons cancels.
    MouseArea {
        anchors.fill: parent
        enabled: win.isOpen
        acceptedButtons: Qt.AllButtons
        onPressed: CloseWorkspace.cancel()
    }

    // Open: the pop; close: shrink a bit while fading.
    readonly property real scaleNow: win.isOpen ? pop : 0.94 + 0.06 * progress
    readonly property bool blurOn: win.isOpen && progress > 0.25
    Item {
        id: cardArea
        x: card.x + card.width * (1 - win.scaleNow) / 2
        y: card.y
        width: card.width * win.scaleNow
        height: card.height * win.scaleNow
    }
    BackgroundEffect.blurRegion: Region {
        Region { item: win.blurOn ? cardArea : null; radius: 26 }
        Region { width: 1; height: 1 }   // never empty (see DESIGN.md)
    }

    Item {
        id: card
        visible: win.shown
        width: 440
        height: body.implicitHeight + 48
        x: Math.round(((win.targetScreen?.width ?? 1280) - width) / 2)
        // Top edge where the launcher sits (22% down), not dead center.
        y: Math.round((win.targetScreen?.height ?? 800) * 0.22)
        opacity: Math.min(1, win.progress * 2)
        transform: Scale { origin.x: card.width / 2; origin.y: 0; xScale: win.scaleNow; yScale: win.scaleNow }

        Glass { anchors.fill: parent; radius: 26; surface: "dialogs" }

        Column {
            id: body
            x: 24; y: 24
            width: card.width - 48
            spacing: 18

            Column {
                width: parent.width
                spacing: 6
                Label {
                    width: parent.width
                    text: `Close ${win.t?.name ?? "workspace"}?`
                    font.pixelSize: 19
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Label {
                    width: parent.width
                    secondary: true
                    font.pixelSize: 14
                    wrapMode: Text.WordWrap
                    text: {
                        const n = win.t?.windows ?? 0;
                        const m = win.t?.monitors ?? 1;
                        return `${n} window${n === 1 ? "" : "s"} will close` + (m > 1 ? `, on ${m} monitors` : "");
                    }
                }
            }

            // The windows that will close: app icon and title, the first 8.
            Column {
                width: parent.width
                spacing: 8
                Repeater {
                    model: (win.t?.list ?? []).slice(0, 8)
                    Row {
                        required property var modelData
                        width: parent.width
                        spacing: 12
                        IconImage {
                            id: rowIcon
                            anchors.verticalCenter: parent.verticalCenter
                            implicitSize: 24
                            source: modelData.icon
                        }
                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - rowIcon.width - 12
                            text: modelData.title
                            font.pixelSize: 14
                            elide: Text.ElideRight
                        }
                    }
                }
                Label {
                    readonly property int more: (win.t?.list ?? []).length - 8
                    visible: more > 0
                    leftPadding: 36
                    secondary: true
                    font.pixelSize: 13
                    text: `and ${more} more`
                }
            }

            // Countdown on the left, buttons on the right.
            Item {
                width: parent.width
                height: 40
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    secondary: true
                    font.pixelSize: 13
                    font.features: { "tnum": 1 }
                    text: `Cancels in ${CloseWorkspace.remaining} s`
                }
                Row {
                    anchors.right: parent.right
                    spacing: 10
                    DialogButton {
                        text: "Cancel"
                        onActivated: CloseWorkspace.cancel()
                    }
                    DialogButton {
                        text: "Close"
                        hint: "Super + Shift + W"
                        danger: true
                        onActivated: CloseWorkspace.confirm()
                    }
                }
            }
        }
    }
}
