import Quickshell
import Quickshell.Services.UPower
import Quickshell.Widgets
import QtQuick
import QtQuick.Layouts
import "../components"
import "../controlcenter"
import "../services"
import "SwitchCurves.js" as Curves

// The Settings app (services/Settings.qml has the data; scripts/settings.py
// reads and writes it). A normal window: sidebar on the left, the section
// on the right. Network, Bluetooth, Sound and Display reuse the control
// center's pages; everything else is built from the row types at the end
// of this file.
FloatingWindow {
    id: win

    // Lives only while open (a LazyLoader in shell.qml creates and destroys
    // it); closing it from niri (Super+W) comes back as visible = false.
    visible: true
    title: "Settings"
    // Neutral grey glass whatever the wallpaper (niri blurs behind it:
    // window rule in config.kdl); only accents (selection, switches,
    // buttons, headings) follow the theme.
    color: Qt.alpha(Colors.fixed.surface, 0.78)
    implicitWidth: 980
    implicitHeight: 700
    minimumSize: Qt.size(760, 480)
    onVisibleChanged: if (!visible) Settings.open = false

    // Stand-in for the control center, for its embedded pages.
    QtObject {
        id: pageHost
        property bool embedded: true
        function pop() {}
        function close() {}
        function push(p) { Settings.section = { wifi: "network", bluetooth: "bluetooth", sound: "sound", display: "display", power: "power" }[p] ?? Settings.section; }
    }

    // Clicking anywhere outside a text box (a number box, a search field)
    // takes the focus off it, which applies what was typed. Over everything,
    // but it only watches: the click still goes to whatever is under it.
    Item {
        id: unfocuser
        anchors.fill: parent
        z: 10000
        TapHandler {
            gesturePolicy: TapHandler.DragThreshold
            grabPermissions: PointerHandler.ApprovesTakeOverByAnything
            onPressedChanged: {
                if (!pressed) return;
                const f = unfocuser.Window.activeFocusItem;
                if (!f || f.cursorPosition === undefined) return;     // not a text box
                const p = f.mapFromItem(null, point.scenePosition.x, point.scenePosition.y);
                if (p.x < 0 || p.y < 0 || p.x > f.width || p.y > f.height)
                    win.contentItem.forceActiveFocus();
            }
        }
    }

    // ---------- sidebar ----------
    Rectangle {
        id: sidebar
        // Collapses to an icon rail (☰ at the top; remembered in Settings).
        readonly property bool collapsed: Settings.navCollapsed
        width: collapsed ? 72 : 250
        Behavior on width { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
        height: parent.height
        clip: true
        color: Qt.alpha(Colors.fixed.surfaceContainerLow, 0.55)

        Column {
            anchors.fill: parent
            anchors.margins: 12
            anchors.topMargin: 12
            spacing: 2

            Item {
                width: parent.width
                height: 48
                Rectangle {
                    id: menuBtn
                    x: 4
                    anchors.verticalCenter: parent.verticalCenter
                    width: 40; height: 40; radius: 20
                    color: menuMouse.containsMouse ? Qt.alpha(Colors.fixed.surfaceText, 0.08) : "transparent"
                    MaterialIcon { anchors.centerIn: parent; icon: "menu"; size: 22; color: Colors.fixed.surfaceText }
                    MouseArea {
                        id: menuMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Settings.navCollapsed = !Settings.navCollapsed
                    }
                }
                Label {
                    anchors.left: menuBtn.right
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Settings"
                    font.pixelSize: 20
                    font.weight: Font.DemiBold
                    opacity: sidebar.collapsed ? 0 : 1
                    Behavior on opacity { NumberAnimation { duration: 150 } }
                }
            }
            Item { width: 1; height: 6 }

            Repeater {
                model: Settings.sections
                delegate: Rectangle {
                    id: nav
                    required property var modelData
                    readonly property bool sel: Settings.section === modelData[0]
                    width: parent.width
                    height: 40
                    radius: 20
                    color: sel ? Colors.secondaryContainer : navMouse.containsMouse ? Qt.alpha(Colors.fixed.surfaceText, 0.08) : "transparent"
                    Behavior on color { ColorAnimation { duration: 120 } }
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        x: 16
                        spacing: 14
                        MaterialIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            icon: nav.modelData[1]
                            size: 20
                            fill: nav.sel ? 1 : 0
                            color: nav.sel ? Colors.secondaryContainerText : Colors.fixed.surfaceVariantText
                        }
                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: nav.modelData[2]
                            font.pixelSize: 14
                            color: nav.sel ? Colors.secondaryContainerText : Colors.fixed.surfaceText
                            opacity: sidebar.collapsed ? 0 : 1
                            Behavior on opacity { NumberAnimation { duration: 150 } }
                        }
                    }
                    MouseArea {
                        id: navMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Settings.section = nav.modelData[0]
                    }
                    // Collapsed: the name on hover.
                    Rectangle {
                        parent: win.contentItem
                        visible: sidebar.collapsed && navMouse.containsMouse
                        x: sidebar.width - 4
                        y: nav.mapToItem(win.contentItem, 0, 0).y + (nav.height - height) / 2
                        z: 10
                        width: tipLabel.implicitWidth + 20
                        height: 28
                        radius: 8
                        color: Colors.fixed.surfaceContainerHighest
                        Label { id: tipLabel; anchors.centerIn: parent; text: nav.modelData[2] }
                    }
                }
            }
        }
    }

    // ---------- content ----------
    // The page area. Its Flickable doesn't scroll by itself (interactive:
    // false: Qt's own wheel scrolling is slow and swallowed every event);
    // the wheel events go up to this item's handler instead.
    MouseArea {
        id: scrollArea
        anchors { left: sidebar.right; right: parent.right; top: parent.top; bottom: parent.bottom }
        acceptedButtons: Qt.NoButton      // clicks go through; only the wheel
        onWheel: e => flick.wheel(e)
    Flickable {
        id: flick
        anchors.fill: parent
        contentHeight: content.implicitHeight + 64
        clip: true
        interactive: false
        boundsBehavior: Flickable.StopAtBounds

        // Browser-like scrolling (Qt's own is slow; the wheel events come
        // here from scrollArea, the Flickable doesn't scroll by itself).
        //  - Mouse wheel (no scroll phase; it may still carry a pixelDelta,
        //    and a hi-res wheel sends a click as several 15-unit steps):
        //    80 px per click (120 units, ~4 lines like Firefox), smoothed
        //    over 120 ms, no momentum; fast spins add up.
        //  - Touchpad (begin/update/end phases): follows the fingers 1:1
        //    (from angleDelta, which keeps the fractions pixelDelta rounds
        //    away); new contact stops a fling at once; on lift, a short
        //    fling that slows by 0.5 % of its speed per ms (Firefox's
        //    apz.fling_friction is 0.2 %: a longer glide) until under
        //    0.02 px/ms. Fingers resting on the touchpad stop it too (niri
        //    fork's TouchpadHoldStarted: Qt can't see hold gestures).
        readonly property real maxY: Math.max(0, contentHeight - height)
        function clampY(y) { return Math.max(0, Math.min(maxY, y)); }
        NumberAnimation { id: wheelGlide; target: flick; property: "contentY"; duration: 120; easing.type: Easing.OutQuad }
        property var recent: []          // [ms, dy] of recent touchpad moves
        property real flingV: 0          // px/ms, > 0 = toward the bottom
        FrameAnimation {
            id: fling
            onTriggered: {
                const dt = Math.min(50, frameTime * 1000);
                const y = flick.clampY(flick.contentY + flick.flingV * dt);
                if (y === flick.contentY) { stop(); return; }   // hit an end
                flick.contentY = y;
                flick.flingV *= Math.pow(1 - 0.005, dt);
                if (Math.abs(flick.flingV) < 0.02) stop();
            }
        }
        function startFling() {
            if (recent.length === 0) return;
            const last = recent[recent.length - 1][0];
            const r = recent.filter(e => last - e[0] < 60);
            recent = [];
            if (r.length < 3) return;
            const dt = Math.max(8, r[r.length - 1][0] - r[0][0]);
            const v = r.slice(1).reduce((a, e) => a + e[1], 0) / dt;
            if (Math.abs(v) < 0.3) return;
            flingV = Math.max(-4, Math.min(4, v));
            fling.start();
        }
        // Fingers resting on the touchpad stop the fling (our niri fork
        // reports libinput hold gestures; Qt doesn't see them itself).
        Connections {
            target: Niri
            function onTouchpadHold() { fling.stop(); flick.recent = []; }
        }
        // In case the end-of-scroll event never comes.
        Timer { id: fingersUp; interval: 150; onTriggered: flick.startFling() }
        function wheel(e) {
            const phase = e.phase ?? 0;          // Qt.NoScrollPhase = mouse wheel
            if (phase === Qt.NoScrollPhase) {
                fling.stop();
                const from = wheelGlide.running ? wheelGlide.to : contentY;
                wheelGlide.stop();
                wheelGlide.to = clampY(from - e.angleDelta.y / 120 * 80);
                wheelGlide.start();
            } else if (phase === Qt.ScrollBegin) {
                fling.stop();
                wheelGlide.stop();
                recent = [];
            } else if (phase === Qt.ScrollEnd) {
                fingersUp.stop();
                startFling();
            } else {
                fling.stop();
                wheelGlide.stop();
                const dy = -e.angleDelta.y / 12;    // = the touchpad's pixels, unrounded
                contentY = clampY(contentY + dy);
                recent = recent.concat([[Date.now(), dy]]).slice(-16);
                fingersUp.restart();
            }
            e.accepted = true;
        }

        Loader {
            id: content
            x: Math.max(32, (flick.width - width) / 2)
            y: 28
            width: Math.min(680, flick.width - 64)
            sourceComponent: ({
                network: networkPage, bluetooth: bluetoothPage, sound: soundPage, display: displayPage,
                wallpaper: wallpaperPage, animations: animationsPage, glass: glassPage, input: inputPage, keyboard: keyboardPage, power: powerPage,
                apps: appsPage, fonts: fontsPage, time: timePage, about: aboutPage
            })[Settings.section] ?? aboutPage
            onSourceComponentChanged: flick.contentY = 0
        }
    }
    }

    // ---------- sections ----------
    Component { id: networkPage; WifiPage { host: pageHost } }
    Component { id: bluetoothPage; BluetoothPage { host: pageHost } }
    Component { id: soundPage; SoundPage { host: pageHost } }

    Component {
        id: displayPage
        ColumnLayout {
            spacing: 14
            DisplayPage { Layout.fillWidth: true; host: pageHost }
            Group { title: "Arrangement" }
            DisplayArrange { Layout.fillWidth: true }
            SwitchRow {
                title: "Match display sizes for the pointer"
                subtitle: "The pointer crosses to the other display at the same height on your desk, not the same pixel row (like LittleBigMouse)"
                key: "pointer.physical-crossing"
            }
            Group { title: "Brightness"; visible: Brightness.available }
            Slider {
                Layout.fillWidth: true
                visible: Brightness.available
                icon: "brightness_6"
                value: Brightness.value
                onMoved: v => Brightness.set(v)
            }
            Group { title: "Keep this layout" }
            ButtonRow {
                title: "Save display layout"
                subtitle: ({ saving: "Saving…", saved: "Saved to config.kdl: used at every login",
                             unchanged: "config.kdl already has this layout",
                             invalid: "Couldn't save (niri rejected it); nothing changed" })[Settings.displaySave]
                          ?? "Changes above apply now but are forgotten at logout; this keeps them"
                button: "Save"
                onClicked: Settings.saveDisplays()
            }
        }
    }

    Component {
        id: wallpaperPage
        ColumnLayout {
            spacing: 14
            Header { title: "Wallpaper" }
            // The current wallpaper, as it's cropped on screen.
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: width * 10 / 16
                radius: 18
                color: Qt.alpha(Colors.surfaceText, 0.08)
                clip: true
                Image {
                    anchors.fill: parent
                    anchors.margins: 4
                    source: {
                        const r = Object.values(Wallpaper.renders)[0];
                        return r?.file ? "file://" + r.file : Wallpaper.current ? "file://" + Wallpaper.current : "";
                    }
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    sourceSize.width: 1200
                }
            }
            ButtonRow {
                title: "Change wallpaper"
                subtitle: "Super+B · pick, crop and set from ~/Pictures/Wallpapers"
                button: "Open picker"
                onClicked: Wallpaper.show()
            }
            SwitchRow {
                title: "Colors from wallpaper"
                subtitle: "The shell and the window border take their colors from the wallpaper"
                key: "wallpaper.colors"
            }
            ButtonRow {
                title: "Wallpaper folder"
                subtitle: "~/Pictures/Wallpapers"
                button: "Open"
                onClicked: Ui.launch(["xdg-open", Quickshell.env("HOME") + "/Pictures/Wallpapers"])
            }
        }
    }

    Component {
        id: animationsPage
        ColumnLayout {
            id: ap
            spacing: 14
            readonly property string key: "animation.workspace-switch"
            // Edits show at once here; they go to niri (settings.py →
            // settings.kdl) once you stop dragging for a moment.
            property var edited: null
            readonly property var a: edited ?? Settings.values[key] ?? ({})
            property string track: "outgoing"
            readonly property var t: a[track] ?? {}

            function copy(o) { return JSON.parse(JSON.stringify(o)); }
            function setTop(k, v) { const n = copy(a); n[k] = v; edited = n; commit.restart(); }
            function setTrack(tr, k, v) { const n = copy(a); n[tr] = Object.assign({}, n[tr], { [k]: v }); edited = n; commit.restart(); }
            function setPair(k, i, v) {
                const p = (t[k] ?? (k === "scale" || k === "opacity" ? [1, 1] : [0, 0])).slice();
                p[i] = v;
                setTrack(track, k, p);
            }
            Timer { id: commit; interval: 350; onTriggered: Settings.set(ap.key, ap.edited) }

            // Presets: [name, icon, duration, leaving, arriving]; tracks
            // list only what differs from niri's own (slide off up / in from below).
            readonly property var presets: [
                ["Squeeze", "compress", 450, { end: 0.4, curve: "ease-in-cubic", "move-y": [0, -0.5], "scale-y": [1, 0] },
                                             { start: 0.55, "move-y": [0.5, 0], "scale-y": [0, 1] }],
                ["One after another", "low_priority", 350, { end: 0.5, curve: "ease-in-cubic" }, { start: 0.4 }],
                ["Together", "swap_vert", 300, {}, {}],
                ["Fade", "gradient", 320, { end: 0.55, curve: "ease-in-quad", "move-y": [0, 0], opacity: [1, 0], scale: [1, 0.97] },
                                         { start: 0.35, "move-y": [0, 0], opacity: [0, 1], scale: [1.03, 1] }],
                ["Zoom", "zoom_in", 380, { end: 0.6, curve: "ease-in-cubic", "move-y": [0, 0], scale: [1, 0.85], opacity: [1, 0] },
                                         { start: 0.25, "move-y": [0, 0], scale: [1.15, 1], opacity: [0, 1] }],
                ["Cover", "layers", 400, { "move-y": [0, -0.08], scale: [1, 0.9], opacity: [1, 0.3], "corner-radius": [0, 28] },
                                         { "corner-radius": [28, 0] }],
                ["Flip", "flip", 420, { end: 0.5, curve: "ease-in-cubic", "move-y": [0, -0.25], "tilt-x": [0, -70], opacity: [1, 0] },
                                      { start: 0.5, "move-y": [0.25, 0], "tilt-x": [70, 0], opacity: [0, 1] }],
                ["Wipe", "vertical_align_top", 360, { "move-y": [0, 0], opacity: [1, 0.6] },
                                                    { "move-y": [0, 0], "crop-top": [1, 0], curve: "ease-in-out-cubic" }],
                ["Sideways", "swap_horiz", 320, { "move-y": [0, 0], "move-x": [0, -1] }, { "move-y": [0, 0], "move-x": [1, 0] }],
            ]
            function applyPreset(pr) {
                const base = (tr) => ({ start: 0, end: 1, curve: "ease-out-cubic", "on-top": tr === "incoming",
                                        "move-y": tr === "incoming" ? [1, 0] : [0, -1] });
                edited = { "duration-ms": pr[2], perspective: 1.5, "flip-going-up": true,
                           outgoing: Object.assign(base("outgoing"), pr[3]), incoming: Object.assign(base("incoming"), pr[4]) };
                commit.restart();
                prog.restart();
            }

            Header { title: "Animations" }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                secondary: true
                text: "How switching workspace looks (Super+Up/Down, or the wheel over the bar's workspaces). The preview below plays it down, then back up; changes apply to niri as you make them. Swiping on the touchpad and the overview keep the plain slide."
            }

            // ---- preview ----
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: preview.implicitHeight + 8
                radius: 18
                color: Qt.alpha(Colors.surfaceText, 0.08)
                clip: true
                SwitchPreview {
                    id: preview
                    x: 4; y: 4
                    width: parent.width - 8
                    anim: ap.a
                    progress: prog.p
                    goingUp: prog.up
                    wallpaper: {
                        const r = Object.values(Wallpaper.renders)[0];
                        return r?.file ? "file://" + r.file : Wallpaper.current ? "file://" + Wallpaper.current : "";
                    }
                }
                Label {
                    anchors { left: parent.left; bottom: parent.bottom; margins: 14 }
                    text: prog.up ? "↑ going up (mirrored)" : "↓ going down"
                    font.pixelSize: 12
                    color: "white"
                    style: Text.Outline; styleColor: Qt.rgba(0, 0, 0, 0.4)
                }
            }
            // Plays the switch on a loop: down, a pause, back up, a pause.
            QtObject {
                id: prog
                property real p: 0
                property bool up: false
                property bool playing: true
                property real hold: 0          // seconds left paused at the end
                function restart() { p = 0; hold = 0; playing = true; }
            }
            FrameAnimation {
                running: prog.playing
                onTriggered: {
                    const dt = Math.min(0.05, frameTime);
                    if (prog.hold > 0) {
                        prog.hold -= dt;
                        if (prog.hold <= 0) { prog.up = !prog.up; prog.p = 0; }
                        return;
                    }
                    const dur = (ap.a["duration-ms"] ?? 350) / 1000 * (slowMo.selected ? 4 : 1);
                    prog.p = Math.min(1, prog.p + dt / dur);
                    if (prog.p >= 1) prog.hold = 0.7;
                }
            }
            Row {
                spacing: 8
                Chip { icon: prog.playing ? "pause" : "play_arrow"; text: prog.playing ? "Pause" : "Play"; onClicked: prog.playing = !prog.playing }
                Chip { id: slowMo; icon: "slow_motion_video"; text: "Slow motion"; onClicked: selected = !selected }
                Chip {
                    icon: "swap_vert"
                    text: "Try it for real"
                    onClicked: {
                        if (commit.running) { commit.stop(); Settings.set(ap.key, ap.edited); }
                        const s = (ap.a["duration-ms"] ?? 350) / 1000 + 0.6;
                        Quickshell.execDetached(["sh", "-c", `sleep 0.4; niri msg action focus-workspace-down; sleep ${s}; niri msg action focus-workspace-up`]);
                    }
                }
            }

            // ---- timeline ----
            Group { title: "Timeline" }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                secondary: true
                text: "When each workspace moves. Drag a bar's ends or slide it; drag on the ruler to scrub the preview. The line in a bar is its curve."
            }
            SwitchTimeline {
                Layout.fillWidth: true
                anim: ap.a
                progress: prog.p
                selected: ap.track
                onPicked: tr => ap.track = tr
                onScrubbed: v => { prog.playing = false; prog.hold = 0; prog.p = v; }
                onTrackEdited: (tr, s, e) => {
                    const n = ap.copy(ap.a);
                    n[tr] = Object.assign({}, n[tr], { start: Math.round(s * 1000) / 1000, end: Math.round(e * 1000) / 1000 });
                    ap.edited = n;
                    commit.restart();
                }
            }
            AnimSlider { title: "Length"; value: ap.a["duration-ms"] ?? 350; from: 100; to: 1500; min: 50; max: 5000; decimals: 0; suffix: "ms"
                         onEdited: v => ap.setTop("duration-ms", v) }

            // ---- presets ----
            Group { title: "Start from" }
            Flow {
                Layout.fillWidth: true
                spacing: 8
                Repeater {
                    model: ap.presets
                    Chip {
                        required property var modelData
                        icon: modelData[1]
                        text: modelData[0]
                        onClicked: ap.applyPreset(modelData)
                    }
                }
            }

            // ---- one workspace ----
            Group { title: "Each workspace" }
            Row {
                spacing: 8
                Chip { text: "Leaving"; icon: "logout"; selected: ap.track === "outgoing"; onClicked: ap.track = "outgoing" }
                Chip { text: "Arriving"; icon: "login"; selected: ap.track === "incoming"; onClicked: ap.track = "incoming" }
            }
            Card {
                title: "Curve"
                subtitle: "How it speeds up and slows down over its bar"
                implicitHeight: curveFlow.implicitHeight + 28
                Flow {
                    id: curveFlow
                    width: 330
                    spacing: 6
                    Repeater {
                        model: Curves.names
                        Chip {
                            required property var modelData
                            text: modelData[1]
                            implicitHeight: 32
                            selected: (ap.t.curve ?? "ease-out-cubic") === modelData[0]
                            onClicked: ap.setTrack(ap.track, "curve", modelData[0])
                        }
                    }
                }
            }
            SwitchRow {
                title: "Draw on top"
                subtitle: "Over the other workspace where they overlap"
                checked: ap.t["on-top"] ?? (ap.track === "incoming")
                onToggled: ap.setTrack(ap.track, "on-top", !checked)
            }
            Label { Layout.fillWidth: true; secondary: true; wrapMode: Text.Wrap
                    text: "Each row goes from its first value to its second over the bar. Moves are in screens, written for going down (going up mirrors them)." }
            PairRow { page: ap; k: "move-y"; title: "Move up / down"; from: -1.5; to: 1.5; percent: true; note: "of the screen's height, + is down" }
            PairRow { page: ap; k: "move-x"; title: "Move sideways"; from: -1.5; to: 1.5; percent: true; note: "of the screen's width, + is right" }
            PairRow { page: ap; k: "scale"; title: "Size"; from: 0; to: 2; percent: true; def: 1 }
            PairRow { page: ap; k: "scale-y"; title: "Height"; from: 0; to: 2; percent: true; def: 1; note: "squeeze or stretch, on top of size" }
            PairRow { page: ap; k: "scale-x"; title: "Width"; from: 0; to: 2; percent: true; def: 1; note: "squeeze or stretch, on top of size" }
            PairRow { page: ap; k: "opacity"; title: "Opacity"; from: 0; to: 1; percent: true; def: 1 }
            PairRow { page: ap; k: "corner-radius"; title: "Rounded corners"; from: 0; to: 80; suffix: " px" }
            PairRow { page: ap; k: "tilt-x"; title: "Tilt"; from: -90; to: 90; suffix: "°"; note: "+ leans the top edge away" }
            PairRow { page: ap; k: "tilt-y"; title: "Turn"; from: -90; to: 90; suffix: "°"; note: "+ turns the right edge away" }
            PairRow { page: ap; k: "crop-top"; title: "Cut off top"; from: 0; to: 1; percent: true }
            PairRow { page: ap; k: "crop-bottom"; title: "Cut off bottom"; from: 0; to: 1; percent: true }
            PairRow { page: ap; k: "crop-left"; title: "Cut off left"; from: 0; to: 1; percent: true }
            PairRow { page: ap; k: "crop-right"; title: "Cut off right"; from: 0; to: 1; percent: true }

            Group { title: "Both" }
            AnimSlider { title: "Tilt depth"; note: "how strong tilts and turns look: lower is more dramatic"
                         value: ap.a.perspective ?? 1.5; from: 0.5; to: 5; decimals: 1; suffix: "×"
                         onEdited: v => ap.setTop("perspective", v) }
            SwitchRow {
                title: "Mirror when going up"
                subtitle: "Off: going up plays exactly the same as going down"
                checked: ap.a["flip-going-up"] ?? true
                onToggled: ap.setTop("flip-going-up", !checked)
            }
            ButtonRow {
                title: "Reset"
                subtitle: Settings.values["animation.custom"] || ap.edited ? "Back to the one in niri/config.kdl (one after another)" : "Using the one in niri/config.kdl"
                button: "Reset"
                onClicked: {
                    commit.stop();
                    ap.edited = null;
                    Settings.set(ap.key, null);
                    resetReload.restart();
                }
            }
            Timer { id: resetReload; interval: 600; onTriggered: Settings.refresh() }

            // ---- overview ----
            // Edits show at once; they go to niri when you pause (like above).
            property var ovEdits: ({})
            function ov(k) { return ovEdits[k] ?? Settings.values[k]; }
            function setOv(k, v) { const n = Object.assign({}, ovEdits); n[k] = v; ovEdits = n; ovCommit.restart(); }
            readonly property var ovAnim: ov("animation.overview") ?? ({})
            function setOvAnim(k, v) { setOv("animation.overview", Object.assign({}, ovAnim, { [k]: v })); }
            Timer {
                id: ovCommit
                interval: 350
                onTriggered: {
                    const e = ap.ovEdits;
                    for (const k in e) Settings.set(k, e[k]);
                    ap.ovEdits = {};
                }
            }

            Header { title: "Overview"; Layout.topMargin: 24 }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                secondary: true
                text: "Super+Tab: every workspace zoomed out."
            }
            AnimSlider { title: "Workspace size"; note: "how far it zooms out"; value: ap.ov("overview.zoom") ?? 0.5
                         from: 0.1; to: 0.75; percent: true; decimals: 2; onEdited: v => ap.setOv("overview.zoom", v) }
            AnimSlider { title: "Space between workspaces"; note: "of the screen's height; also the gap while switching"
                         value: ap.ov("overview.workspace-gap") ?? 0.1; from: 0; to: 0.5; max: 1; percent: true; decimals: 2
                         onEdited: v => ap.setOv("overview.workspace-gap", v) }
            SwitchRow {
                title: "Shadow under workspaces"
                checked: ap.ov("overview.shadow") ?? true
                onToggled: ap.setOv("overview.shadow", !checked)
            }
            Group { title: "Opening and closing" }
            Row {
                spacing: 8
                Chip { text: "Spring"; icon: "waves"; selected: (ap.ovAnim.kind ?? "spring") === "spring"; onClicked: ap.setOvAnim("kind", "spring") }
                Chip { text: "Timed"; icon: "timer"; selected: ap.ovAnim.kind === "easing"; onClicked: ap.setOvAnim("kind", "easing") }
            }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                secondary: true
                text: (ap.ovAnim.kind ?? "spring") === "spring"
                    ? "A spring follows your touchpad swipe smoothly and can bounce. niri's default: no bounce, stiffness 800."
                    : "A fixed length and curve, like the workspace switch."
            }
            AnimSlider { visible: (ap.ovAnim.kind ?? "spring") === "spring"; title: "Bounce"; note: "100% = none (lower bounces more)"
                         value: ap.ovAnim["damping-ratio"] ?? 1; from: 0.1; to: 1; max: 2; percent: true; decimals: 2
                         onEdited: v => ap.setOvAnim("damping-ratio", v) }
            AnimSlider { visible: (ap.ovAnim.kind ?? "spring") === "spring"; title: "Stiffness"; note: "higher is faster"
                         value: ap.ovAnim.stiffness ?? 800; from: 100; to: 2000; min: 10; max: 10000; decimals: 0
                         onEdited: v => ap.setOvAnim("stiffness", v) }
            AnimSlider { visible: ap.ovAnim.kind === "easing"; title: "Length"
                         value: ap.ovAnim["duration-ms"] ?? 300; from: 100; to: 1500; min: 50; max: 5000; decimals: 0; suffix: "ms"
                         onEdited: v => ap.setOvAnim("duration-ms", v) }
            Card {
                visible: ap.ovAnim.kind === "easing"
                title: "Curve"
                implicitHeight: ovCurveFlow.implicitHeight + 28
                Flow {
                    id: ovCurveFlow
                    width: 330
                    spacing: 6
                    Repeater {
                        model: Curves.names
                        Chip {
                            required property var modelData
                            text: modelData[1]
                            implicitHeight: 32
                            selected: (ap.ovAnim.curve ?? "ease-out-cubic") === modelData[0]
                            onClicked: ap.setOvAnim("curve", modelData[0])
                        }
                    }
                }
            }
            ButtonRow {
                title: "Reset overview"
                subtitle: "niri's defaults"
                button: "Reset"
                onClicked: {
                    ovCommit.stop();
                    ap.ovEdits = {};
                    Settings.set("overview.reset", true);   // all of them, in one go
                    resetReload.restart();
                }
            }

        }
    }

    Component {
        id: glassPage
        ColumnLayout {
            id: gp
            spacing: 14
            // Which material the sliders edit.
            property string editing: "light"
            readonly property var m: Materials.of(editing)
            Header { title: "Glass" }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                secondary: true
                text: "Every blurred surface uses one of three glass materials. Light is bright and colorful, like the launcher's search bar; dark is calmer and easier to read over anything, like its results; background is the wide soft blur behind a panel, like the control center's. Changes show up live everywhere. The preview runs niri's own blur inside this window; drag its cards around."
            }
            // Preview: both materials over a test background (drag the cards).
            // Sticky: it stays at the top of the view while the sliders
            // below scroll past (drawn over them).
            Item {
                id: stickyStage
                Layout.fillWidth: true
                implicitHeight: stagePreview.implicitHeight
                z: 10
                readonly property real stick: Math.max(0, flick.contentY - (content.y + y) + 12)
                GlassStage {
                    id: stagePreview
                    width: parent.width
                    transform: Translate { y: stickyStage.stick }
                }
            }
            Row {
                spacing: 8
                Repeater {
                    model: Materials.names
                    Chip {
                        required property var modelData
                        icon: modelData[2]
                        text: modelData[1] + " glass"
                        selected: gp.editing === modelData[0]
                        onClicked: gp.editing = modelData[0]
                    }
                }
            }

            Group { title: "Blur" }
            MatSliderRow { mat: gp.editing; key: "radius"; title: "Blur radius"; from: 4; to: 80; decimals: 0; suffix: " px" }
            MatSliderRow { mat: gp.editing; key: "saturation"; title: "Color boost"; subtitleNote: "1× = as is"; from: 0.5; to: 2.5; decimals: 2; suffix: "×" }
            MatSliderRow { mat: gp.editing; key: "maxBrightness"; title: "Brightness cap"; subtitleNote: "tones down bright backgrounds, so text stays readable"
                           from: 0.2; to: 1; percent: true; offAt: 1 }
            MatSliderRow { mat: gp.editing; key: "minBrightness"; title: "Brightness floor"; subtitleNote: "lifts dark backgrounds"
                           from: 0; to: 0.6; percent: true; offAt: 0 }
            MatSliderRow { mat: gp.editing; key: "noise"; title: "Grain"; subtitleNote: "a little hides banding"; from: 0; to: 0.1; decimals: 3; offAt: 0 }

            Group { title: "Tint" }
            Card {
                title: "Tint color"
                Row {
                    spacing: 6
                    Repeater {
                        model: Materials.tints
                        Chip {
                            required property var modelData
                            text: modelData[1]
                            selected: gp.m.tint === modelData[0]
                            onClicked: Materials.set(gp.editing, "tint", modelData[0])
                        }
                    }
                }
            }
            MatSliderRow { mat: gp.editing; key: "tintOpacity"; title: "Tint strength"; from: 0; to: 1; percent: true; offAt: 0 }
            MatSliderRow { mat: gp.editing; key: "outline"; title: "Outline"; from: 0; to: 1; percent: true; offAt: 0 }

            Group { title: "Rim light" }
            MatSliderRow { mat: gp.editing; key: "rimWidth"; title: "Rim width"; from: 0; to: 3; decimals: 1; suffix: " px"; offAt: 0 }
            MatSliderRow { mat: gp.editing; key: "rimTop"; title: "Top edge"; from: 0; to: 1; percent: true }
            MatSliderRow { mat: gp.editing; key: "rimBottom"; title: "Bottom edge"; from: 0; to: 1; percent: true }
            MatSliderRow { mat: gp.editing; key: "sheen"; title: "Sheen"; subtitleNote: "a white wash down from the top"; from: 0; to: 0.4; percent: true; offAt: 0 }
            ButtonRow {
                title: "Reset " + gp.editing + " glass"
                subtitle: "Back to the built-in values"
                button: "Reset"
                onClicked: Materials.reset(gp.editing)
            }

            Group { title: "Bar" }
            SwitchRow {
                title: "Glass bar pills"
                subtitle: "Blur behind the bar's pills, tinted by its glass (Bar pills, below); off makes them solid"
                checked: Materials.barGlass
                onToggled: Materials.setBarGlass(!Materials.barGlass)
            }

            Group { title: "Launcher" }
            SwitchRow {
                title: "Darken on light backgrounds"
                subtitle: "A grey film over the search bar when what's behind it is mostly light, so white text stays readable"
                checked: Materials.lightFilm
                onToggled: Materials.setLightFilm(!Materials.lightFilm)
            }

            Group { title: "Used by" }
            Repeater {
                model: Materials.surfaceNames
                Card {
                    id: usedRow
                    required property var modelData
                    title: modelData[1]
                    Row {
                        spacing: 6
                        // Rim light on this surface (its material's rim, if it has one).
                        Chip {
                            visible: modelData[2]
                            icon: "rounded_corner"
                            text: "Rim"
                            selected: Materials.rimOn(modelData[0])
                            onClicked: Materials.setRim(modelData[0], !Materials.rimOn(modelData[0]))
                        }
                        Item { width: 10; height: 1; visible: modelData[2] }
                        Repeater {
                            model: Materials.names
                            Chip {
                                required property var modelData
                                text: modelData[1]
                                selected: Materials.surfaces[usedRow.modelData[0]] === modelData[0]
                                onClicked: Materials.setSurface(usedRow.modelData[0], modelData[0])
                            }
                        }
                    }
                }
            }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                secondary: true
                text: "Apps draw their own background, so the terminal, Firefox and this window only take the blur half of their material (radius, color boost, brightness, grain)."
            }

            Group { title: "Terminal" }
            Card {
                title: "Terminal opacity"
                Row {
                spacing: 10
                NumberField {
                    anchors.verticalCenter: parent.verticalCenter
                    value: Materials.terminalOpacity; percent: true; min: 0.3; max: 1
                    onEdited: v => Materials.set("", "terminalOpacity", v)
                }
                Slider {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 220
                    icon: "terminal"
                    step: 0.02
                    value: (Materials.terminalOpacity - 0.3) / 0.7
                    onMoved: v => Materials.set("", "terminalOpacity", Math.round((0.3 + v * 0.7) * 100) / 100)
                }
                }
            }
        }
    }

    Component {
        id: inputPage
        ColumnLayout {
            spacing: 14
            Header { title: "Mouse & touchpad" }
            Group { title: "Touchpad" }
            SwitchRow { title: "Tap to click"; key: "touchpad.tap" }
            SwitchRow { title: "Tap and drag"; subtitle: "Double-tap and hold to drag"; key: "touchpad.drag" }
            SwitchRow { title: "Natural scrolling"; subtitle: "Content follows your fingers"; key: "touchpad.natural-scroll" }
            SwitchRow { title: "Disable while typing"; key: "touchpad.dwt" }
            SliderRow { title: "Pointer speed"; key: "touchpad.accel-speed"; from: -1; to: 1; decimals: 2 }
            SliderRow { title: "Scroll speed"; key: "touchpad.scroll-factor"; from: 0.1; to: 3; decimals: 1; suffix: "×" }
            Group { title: "Mouse" }
            SwitchRow { title: "Natural scrolling"; key: "mouse.natural-scroll" }
            SwitchRow {
                title: "Pointer acceleration"
                subtitle: "Off: the pointer moves exactly as far as the mouse"
                checked: Settings.values["mouse.accel-profile"] === "adaptive"
                onToggled: Settings.set("mouse.accel-profile", checked ? "flat" : "adaptive")
            }
            SliderRow { title: "Pointer speed"; key: "mouse.accel-speed"; from: -1; to: 1; decimals: 2 }
            SliderRow { title: "Scroll speed"; key: "mouse.scroll-factor"; from: 0.1; to: 3; decimals: 1; suffix: "×" }
        }
    }

    Component {
        id: keyboardPage
        ColumnLayout {
            spacing: 14
            Header { title: "Keyboard" }
            Group { title: "Key repeat" }
            SliderRow { title: "Delay before repeating"; key: "keyboard.repeat-delay"; from: 150; to: 1000; decimals: 0; suffix: " ms" }
            SliderRow { title: "Repeat rate"; key: "keyboard.repeat-rate"; from: 5; to: 60; decimals: 0; suffix: " /s" }
            Group { title: "Try your keys" }
            KeyTester { Layout.fillWidth: true }
            Group { title: "Shortcuts" }
            ButtonRow {
                title: "Keyboard shortcuts"
                subtitle: "Every system shortcut, with a keyboard map (Super+/)"
                button: "Show"
                onClicked: Shortcuts.show()
            }
            ButtonRow {
                title: "Change shortcuts"
                subtitle: "niri/binds.kdl; changes apply as soon as you save"
                button: "Edit"
                onClicked: Ui.launch(["code", Quickshell.env("HOME") + "/dotfiles", Quickshell.env("HOME") + "/dotfiles/niri/binds.kdl"])
            }
        }
    }

    Component {
        id: powerPage
        ColumnLayout {
            spacing: 14
            Header { title: "Power" }
            Group { title: "Power mode" }
            Row {
                spacing: 8
                Repeater {
                    model: [[PowerProfile.PowerSaver, "energy_savings_leaf", "Saver"], [PowerProfile.Balanced, "balance", "Balanced"],
                            [PowerProfile.Performance, "bolt", "Turbo"]]
                        .filter(m => m[0] !== PowerProfile.Performance || PowerProfiles.hasPerformanceProfile)
                    delegate: Chip {
                        required property var modelData
                        icon: modelData[1]
                        text: modelData[2]
                        selected: PowerProfiles.profile === modelData[0]
                        onClicked: PowerProfiles.profile = modelData[0]
                    }
                }
            }
            Label {
                secondary: true
                text: "Switches by itself when you plug in or unplug, unless you pick one here."
            }
            Group { title: "When idle" }
            ChoiceRow {
                title: "Lock the screen after"
                options: [1, 2, 5, 10, 15, 30, 60, 0].map(m => ({ id: m, name: win.minutes(m) }))
                current: Settings.values["idle.lock"] ?? 10
                onPicked: id => Settings.set("idle.lock", id)
            }
            ChoiceRow {
                title: "Turn off screens after"
                options: [1, 2, 5, 10, 15, 30, 60, 0].map(m => ({ id: m, name: win.minutes(m) }))
                current: Settings.values["idle.screen-off"] ?? 15
                onPicked: id => Settings.set("idle.screen-off", id)
            }
            Group { title: "Session" }
            Flow {
                Layout.fillWidth: true
                spacing: 8
                Repeater {
                    model: [["lock", "Lock", ["sh", "-c", "~/.config/niri/scripts/lock.sh"]],
                            ["bedtime", "Sleep", ["systemctl", "suspend"]],
                            ["logout", "Log out", ["niri", "msg", "action", "quit"]],
                            ["restart_alt", "Restart", ["systemctl", "reboot"]],
                            ["power_settings_new", "Shut down", ["systemctl", "poweroff"]]]
                    delegate: Chip {
                        required property var modelData
                        icon: modelData[0]
                        text: modelData[1]
                        onClicked: { Settings.hide(); Quickshell.execDetached(modelData[2]); }
                    }
                }
            }
        }
    }
    function minutes(m) { return m === 0 ? "Never" : m === 60 ? "1 hour" : m + (m === 1 ? " minute" : " minutes"); }

    Component {
        id: appsPage
        ColumnLayout {
            spacing: 14
            Header { title: "Default apps" }
            Repeater {
                model: [["browser", "Web browser"], ["files", "Folders"], ["images", "Images"], ["pdf", "PDFs"],
                        ["text", "Text files"], ["video", "Video"], ["music", "Music"], ["email", "Email"]]
                delegate: ChoiceRow {
                    required property var modelData
                    readonly property var d: Settings.defaults[modelData[0]] ?? { current: "", options: [] }
                    Layout.fillWidth: true
                    title: modelData[1]
                    options: d.options
                    current: d.current
                    emptyText: "No app installed for this"
                    onPicked: id => Settings.setDefault(modelData[0], id)
                }
            }
        }
    }

    Component {
        id: fontsPage
        ColumnLayout {
            spacing: 14
            Header { title: "Fonts" }
            Label { Layout.fillWidth: true; secondary: true; wrapMode: Text.Wrap
                    text: "For apps (GTK and KDE). Apps pick up a new font when they restart. The shell keeps its own font (Inter)." }
            Group { title: "Interface" }
            ChoiceRow {
                title: "Font"
                searchable: true
                options: (Settings.fonts.families ?? []).map(f => ({ id: f, name: f }))
                current: Settings.fonts.ui ?? ""
                onPicked: id => Settings.setFont("ui", id, Settings.fonts.uiSize ?? 10)
            }
            StepRow {
                title: "Size"
                value: Settings.fonts.uiSize ?? 10
                onChanged: v => Settings.setFont("ui", Settings.fonts.ui, v)
            }
            Group { title: "Monospace (terminals, code)" }
            ChoiceRow {
                title: "Font"
                searchable: true
                options: (Settings.fonts.monoFamilies ?? []).map(f => ({ id: f, name: f }))
                current: Settings.fonts.mono ?? ""
                onPicked: id => Settings.setFont("mono", id, Settings.fonts.monoSize ?? 10)
            }
            StepRow {
                title: "Size"
                value: Settings.fonts.monoSize ?? 10
                onChanged: v => Settings.setFont("mono", Settings.fonts.mono, v)
            }
        }
    }

    Component {
        id: timePage
        ColumnLayout {
            id: tp
            spacing: 14
            readonly property var t: Settings.time
            readonly property var st: t.state ?? {}
            readonly property bool auto: Settings.values["time.auto-timezone"] ?? true
            readonly property bool setUp: (t.ruleInstalled ?? false) && (t.geoclueAllowed ?? false) && (t.cityList ?? false)
            SystemClock { id: tpClock; precision: SystemClock.Minutes }
            Header { title: "Date & time" }
            InfoRow {
                title: Qt.formatDateTime(tpClock.date, "HH:mm")
                subtitle: Qt.formatDateTime(tpClock.date, "dddd, MMMM d")
                value: (tp.t.zone ?? "").replace(/_/g, " ")
            }
            Group { title: "Time zone" }
            SwitchRow {
                title: "Set time zone automatically"
                subtitle: !tp.auto ? "Off: the one picked below stays"
                    : !tp.setUp ? "Needs a one-time setup, see below"
                    : !tp.st.checked ? "Checks when you connect to a network"
                    : tp.st.ok ? "Near " + tp.st.city + ", from " + (tp.st.source === "wifi" ? "nearby Wi-Fi" : "your IP address")
                    : tp.st.note
                key: "time.auto-timezone"
            }
            ChoiceRow {
                title: "Time zone"
                searchable: true
                options: tp.t.zones ?? []
                current: tp.t.current ?? ""
                emptyText: "Loading…"
                onPicked: id => Settings.setZone(id)
            }
            Label {
                Layout.fillWidth: true
                secondary: true
                wrapMode: Text.Wrap
                text: "Search by city or country. Places that keep the same clock all year are one entry. " +
                      "With a VPN on, only a Wi-Fi match moves the time zone (the VPN makes your IP address look like it's elsewhere)."
            }
            Card {
                visible: !tp.setUp
                title: "One-time setup"
                subtitle: "So the time zone can change without a password, the location service answers, and places map to their city's time zone. In a terminal:\n" +
                          "sudo dnf upgrade --refresh && sudo dnf install libgweather4 && " +
                          "sudo install -m644 ~/dotfiles/system/polkit/50-timezone.rules /etc/polkit-1/rules.d/ && " +
                          "sudo install -Dm644 ~/dotfiles/system/geoclue/90-auto-timezone.conf /etc/geoclue/conf.d/90-auto-timezone.conf"
            }
        }
    }

    Component {
        id: aboutPage
        ColumnLayout {
            spacing: 14
            readonly property var a: Settings.about
            Header { title: "About" }
            InfoRow { title: "Device"; value: a.model ?? "" }
            InfoRow { title: "Name"; value: a.hostname ?? "" }
            InfoRow { title: "System"; value: a.os ?? "" }
            InfoRow { title: "Kernel"; value: a.kernel ?? "" }
            InfoRow { title: "Processor"; value: a.cpu ?? "" }
            InfoRow { title: "Graphics"; value: a.gpu ?? "" }
            InfoRow { title: "Memory"; value: a.memoryGb ? a.memoryGb + " GB" : "" }
            InfoRow { title: "Storage"; value: a.diskTotalGb ? `${a.diskFreeGb} GB free of ${a.diskTotalGb} GB` : "" }
            InfoRow { title: "Compositor"; value: a.niri ?? "" }
            InfoRow { title: "Shell"; value: a.quickshell ?? "" }
            InfoRow { title: "Up for"; value: a.uptimeH !== undefined ? a.uptimeH + " hours" : "" }
            Group { title: "More" }
            ButtonRow {
                title: "More settings"
                subtitle: "KDE System Settings: users, printers, date & time, everything else"
                button: "Open"
                onClicked: Ui.launch(["systemsettings"])
            }
        }
    }

    // ---------- row types ----------
    // A slider for one number (value shown in the subtitle).
    component AnimSlider: Card {
        id: asl
        property real value
        property real from: 0
        property real to: 1
        property int decimals: 0
        property string suffix: ""
        property string note: ""
        property real min: from
        property real max: to
        property bool percent: false
        signal edited(real v)
        subtitle: note
        Row {
            spacing: 10
            NumberField {
                anchors.verticalCenter: parent.verticalCenter
                value: asl.value; decimals: asl.decimals; percent: asl.percent; suffix: asl.suffix; min: asl.min; max: asl.max
                onEdited: v => asl.edited(v)
            }
            Slider {
                anchors.verticalCenter: parent.verticalCenter
                width: 220
                icon: "tune"
                step: 0.02
                value: (asl.value - asl.from) / (asl.to - asl.from)
                onMoved: v => { const k = Math.pow(10, asl.decimals); asl.edited(Math.round((asl.from + v * (asl.to - asl.from)) * k) / k); }
            }
        }
    }
    // From and to of one property of the selected workspace.
    component PairRow: Card {
        id: pr
        property var page
        property string k
        property real from: 0
        property real to: 1
        property bool percent: false
        property string suffix: ""
        property string note: ""
        property real def: 0
        readonly property var pair: pr.page.t[k] ?? [def, def]
        function fmt(v) { return percent ? Math.round(v * 100) + "%" : Math.round(v) + suffix; }
        subtitle: note
        implicitHeight: pairCol.implicitHeight + 24
        Column {
            id: pairCol
            spacing: 6
            Repeater {
                model: 2
                Row {
                    required property int index
                    spacing: 8
                    Label { anchors.verticalCenter: parent.verticalCenter; width: 34; text: index === 0 ? "From" : "To"; secondary: true; font.pixelSize: 12 }
                    NumberField {
                        anchors.verticalCenter: parent.verticalCenter
                        value: pr.pair[index]; percent: pr.percent; suffix: pr.suffix
                        min: pr.percent ? -10 : -1000; max: pr.percent ? 10 : 1000
                        onEdited: v => pr.page.setPair(pr.k, index, v)
                    }
                    Slider {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 180
                        icon: index === 0 ? "first_page" : "last_page"
                        step: 0.02
                        value: (pr.pair[index] - pr.from) / (pr.to - pr.from)
                        onMoved: v => {
                            let x = pr.from + v * (pr.to - pr.from);
                            x = pr.percent ? Math.round(x * 100) / 100 : Math.round(x);
                            if (Math.abs(x - pr.def) < (pr.percent ? 0.03 : 2)) x = pr.def;   // easy to hit "none"
                            pr.page.setPair(pr.k, index, x);
                        }
                    }
                }
            }
        }
    }

    component Header: Label {
        property string title
        Layout.fillWidth: true
        Layout.bottomMargin: 4
        text: title
        font.pixelSize: 24
        font.weight: Font.DemiBold
    }

    component Group: Label {
        property string title
        Layout.fillWidth: true
        Layout.topMargin: 10
        text: title
        font.pixelSize: 13
        font.weight: Font.DemiBold
        color: Colors.primary
    }

    // A card with a title (and subtitle) on the left and `control` on the right.
    component Card: Rectangle {
        id: card
        property string title
        property string subtitle: ""
        property bool clickable: false     // the whole card is a button (cardClicked)
        signal cardClicked()
        default property alias control: slot.data
        Layout.fillWidth: true
        implicitHeight: Math.max(56, texts.implicitHeight + 24)
        radius: 16
        color: Qt.alpha(Colors.surfaceText, cardMouse.containsMouse ? 0.12 : 0.08)   // the control center pages' card wash (controlcenter/Tile.qml)
        MouseArea {
            id: cardMouse
            anchors.fill: parent
            enabled: card.clickable
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: card.cardClicked()
        }
        Column {
            id: texts
            anchors.left: parent.left
            anchors.leftMargin: 18
            anchors.right: slot.left
            anchors.rightMargin: 16
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2
            Label { width: parent.width; text: card.title; font.pixelSize: 14 }
            Label { width: parent.width; text: card.subtitle; secondary: true; visible: text !== ""; wrapMode: Text.Wrap; elide: Text.ElideNone }
        }
        Item {
            id: slot
            anchors.right: parent.right
            anchors.rightMargin: 18
            anchors.verticalCenter: parent.verticalCenter
            width: childrenRect.width
            height: childrenRect.height
        }
    }

    component SwitchRow: Card {
        id: sr
        property string key: ""
        property bool checked: key ? !!Settings.values[key] : false
        signal toggled()
        onToggled: if (key) Settings.set(key, !checked)
        clickable: true
        onCardClicked: toggled()
        Switch { checked: sr.checked; onActivated: sr.toggled() }
    }

    component SliderRow: Card {
        id: sl
        property string key
        property real from: 0
        property real to: 1
        property int decimals: 1
        property string suffix: ""
        readonly property real val: Settings.values[key] ?? from
        Row {
            spacing: 10
            NumberField {
                anchors.verticalCenter: parent.verticalCenter
                value: sl.val; decimals: sl.decimals; suffix: sl.suffix; min: sl.from; max: sl.to
                onEdited: v => Settings.set(sl.key, v)
            }
            Slider {
                anchors.verticalCenter: parent.verticalCenter
                width: 220
                icon: "tune"
                step: 0.02
                value: (sl.val - sl.from) / (sl.to - sl.from)
                onMoved: v => {
                    const x = sl.from + v * (sl.to - sl.from);
                    const k = Math.pow(10, sl.decimals);
                    Settings.set(sl.key, sl.decimals === 0 ? Math.round(x) : Math.round(x * k) / k);
                }
            }
        }
    }

    // A slider for one value of a glass material (Settings > Glass).
    component MatSliderRow: Card {
        id: ms
        property string mat
        property string key
        property real from: 0
        property real to: 1
        property int decimals: 1
        property string suffix: ""
        property bool percent: false
        property real offAt: NaN           // this value reads "Off"
        property string subtitleNote: ""
        readonly property real val: Materials.of(mat)[key] ?? from
        subtitle: [val === offAt ? "Off" : "", subtitleNote].filter(x => x).join(" · ")
        Row {
            spacing: 10
            NumberField {
                anchors.verticalCenter: parent.verticalCenter
                value: ms.val; decimals: ms.decimals; percent: ms.percent; suffix: ms.suffix; min: ms.from; max: ms.to
                onEdited: v => Materials.set(ms.mat, ms.key, v)
            }
            Slider {
                anchors.verticalCenter: parent.verticalCenter
                width: 220
                icon: "tune"
                step: 0.02
                value: (ms.val - ms.from) / (ms.to - ms.from)
                onMoved: v => {
                    const x = ms.from + v * (ms.to - ms.from);
                    const k = ms.percent ? 100 : Math.pow(10, ms.decimals);
                    Materials.set(ms.mat, ms.key, ms.decimals === 0 && !ms.percent ? Math.round(x) : Math.round(x * k) / k);
                }
            }
        }
    }
    component ButtonRow: Card {
        id: br
        property string button
        signal clicked()
        PillButton { text: br.button; onClicked: br.clicked() }
    }

    component InfoRow: Card {
        id: ir
        property string value
        visible: value !== ""
        Label {
            width: Math.min(implicitWidth, 420)
            horizontalAlignment: Text.AlignRight
            text: ir.value
            secondary: true
            font.pixelSize: 13
        }
    }

    // A number with − and + buttons (font sizes).
    component StepRow: Card {
        id: st
        property real value
        signal changed(real v)
        Row {
            spacing: 8
            PillButton { text: "−"; onClicked: st.changed(Math.max(6, st.value - 1)) }
            Label { anchors.verticalCenter: parent.verticalCenter; width: 36; horizontalAlignment: Text.AlignHCenter
                    text: st.value; font.pixelSize: 14; font.features: { "tnum": 1 } }
            PillButton { text: "+"; onClicked: st.changed(Math.min(32, st.value + 1)) }
        }
    }

    // Pick one of `options` ([{id, name, icon?}]): the current one on the
    // right; click to open the list under it (with a search box if
    // `searchable`).
    component ChoiceRow: ColumnLayout {
        id: cr
        property string title
        property var options: []
        property var current
        property bool searchable: false
        property string emptyText: "Nothing to choose"
        property bool expanded: false
        property string filter: ""
        signal picked(var id)
        readonly property var currentOption: options.find(o => o.id === current)
        Layout.fillWidth: true
        spacing: 4

        Card {
            title: cr.title
            clickable: cr.options.length > 0
            onCardClicked: { cr.expanded = !cr.expanded; cr.filter = ""; }
            Row {
                spacing: 8
                IconImage {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !!cr.currentOption?.icon
                    implicitSize: 20
                    source: cr.currentOption?.icon ? Quickshell.iconPath(cr.currentOption.icon, true) : ""
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: cr.currentOption?.name ?? (cr.options.length ? (cr.current === "" ? "None" : String(cr.current)) : cr.emptyText)
                    secondary: true
                    font.pixelSize: 13
                }
                MaterialIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: cr.options.length > 0
                    icon: cr.expanded ? "expand_less" : "expand_more"
                    size: 20
                    color: Colors.fixed.surfaceVariantText
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            visible: cr.expanded
            implicitHeight: Math.min(list.contentHeight + (cr.searchable ? 52 : 8), 320)
            radius: 16
            color: Qt.alpha(Colors.surfaceText, 0.08)
            clip: true

            Rectangle {
                id: search
                visible: cr.searchable
                x: 8; y: 8
                width: parent.width - 16
                height: cr.searchable ? 36 : 0
                radius: 18
                color: Qt.alpha(Colors.surfaceText, 0.10)
                TextInput {
                    id: searchInput
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14
                    verticalAlignment: TextInput.AlignVCenter
                    color: Colors.fixed.surfaceText
                    font.family: Theme.font
                    font.pixelSize: 13
                    onTextChanged: cr.filter = text
                    Label { anchors.verticalCenter: parent.verticalCenter; visible: !searchInput.text; secondary: true; text: "Search" }
                }
            }
            ListView {
                id: list
                anchors.fill: parent
                anchors.topMargin: cr.searchable ? 48 : 4
                anchors.bottomMargin: 4
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                // An option's `search` (hidden words: countries, other cities)
                // matches too.
                model: cr.filter ? cr.options.filter(o => String(o.search ?? o.name).toLowerCase().includes(cr.filter.toLowerCase())
                                                       || String(o.name).toLowerCase().includes(cr.filter.toLowerCase())) : cr.options
                delegate: Rectangle {
                    id: opt
                    required property var modelData
                    readonly property bool sel: modelData.id === cr.current
                    width: ListView.view.width - 8
                    x: 4
                    height: 40
                    radius: 12
                    color: optMouse.containsMouse ? Qt.alpha(Colors.fixed.surfaceText, 0.08) : "transparent"
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        x: 14
                        spacing: 12
                        IconImage {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !!opt.modelData.icon
                            implicitSize: 20
                            source: opt.modelData.icon ? Quickshell.iconPath(opt.modelData.icon, true) : ""
                        }
                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: opt.modelData.name
                            font.pixelSize: 13
                            color: opt.sel ? Colors.primary : Colors.fixed.surfaceText
                        }
                    }
                    MaterialIcon {
                        anchors.right: parent.right
                        anchors.rightMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        visible: opt.sel
                        icon: "check"
                        size: 18
                        color: Colors.primary
                    }
                    MouseArea {
                        id: optMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { cr.picked(opt.modelData.id); cr.expanded = false; }
                    }
                }
            }
        }
    }

    component PillButton: Rectangle {
        id: pb
        property string text
        signal clicked()
        implicitWidth: Math.max(40, pbLabel.implicitWidth + 32)
        implicitHeight: 36
        radius: 18
        color: Colors.secondaryContainer
        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            color: Colors.secondaryContainerText
            opacity: pbMouse.pressed ? 0.16 : pbMouse.containsMouse ? 0.10 : 0
        }
        Label { id: pbLabel; anchors.centerIn: parent; text: pb.text; color: Colors.secondaryContainerText; font.pixelSize: 13 }
        MouseArea { id: pbMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: pb.clicked() }
    }

    component Chip: Rectangle {
        id: ch
        property string icon
        property string text
        property bool selected: false
        signal clicked()
        implicitWidth: chRow.implicitWidth + 32
        implicitHeight: 40
        radius: 20
        color: selected ? Colors.secondaryContainer : Qt.alpha(Colors.surfaceText, 0.08)
        Row {
            id: chRow
            anchors.centerIn: parent
            spacing: 8
            MaterialIcon { anchors.verticalCenter: parent.verticalCenter; visible: ch.icon !== ""; icon: ch.icon; size: 18; fill: ch.selected ? 1 : 0
                           color: ch.selected ? Colors.secondaryContainerText : Colors.fixed.surfaceVariantText }
            Label { anchors.verticalCenter: parent.verticalCenter; text: ch.text; font.pixelSize: 13
                    color: ch.selected ? Colors.secondaryContainerText : Colors.fixed.surfaceText }
        }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: ch.clicked() }
    }
}
