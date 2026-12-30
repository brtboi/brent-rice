import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import Quickshell.Services.Pipewire
import QtQuick
import QtQuick.Layouts
import "../components"
import "../services"

// Sound submenu: output device, per-app volume (like EarTrumpet), and
// microphone level / input device.
ColumnLayout {
    id: root

    required property var host
    readonly property PwNode source: Pipewire.defaultAudioSource

    spacing: 8

    // Section header (Output / Applications / Microphone): bold, so it reads
    // as a header rather than another row.
    component SectionLabel: Label {
        Layout.fillWidth: true
        Layout.leftMargin: 8
        Layout.topMargin: 2
        font.weight: Font.Bold
    }

    // Small text button at the right end of a section header ("Test").
    component HeaderButton: Rectangle {
        id: hb
        property string text
        property bool lit: false
        signal clicked()
        implicitWidth: hbLabel.implicitWidth + 22
        implicitHeight: 26
        radius: 13
        color: lit ? Colors.primary : Colors.secondaryContainer
        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            color: hb.lit ? Colors.primaryText : Colors.secondaryContainerText
            opacity: hbMouse.pressed ? 0.16 : hbMouse.containsMouse ? 0.10 : 0
        }
        Label {
            id: hbLabel
            anchors.centerIn: parent
            text: hb.text
            color: hb.lit ? Colors.primaryText : Colors.secondaryContainerText
            font.pixelSize: Theme.fontSize - 2
        }
        MouseArea { id: hbMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: hb.clicked() }
    }

    // Live levels while the page is on screen: what's playing on the
    // current output, and what the current mic hears (scripts/level.py).
    readonly property bool live: visible && (host.isOpen ?? true)
    property real outLevel: 0
    property real micLevel: 0
    Process {
        running: root.live
        command: ["setpriv", "--pdeathsig", "TERM", "python3", Quickshell.shellDir + "/scripts/level.py", "sink"]
        stdout: SplitParser { onRead: line => root.outLevel = Number(line) || 0 }
        onRunningChanged: if (!running) root.outLevel = 0
    }
    Process {
        running: root.live
        command: ["setpriv", "--pdeathsig", "TERM", "python3", Quickshell.shellDir + "/scripts/level.py", "source"]
        stdout: SplitParser { onRead: line => root.micLevel = Number(line) || 0 }
        onRunningChanged: if (!running) root.micLevel = 0
    }

    // Output test: a chime in the left ear, then the right (scripts/sound-test.py).
    Process {
        id: outTest
        command: ["python3", Quickshell.shellDir + "/scripts/sound-test.py"]
    }

    // Mic test: record until Stop (or 30 s), then play it back.
    property string micTest: "idle"     // idle | recording | playing
    readonly property string micFile: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/quickshell-mic-test.wav"
    function micTestClicked() {
        if (micTest === "idle") { micTest = "recording"; micRec.running = true; }
        else if (micTest === "recording") micRec.running = false;
        else micPlay.running = false;
    }
    Process {
        id: micRec
        command: ["pw-record", "-P", "{ application.name = \"Mic test\" media.name = \"Mic test\" }", root.micFile]
        onRunningChanged: if (!running && root.micTest === "recording") { root.micTest = "playing"; micPlay.running = true; }
    }
    Process {
        id: micPlay
        command: ["pw-play", root.micFile]
        onRunningChanged: if (!running && root.micTest === "playing") root.micTest = "idle"
    }
    Timer { running: root.micTest === "recording"; interval: 30000; onTriggered: micRec.running = false }

    // Thin live level bar under a volume slider.
    component LevelBar: Item {
        id: lb
        property real level: 0
        property bool dim: false
        implicitHeight: 6
        Rectangle {
            anchors.fill: parent
            radius: height / 2
            color: Qt.alpha(Colors.surfaceText, 0.12)
        }
        Rectangle {
            height: parent.height
            radius: height / 2
            width: Math.max(height, parent.width * lb.level)
            opacity: lb.level > 0.01 ? 1 : 0
            color: lb.dim ? Colors.surfaceVariantText : Colors.primary
            Behavior on width { NumberAnimation { duration: 60 } }
        }
    }

    component Divider: Rectangle {
        Layout.fillWidth: true
        Layout.leftMargin: 8
        Layout.rightMargin: 8
        implicitHeight: 1
        color: Colors.outlineVariant
    }

    PageHeader {
        Layout.fillWidth: true
        title: "Sound"
        showBack: !(root.host.embedded ?? false)
        onBack: root.host.pop()
    }

    ScrollList {
        Layout.fillWidth: true
        maxHeight: 640
        spacing: 8

        // ---------- output ----------
        Tile {
            width: parent.width
            implicitHeight: outCol.implicitHeight + 12

            ColumnLayout {
                id: outCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 6
                spacing: 2

                RowLayout {
                    Layout.fillWidth: true
                    SectionLabel { text: "Output" }
                    HeaderButton {
                        text: outTest.running ? "Playing…" : "Test"
                        lit: outTest.running
                        Layout.rightMargin: 4
                        onClicked: outTest.running = !outTest.running
                    }
                }

                // Volume of the current output (same as the main page slider).
                Slider {
                    id: outVol
                    Layout.fillWidth: true
                    Layout.leftMargin: 4
                    Layout.rightMargin: 4
                    Layout.bottomMargin: 4
                    readonly property PwNode sink: Pipewire.defaultAudioSink
                    readonly property bool isMuted: sink?.audio?.muted ?? false
                    PwObjectTracker { objects: [outVol.sink] }
                    muted: isMuted
                    icon: isMuted ? "volume_off" : Audio.icon(sink) === "speaker" ? "volume_up" : Audio.icon(sink)
                    value: Math.min(1, sink?.audio?.volume ?? 0)
                    onMoved: v => { if (sink?.audio) { sink.audio.volume = v; sink.audio.muted = false; } }
                    onIconClicked: if (sink?.audio) sink.audio.muted = !sink.audio.muted
                }

                LevelBar {
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    Layout.rightMargin: 8
                    Layout.bottomMargin: 2
                    level: root.outLevel
                    dim: outVol.isMuted
                }

                Repeater {
                    model: Audio.sinks

                    ListRow {
                        required property var modelData
                        readonly property bool current: Pipewire.defaultAudioSink === modelData
                        Layout.fillWidth: true
                        icon: Audio.icon(modelData)
                        highlighted: current
                        title: Audio.shortName(modelData)
                        trailingIcon: current ? "check" : ""
                        onActivated: Pipewire.preferredDefaultAudioSink = modelData
                    }
                }
            }
        }

        // ---------- apps ----------
        Tile {
            width: parent.width
            implicitHeight: appCol.implicitHeight + 12

            ColumnLayout {
                id: appCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 6
                spacing: 4

                SectionLabel { text: "Applications" }

                Label {
                    visible: Audio.apps.length === 0
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    Layout.bottomMargin: 4
                    secondary: true
                    font.pixelSize: Theme.fontSize - 1
                    text: "Nothing is playing"
                }

                Repeater {
                    model: Audio.apps

                    Item {
                        id: appRow
                        required property var modelData
                        readonly property bool muted: modelData.audio?.muted ?? false
                        Layout.fillWidth: true
                        implicitHeight: 50

                        IconImage {
                            id: appIcon
                            x: 8
                            anchors.verticalCenter: parent.verticalCenter
                            implicitSize: 26
                            source: Audio.appIcon(appRow.modelData)
                            opacity: appRow.muted ? 0.5 : 1
                        }
                        Label {
                            anchors.left: appIcon.right
                            anchors.leftMargin: 10
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            y: 4
                            text: Audio.appName(appRow.modelData)
                        }
                        Slider {
                            anchors.left: appIcon.right
                            anchors.leftMargin: 10
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 3
                            implicitHeight: 22
                            muted: appRow.muted
                            icon: appRow.muted ? "volume_off" : "volume_up"
                            value: Math.min(1, appRow.modelData.audio?.volume ?? 0)
                            onMoved: v => { if (appRow.modelData.audio) { appRow.modelData.audio.volume = v; appRow.modelData.audio.muted = false; } }
                            onIconClicked: if (appRow.modelData.audio) appRow.modelData.audio.muted = !appRow.modelData.audio.muted
                        }
                    }
                }
            }
        }

        // ---------- microphone ----------
        Tile {
            width: parent.width
            visible: root.source !== null
            implicitHeight: micCol.implicitHeight + 12

            ColumnLayout {
                id: micCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 6
                spacing: 4

                RowLayout {
                    Layout.fillWidth: true
                    SectionLabel { text: "Microphone" }
                    HeaderButton {
                        text: ({ idle: "Test", recording: "Stop", playing: "Playing…" })[root.micTest]
                        lit: root.micTest !== "idle"
                        Layout.rightMargin: 4
                        onClicked: root.micTestClicked()
                    }
                }

                Slider {
                    Layout.fillWidth: true
                    Layout.leftMargin: 4
                    Layout.rightMargin: 4
                    readonly property bool isMuted: root.source?.audio?.muted ?? false
                    muted: isMuted
                    icon: isMuted ? "mic_off" : "mic"
                    value: Math.min(1, root.source?.audio?.volume ?? 0)
                    onMoved: v => { if (root.source?.audio) { root.source.audio.volume = v; root.source.audio.muted = false; } }
                    onIconClicked: if (root.source?.audio) root.source.audio.muted = !root.source.audio.muted
                }

                LevelBar {
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    Layout.rightMargin: 8
                    Layout.topMargin: 2
                    Layout.bottomMargin: 2
                    level: root.micLevel
                    dim: root.source?.audio?.muted ?? false
                }

                Repeater {
                    model: Audio.sources

                    ListRow {
                        required property var modelData
                        readonly property bool current: Pipewire.defaultAudioSource === modelData
                        Layout.fillWidth: true
                        icon: Audio.icon(modelData)
                        highlighted: current
                        title: Audio.shortName(modelData)
                        trailingIcon: current ? "check" : ""
                        onActivated: Pipewire.preferredDefaultAudioSource = modelData
                    }
                }
            }
        }

        Tile {
            width: parent.width
            implicitHeight: 52
            ListRow {
                anchors.fill: parent
                anchors.margins: 6
                icon: "settings"
                title: (root.host.embedded ?? false) ? "Advanced (KDE)…" : "Sound Settings…"
                onActivated: (root.host.embedded ?? false) ? Ui.launch(["kcmshell6", "kcm_pulseaudio"]) : Settings.show("sound")
            }
        }
    }
}
