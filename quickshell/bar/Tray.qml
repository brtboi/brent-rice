import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import QtQuick
import "../components"
import "../services"

// StatusNotifierItem tray. Left click activates, right click opens the
// app's menu in our own glass popout (submenus slide in place), middle
// click is the secondary action, scroll is forwarded.
Pill {
    id: root

    required property var window
    property string screenName

    // The tray item whose menu is open, and the submenu path inside it.
    property var menuItem: null
    property Item menuAnchor: null
    property var menuStack: []
    readonly property bool menuOpen: Ui.popout === "tray" && Ui.popoutOutput === screenName && menuItem !== null

    function openMenu(item, anchor) {
        if (menuOpen && menuItem === item) { Ui.popout = ""; return; }
        menuItem = item;
        menuAnchor = anchor;
        menuStack = [item.menu];
        if (Ui.popout === "tray") Ui.popout = "";   // re-open under the new icon
        Ui.togglePopout("tray", screenName);
    }
    function closeMenu() { Ui.popout = ""; }

    // Some apps (Electron) never deliver a submenu's entries over DBusMenu.
    // If one is still empty shortly after opening, fall back to the app's
    // native menu so nothing is unreachable.
    Timer {
        id: emptySubmenu
        interval: 700
        onTriggered: {
            if (root.menuStack.length < 2 || opener.children.values.length > 0) return;
            const item = root.menuItem, anchor = root.menuAnchor;
            root.closeMenu();
            if (item?.hasMenu && anchor) {
                const p = anchor.mapToItem(null, 0, anchor.height + 6);
                item.display(root.window, p.x, p.y);
            }
        }
    }

    // fcitx5's own icon is left out: the input-method pill (InputPill)
    // shows the language instead.
    readonly property var items: SystemTray.items.values.filter(i => i.id !== "Fcitx")
    visible: items.length > 0
    padding: 8
    spacing: 6

    Repeater {
        model: root.items

        Item {
            id: item
            required property SystemTrayItem modelData

            implicitWidth: 20
            implicitHeight: 20

            Rectangle {
                anchors.fill: parent
                anchors.margins: -2
                radius: width / 2
                color: Colors.surfaceText
                opacity: mouse.containsMouse || (root.menuOpen && root.menuItem === item.modelData) ? 0.10 : 0
                Behavior on opacity { NumberAnimation { duration: 120 } }
            }

            IconImage {
                anchors.centerIn: parent
                implicitSize: 16
                source: item.modelData.icon
            }

            MouseArea {
                id: mouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                cursorShape: Qt.PointingHandCursor
                onClicked: m => {
                    const t = item.modelData;
                    if (m.button === Qt.MiddleButton) t.secondaryActivate();
                    else if (m.button === Qt.RightButton || t.onlyMenu) { if (t.hasMenu) root.openMenu(t, item); }
                    else t.activate();
                }
                onWheel: w => item.modelData.scroll(w.angleDelta.y / 120, false)
            }
        }
    }

    BarPopout {
        id: popout
        anchorItem: root.menuAnchor ?? root
        screen: Quickshell.screens.find(s => s.name === root.screenName) ?? null
        open: root.menuOpen
        cardWidth: 248
        padding: 6
        onDismissed: root.closeMenu()

        QsMenuOpener {
            id: opener
            menu: root.menuStack[root.menuStack.length - 1] ?? null
        }

        Column {
            id: list
            width: parent.width
            spacing: 0

            // Slide + fade when entering / leaving a submenu.
            property int depth: root.menuStack.length
            onDepthChanged: { slide.from = depth > lastDepth ? 18 : -18; lastDepth = depth; enter.restart(); }
            property int lastDepth: 1
            transform: Translate { id: slideT }
            ParallelAnimation {
                id: enter
                NumberAnimation { id: slide; target: slideT; property: "x"; to: 0; duration: 200; easing.type: Easing.OutCubic }
                NumberAnimation { target: list; property: "opacity"; from: 0.2; to: 1; duration: 180 }
            }

            // Back row inside a submenu.
            MenuRow {
                visible: root.menuStack.length > 1
                leading: "arrow_back"
                label: "Back"
                secondaryText: true
                onActivated: root.menuStack = root.menuStack.slice(0, -1)
            }
            Rectangle {
                visible: root.menuStack.length > 1
                width: parent.width
                height: 9
                color: "transparent"
                Rectangle { anchors.centerIn: parent; width: parent.width - 16; height: 1; color: Colors.outlineVariant }
            }

            Repeater {
                model: opener.children

                Loader {
                    id: entryLoader
                    required property var modelData
                    width: list.width
                    sourceComponent: modelData.isSeparator ? separator : row

                    Component {
                        id: separator
                        Item {
                            height: 9
                            Rectangle { anchors.centerIn: parent; width: parent.width - 16; height: 1; color: Colors.outlineVariant }
                        }
                    }
                    Component {
                        id: row
                        MenuRow {
                            readonly property var e: entryLoader.modelData
                            enabled: e.enabled
                            opacity: e.enabled ? 1 : 0.45
                            iconSource: e.icon ?? ""
                            leading: e.buttonType === QsMenuButtonType.CheckBox ? (e.checkState === Qt.Checked ? "check_box" : "check_box_outline_blank")
                                   : e.buttonType === QsMenuButtonType.RadioButton ? (e.checkState === Qt.Checked ? "radio_button_checked" : "radio_button_unchecked")
                                   : ""
                            label: root.stripMnemonic(e.text)
                            trailing: e.hasChildren ? "chevron_right" : ""
                            onActivated: {
                                if (e.hasChildren) { root.menuStack = root.menuStack.concat([e]); emptySubmenu.restart(); return; }
                                e.triggered();
                                root.closeMenu();
                            }
                        }
                    }
                }
            }
        }
    }

    // DBusMenu marks mnemonics with "_" ("__" is a literal underscore).
    function stripMnemonic(t) {
        return (t ?? "").replace(/__/g, "\u0001").replace(/_/g, "").replace(/\u0001/g, "_");
    }
}
