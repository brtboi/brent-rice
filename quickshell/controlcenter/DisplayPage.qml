import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Layouts
import "../components"
import "../services"

// Displays submenu: every output niri knows about, with an on/off switch
// and scale chips. Changes apply live via `niri msg output` (not saved to
// config.kdl). The last enabled display can't be turned off.
ColumnLayout {
    id: root

    required property var host
    property var outputs: []       // [{ name, model, on, mode, scale, internal }]
    readonly property int enabledCount: outputs.filter(o => o.on).length
    readonly property var scales: [1, 1.25, 1.5, 1.75, 2]
    // Extended: each display has its own workspaces. Off: the external
    // display's workspaces are linked to the laptop's and switch with them
    // (niri/scripts/ws-sync.py, which watches this file).
    property bool extended: false
    readonly property string modeFile: Quickshell.env("HOME") + "/.local/state/niri/ws-independent"

    spacing: 8

    function refresh() { query.running = true; modeQuery.running = true; }
    function setExtended(on) {
        extended = on;
        Quickshell.execDetached(["sh", "-c", (on ? 'mkdir -p "$(dirname "$1")" && touch "$1"' : 'rm -f "$1"')
                                 + '; pkill -USR1 -f ws-sync.py', "sh", modeFile]);
    }
    function apply(args) {
        Ui.quiet(2500);   // relayout events from this change aren't user actions
        setter.command = ["niri", "msg", "output"].concat(args);
        setter.running = true;
    }

    Process {
        id: query
        running: true
        command: ["niri", "msg", "-j", "outputs"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const o = JSON.parse(text);
                    root.outputs = Object.values(o).map(x => {
                        const m = x.current_mode !== null ? x.modes[x.current_mode] : null;
                        return {
                            name: x.name,
                            model: [x.make, x.model].filter(v => v && v !== "Unknown").join(" ") || x.name,
                            on: x.logical !== null,
                            mode: m ? m.width + "×" + m.height + " @ " + Math.round(m.refresh_rate / 1000) + " Hz" : "",
                            scale: x.logical?.scale ?? 1,
                            internal: x.name.startsWith("eDP")
                        };
                    }).sort((a, b) => b.internal - a.internal || a.name.localeCompare(b.name));
                } catch (e) { console.warn("outputs: " + e); }
            }
        }
    }
    Process { id: setter; onExited: root.refresh() }
    Process {
        id: modeQuery
        running: true
        command: ["test", "-e", root.modeFile]
        onExited: code => root.extended = code === 0
    }

    PageHeader {
        Layout.fillWidth: true
        title: "Displays"
        showBack: !(root.host.embedded ?? false)
        onBack: root.host.pop()
    }

    Repeater {
        model: root.outputs

        Tile {
            id: card
            required property var modelData
            Layout.fillWidth: true
            implicitHeight: cardBody.implicitHeight + 20

            Column {
                id: cardBody
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 10
                spacing: 10

                Item {
                    width: parent.width
                    height: 34

                    Rectangle {
                        id: badge
                        anchors.verticalCenter: parent.verticalCenter
                        width: 34; height: 34; radius: 17
                        color: card.modelData.on ? Colors.primary : Colors.surfaceContainerHighest
                        MaterialIcon {
                            anchors.centerIn: parent
                            icon: card.modelData.internal ? "laptop" : "desktop_windows"
                            size: 18
                            fill: 1
                            color: card.modelData.on ? Colors.primaryText : Colors.surfaceText
                        }
                    }
                    Column {
                        anchors.left: badge.right
                        anchors.leftMargin: 10
                        anchors.right: sw.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        Label { width: parent.width; text: card.modelData.internal ? "Built-in Display" : card.modelData.model }
                        Label { width: parent.width; secondary: true; text: card.modelData.on ? card.modelData.mode : "Off" }
                    }
                    Switch {
                        id: sw
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        checked: card.modelData.on
                        enabled: !(card.modelData.on && root.enabledCount <= 1)
                        opacity: enabled ? 1 : 0.5
                        onActivated: root.apply([card.modelData.name, card.modelData.on ? "off" : "on"])
                    }
                }

                // Scale chips
                Row {
                    visible: card.modelData.on
                    spacing: 6
                    Label { anchors.verticalCenter: parent.verticalCenter; text: "Scale"; secondary: true; width: 42 }
                    Repeater {
                        model: root.scales
                        Focusable {
                            id: chip
                            required property var modelData
                            readonly property bool active: Math.abs(card.modelData.scale - modelData) < 0.01
                            width: 46; height: 26
                            layerColor: active ? Colors.secondaryContainerText : Colors.surfaceText
                            onActivated: root.apply([card.modelData.name, "scale", String(modelData)])
                            Rectangle {
                                z: -1
                                anchors.fill: parent
                                radius: height / 2
                                color: chip.active ? Colors.secondaryContainer : Colors.surfaceContainerHighest
                            }
                            Label {
                                anchors.centerIn: parent
                                text: chip.modelData + "×"
                                color: chip.active ? Colors.secondaryContainerText : Colors.surfaceText
                            }
                        }
                    }
                }
            }
        }
    }

    Tile {
        Layout.fillWidth: true
        implicitHeight: 54
        visible: root.enabledCount > 1
        Rectangle {
            id: modeBadge
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            width: 34; height: 34; radius: 17
            color: root.extended ? Colors.primary : Colors.surfaceContainerHighest
            MaterialIcon {
                anchors.centerIn: parent
                icon: root.extended ? "splitscreen_right" : "link"
                size: 18
                fill: 1
                color: root.extended ? Colors.primaryText : Colors.surfaceText
            }
        }
        Column {
            anchors.left: modeBadge.right
            anchors.leftMargin: 10
            anchors.right: modeSw.left
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            Label { width: parent.width; text: "Extend desktop" }
            Label {
                width: parent.width
                secondary: true
                text: root.extended ? "Each display has its own workspaces" : "Workspaces switch together"
            }
        }
        Switch {
            id: modeSw
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            checked: root.extended
            onActivated: root.setExtended(!root.extended)
        }
    }
    Tile {
        Layout.fillWidth: true
        implicitHeight: 52
        visible: !(root.host.embedded ?? false)
        ListRow {
            anchors.fill: parent
            anchors.margins: 6
            icon: "settings"
            title: "Display Settings…"
            onActivated: Settings.show("display")
        }
    }

}
