import Quickshell
import Quickshell.Widgets
import QtQuick
import "../components"
import "../services"

// This monitor's workspace tape (the focused one, or, while focus is on
// another monitor, the one showing here): one pill per tiled window, in tape order
// (column by column, top to bottom within a column). The focused window's
// pill shows its icon + app name ("Firefox", not the tab title); the
// others are circles with a dimmed icon. Click a pill to focus that window,
// middle-click to close it, right-click for its menu (fullscreen, float,
// move to another workspace / monitor, close, force quit).
// A floating focused window shows alone.
//
// The row is a ListModel kept in step with niri (diffed by window id), so
// everything animates: moving focus shrinks the old pill to a circle and
// grows the new one; a window that opens grows in from nothing, one that
// closes shrinks away, one that moves slides over (the row reflows as the
// widths animate). Switching workspace slides the whole row up/down, or
// crossfades when the content didn't move (e.g. another monitor).
Item {
    id: root

    readonly property var win: Niri.focusedWindow
    readonly property int maxTextWidth: 280
    readonly property int slideDur: 300
    readonly property int iconSize: 16

    property var curWs: null
    // Set while the row is rebuilt wholesale (startup, workspace switch):
    // cells made then appear at full size instead of growing in. Cleared
    // by a timer since the Repeater creates them a moment later.
    property bool bulk: true
    Timer { id: bulkEnd; interval: 120; running: true; onTriggered: root.bulk = false }

    // Shorter names for apps whose official one is a mouthful.
    readonly property var shortNames: ({
        "Visual Studio Code": "VS Code",
    })

    function appInfo(w) {
        const id = w.app_id ?? "";
        // Every shell window is org.quickshell (Qt has one app id per
        // process); the Settings app gets its own name and icon.
        if (id === "org.quickshell" && w.title === "Settings")
            return { wid: w.id, name: "Settings", icon: Qt.resolvedUrl("../assets/settings-app.svg").toString(), leaving: false };
        const entry = id ? DesktopEntries.heuristicLookup(id) : null;
        let name = entry?.name ?? "";
        name = shortNames[name] ?? name;
        if (!name && id) {
            const last = id.split(".").pop();
            name = last.charAt(0).toUpperCase() + last.slice(1);
        }
        return {
            wid: w.id,
            name: name || (w.title ?? ""),
            icon: Quickshell.iconPath(entry?.icon || id, "application-x-executable"),
            leaving: false
        };
    }

    // Tiled windows of a workspace in tape order.
    function tape(wsId) {
        const list = [];
        for (const k in Niri.windows) {
            const w = Niri.windows[k];
            const p = w.layout?.pos_in_scrolling_layout;
            if (w.workspace_id === wsId && p) list.push({ w, c: p[0], r: p[1] });
        }
        list.sort((a, b) => a.c - b.c || a.r - b.r);
        return list.map(x => x.w);
    }

    function indexOf(model, wid) {
        for (let i = 0; i < model.count; i++)
            if (model.get(i).wid === wid && !model.get(i).leaving) return i;
        return -1;
    }

    // Make `model` read `entries` with as few changes as possible: gone
    // windows are marked leaving (they shrink away, then get removed), new
    // ones inserted (they grow in), moved ones moved, renamed ones updated.
    function sync(model, entries) {
        const before = model === incomingModel && !bulk ? incoming.positions() : null;
        let moved = false;
        const want = new Set(entries.map(e => e.wid));
        for (let i = 0; i < model.count; i++) {
            const m = model.get(i);
            if (!m.leaving && !want.has(m.wid)) model.setProperty(i, "leaving", true);
        }
        let p = 0;
        for (const e of entries) {
            while (p < model.count && model.get(p).leaving) p++;
            const i = indexOf(model, e.wid);
            if (i < 0) {
                model.insert(p, e);
            } else {
                if (i !== p) { model.move(i, p, 1); moved = true; }
                if (model.get(p).name !== e.name) model.setProperty(p, "name", e.name);
                if (model.get(p).icon !== e.icon) model.setProperty(p, "icon", e.icon);
            }
            p++;
        }
        reaper.restart();
        if (moved && before) incoming.slideFrom(before);
    }

    // The focused workspace, for when no window has focus (an empty one).
    readonly property var focusedWsId: Niri.workspaces.find(x => x.is_focused)?.id ?? null
    onFocusedWsIdChanged: refresh()

    // Each bar shows its own monitor. While focus is on another monitor,
    // this one shows its active workspace, with that workspace's last
    // focused window as the wide pill.
    //
    // "Focused here" has to last a moment: when you switch workspace,
    // ws-sync.py switches the other monitor too, which in niri means
    // focusing that monitor for an instant and coming back. Taken at face
    // value, the other bar would flash this monitor's windows (niri still
    // reports the old focused window) and this one would rebuild its row
    // mid-switch and lose the slide. So focus elsewhere only counts once it
    // has stayed there for a bit; until then both bars show their own
    // monitor's active workspace, which is already right.
    readonly property string rawFocusOutput: Niri.workspaces.find(x => x.is_focused)?.output ?? ""
    // Not a binding (it would follow rawFocusOutput instantly): set once at
    // startup, then only by the settle timer.
    property string focusOutput: ""
    Component.onCompleted: { focusOutput = rawFocusOutput; refresh(); }
    onRawFocusOutputChanged: {
        if (rawFocusOutput === focusOutput) { focusSettle.stop(); refresh(); }
        else focusSettle.restart();
    }
    Timer { id: focusSettle; interval: 150; onTriggered: { root.focusOutput = root.rawFocusOutput; root.refresh(); } }
    readonly property bool focusedHere: focusOutput === screenName && rawFocusOutput === screenName
    readonly property var ownWs: Niri.workspaces.find(x => x.output === screenName && x.is_active) ?? null
    onOwnWsChanged: refresh()

    function wsOutput(id) { return Niri.workspaces.find(x => x.id === id)?.output ?? ""; }

    function refresh() {
        // The focused window, if it really is on this monitor.
        const rawNow = Niri.workspaces.find(x => x.is_focused)?.output ?? "";
        const live = focusOutput === screenName && rawNow === screenName
            && (!win || wsOutput(win.workspace_id) === screenName);
        const w = live ? win : null;
        // Read niri's workspaces fresh here, not through the bindings above:
        // when several events land at once, refresh() can run before those
        // re-evaluate (ws-sync's focus bounce left focusedWsId pointing at
        // the other monitor for a moment, which swapped this row there and
        // back, cutting off the slide).
        const own = Niri.workspaces.find(x => x.output === screenName && x.is_active) ?? null;
        let wsId, entries;
        let focus = w ? w.id : null;   // the wide pill
        if (!live) {
            if (!own) return;
            wsId = own.id;
            focus = own.active_window_id ?? null;
            let list = tape(wsId);
            const active = focus !== null ? Niri.windows[focus] : null;
            if (active && !list.some(x => x.id === active.id)) list = [active];   // floating
            entries = list.map(appInfo);
        } else if (w) {
            wsId = w.workspace_id;
            let list = tape(wsId);
            if (!list.some(x => x.id === w.id)) list = [w];      // floating
            entries = list.map(appInfo);
        } else {
            // No focused window. Either a shell panel took the keyboard
            // (launcher, control center, popouts, renaming): the workspace
            // still has windows, so leave the row exactly as it is, focused
            // pill included; it picks up from there when focus comes back.
            // Or it's an empty workspace / the last window here closed. niri
            // may report the focus loss before the workspace switch, so give
            // it a moment before treating it as "this workspace emptied"
            // (the pills shrink away).
            // Focus is on this monitor, so the focused workspace is ours.
            wsId = own?.id ?? null;
            if (wsId === null) return;
            if (wsId === curWs) {
                if (Niri.windowCount(wsId) === 0) emptied.restart();
                return;
            }
            // Another workspace with nothing focused: the overview (moving
            // between workspaces there focuses no window), or an empty
            // workspace. Show its windows, its last active one as the wide pill.
            entries = tape(wsId).map(appInfo);
            focus = Niri.workspaces.find(x => x.id === wsId)?.active_window_id ?? null;
        }

        if (curWs !== null && wsId !== curWs) {
            // Another workspace: old row out, new one in (an empty
            // workspace's row is just empty, so the old one slides away).
            const ow = Niri.workspaces.find(x => x.id === curWs);
            const nw = Niri.workspaces.find(x => x.id === wsId);
            const dy = ow && nw && ow.output === nw.output && ow.idx !== nw.idx ? (nw.idx > ow.idx ? 1 : -1) : 0;
            swap.stop();
            // The focused window came along (Mod+Alt+Up/Down moves it to
            // the next workspace): its pill stays put on screen while the
            // old workspace's pills slide away and the new one's slide in
            // around it, then it glides sideways into its slot.
            const carried = w && incoming.focusId === w.id ? w.id : null;
            const carriedX = carried !== null ? incoming.xOf(carried) : null;
            root.bulk = true;
            bulkEnd.restart();
            outgoing.animate = false;
            outgoing.ghostId = carried;      // leaves a gap where it was
            incoming.pinId = carried;        // doesn't ride the vertical slide
            outgoing.focusId = incoming.focusId;
            outgoingModel.clear();
            for (let i = 0; i < incomingModel.count; i++) {
                const m = incomingModel.get(i);
                if (!m.leaving) outgoingModel.append({ wid: m.wid, name: m.name, icon: m.icon, leaving: false });
            }
            incoming.focusId = focus;   // before the cells exist, so none animates
            incomingModel.clear();
            for (const e of entries) incomingModel.append(e);
            if (carriedX !== null) {
                incoming.forceLayout();
                const nowX = incoming.xOf(carried);
                const c = incoming.cellOf(carried);
                if (c && nowX !== null && Math.abs(carriedX - nowX) > 1) c.slideFrom(carriedX - nowX);
            }
            swap.outY = -dy * Theme.pillHeight;
            swap.inY = dy * Theme.pillHeight;
            swap.slide = dy !== 0;
            swap.start();
        } else {
            sync(incomingModel, entries);
            incoming.focusId = focus;
        }
        curWs = wsId;
    }
    Timer {
        id: emptied
        interval: 60
        onTriggered: if (!root.win && Niri.windowCount(root.curWs) === 0) root.sync(incomingModel, [])
    }

    onWinChanged: refresh()
    Connections {
        target: Niri
        function onWindowsChanged() { root.refresh(); }
    }

    // Drops shrunk-away cells once their animation is over.
    Timer {
        id: reaper
        interval: root.slideDur + 50
        onTriggered: {
            for (let i = incomingModel.count - 1; i >= 0; i--)
                if (incomingModel.get(i).leaving) incomingModel.remove(i);
        }
    }

    ListModel { id: incomingModel }
    ListModel { id: outgoingModel }

    // While the launcher is open on this monitor, the pills crossfade into
    // a "Search" pill, as if the launcher were the focused window.
    property string screenName: ""
    readonly property bool searching: Launcher.open && Launcher.output === screenName
    // Something in the row is still moving (the bar keeps its blur areas
    // following the pills until it stops: Bar.qml).
    readonly property bool moving: swap.running || reaper.running || bulkEnd.running

    visible: (focusedHere && win !== null) || searching || incomingModel.count > 0 || swap.running
    // Every cell carries a gap after it; the last one hangs past our edge.
    implicitWidth: searching ? searchPill.width : Math.max(0, incoming.implicitWidth - Theme.gap)
    implicitHeight: Theme.pillHeight

    // One window: a circle, or a pill with the name when focused. `shown`
    // scales its whole slot (pill + gap) from 0 to 1 to grow in / shrink out.
    component Cell: Item {
        id: cell
        required property int wid
        required property string name
        required property string icon
        required property bool leaving
        property var focusId: null
        property bool animate: false
        property bool ghost: false
        property real pinY: 0
        property real stripOpacity: 1
        readonly property real slideX: shift.x
        readonly property bool main: wid === focusId && !leaving
        readonly property real iconX: (Theme.pillHeight - root.iconSize) / 2
        readonly property real labelW: Math.min(label.implicitWidth, root.maxTextWidth)
        property real shown: animate && !root.bulk ? 0 : 1

        Component.onCompleted: shown = 1
        Binding on shown { when: cell.leaving; value: 0 }
        Behavior on shown { enabled: cell.animate && !root.bulk; NumberAnimation { id: shownAnim; duration: root.slideDur; easing.type: Easing.OutCubic } }

        width: (pill.width + Theme.gap) * shown
        height: Theme.pillHeight
        clip: true

        // Reordered (window moved along the tape): slide from the old slot.
        transform: Translate { id: shift; y: cell.pinY }
        z: main ? 1 : 0          // the window you moved passes over its neighbour
        function slideFrom(dx) {
            shift.x = dx;
            slide.restart();
        }
        NumberAnimation { id: slide; target: shift; property: "x"; to: 0; duration: root.slideDur; easing.type: Easing.OutCubic }

        Rectangle {
            id: pill
            height: parent.height
            width: cell.main ? cell.iconX + root.iconSize + 7 + cell.labelW + 11 : Theme.pillHeight
            Behavior on width { enabled: cell.animate && !root.bulk; NumberAnimation { id: widthAnim; duration: root.slideDur; easing.type: Easing.OutCubic } }
            radius: height / 2
            clip: true
            opacity: cell.ghost ? 0 : cell.shown
            scale: 0.6 + 0.4 * cell.shown
            color: Materials.barPill
            border.width: 1
            border.color: Qt.alpha(Colors.outlineVariant, 0.5)
            // No blur while anything in the row moves (a workspace switch, a pill
            // growing, shrinking or sliding): it comes back once they've settled,
            // so there's never blur where a pill isn't.
            BarBlur { active: !root.moving && !shownAnim.running && !widthAnim.running && !slide.running
                              && pill.opacity > 0.9 && pill.scale > 0.95 && cell.stripOpacity > 0.5 }
            RimLight { visible: Materials.barRim; radius: pill.radius; material: Materials.forSurface("bar") }

            // Hover / press state layer.
            Rectangle {
                anchors.fill: parent
                radius: parent.radius
                color: Colors.surfaceText
                opacity: click.pressed ? 0.16 : click.containsMouse ? 0.10 : 0
                Behavior on opacity { NumberAnimation { duration: 120 } }
            }

            IconImage {
                x: cell.iconX
                anchors.verticalCenter: parent.verticalCenter
                implicitSize: root.iconSize
                source: cell.icon
                asynchronous: true
                opacity: cell.main ? 1 : 0.6
                Behavior on opacity { enabled: cell.animate && !root.bulk; NumberAnimation { duration: root.slideDur } }
            }
            Text {
                id: label
                x: cell.iconX + root.iconSize + 7
                width: cell.labelW
                anchors.verticalCenter: parent.verticalCenter
                // Inter's line box sits the capitals high; this centers them
                // (measured on screen: 1.5 device px at 1.75x).
                anchors.verticalCenterOffset: 0.86
                text: cell.name
                elide: Text.ElideRight
                color: Colors.surfaceText
                font.family: Theme.font
                font.pixelSize: Theme.fontSize
                font.weight: Font.Medium
                opacity: cell.main ? 1 : 0
                Behavior on opacity { enabled: cell.animate && !root.bulk; NumberAnimation { duration: root.slideDur * 0.6; easing.type: Easing.OutCubic } }
            }

            MouseArea {
                id: click
                anchors.fill: parent
                enabled: !cell.leaving && !cell.ghost
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                onClicked: m => {
                    if (m.button === Qt.MiddleButton) root.act(["close-window", "--id", String(cell.wid)]);
                    else if (m.button === Qt.RightButton) root.openMenu(cell.wid, pill);
                    else Quickshell.execDetached(["niri", "msg", "action", "focus-window", "--id", String(cell.wid)]);
                }
            }
        }
    }

    component Strip: Row {
        id: strip
        property alias model: rep.model
        property var focusId: null
        property bool animate: true
        property var ghostId: null       // this window's cell keeps its space but isn't drawn
        property var pinId: null         // this window's cell ignores the strip's y slide
        anchors.right: parent.right
        anchors.rightMargin: -Theme.gap
        height: Theme.pillHeight

        Repeater {
            id: rep
            delegate: Cell {
                focusId: strip.focusId
                animate: strip.animate
                ghost: wid === strip.ghostId
                pinY: wid === strip.pinId ? -strip.y : 0
                stripOpacity: strip.opacity
            }
        }

        function cellOf(wid) {
            for (let i = 0; i < rep.count; i++) {
                const c = rep.itemAt(i);
                if (c && c.wid === wid && !c.leaving) return c;
            }
            return null;
        }
        // Where a window's cell is drawn, measured from the strip's right
        // end: both strips are pinned to the same right edge, so this
        // compares across them (and doesn't wait for the strip itself to be
        // re-anchored after a layout).
        function xOf(wid) {
            const c = cellOf(wid);
            return c ? c.x + c.slideX - implicitWidth : null;
        }

        // Where each window's cell sits now (wid → x).
        function positions() {
            const out = {};
            for (let i = 0; i < rep.count; i++) {
                const c = rep.itemAt(i);
                if (c && !c.leaving) out[c.wid] = c.x;
            }
            return out;
        }
        // After a reorder: cells that moved jump to their new slot, then
        // glide there from where they were.
        function slideFrom(before) {
            forceLayout();
            for (let i = 0; i < rep.count; i++) {
                const c = rep.itemAt(i);
                if (c && !c.leaving && before[c.wid] !== undefined && Math.abs(before[c.wid] - c.x) > 1)
                    c.slideFrom(before[c.wid] - c.x);
            }
        }
    }

    Item {
        anchors.fill: parent
        opacity: root.searching ? 0 : 1
        Behavior on opacity { NumberAnimation { duration: 280; easing.type: Easing.InOutQuad } }

        Strip { id: outgoing; model: outgoingModel; opacity: 0 }
        Strip { id: incoming; model: incomingModel }
    }

    Rectangle {
        id: searchPill
        anchors.right: parent.right
        height: Theme.pillHeight
        width: (Theme.pillHeight - root.iconSize) / 2 + root.iconSize + 7 + searchLabel.implicitWidth + 11
        radius: height / 2
        color: Materials.barPill
        border.width: 1
        border.color: Qt.alpha(Colors.outlineVariant, 0.5)
        opacity: root.searching ? 1 : 0
        BarBlur { active: searchPill.opacity > 0.9 }
        RimLight { visible: Materials.barRim; radius: searchPill.radius; material: Materials.forSurface("bar") }
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 280; easing.type: Easing.InOutQuad } }

        MaterialIcon {
            x: (Theme.pillHeight - root.iconSize) / 2
            anchors.verticalCenter: parent.verticalCenter
            icon: "search"
            size: root.iconSize
            color: Colors.primary
        }
        Text {
            id: searchLabel
            x: (Theme.pillHeight - root.iconSize) / 2 + root.iconSize + 7
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: 0.86   // as the window names
            text: "Search"
            color: Colors.surfaceText
            font.family: Theme.font
            font.pixelSize: Theme.fontSize
            font.weight: Font.Medium
        }
    }

    // ---------- right-click menu ----------
    property var menuWid: null
    property Item menuAnchor: null
    readonly property bool menuOpen: Ui.popout === "window" && Ui.popoutOutput === screenName && menuWin !== null
    readonly property var menuWin: menuWid !== null ? Niri.windows[menuWid] ?? null : null
    onMenuWinChanged: if (menuWid !== null && menuWin === null && Ui.popout === "window") Ui.popout = ""   // it closed
    readonly property var menuWs: menuWin ? Niri.workspaces.find(x => x.id === menuWin.workspace_id) ?? null : null
    readonly property var menuWsList: menuWs ? Niri.workspaces.filter(x => x.output === menuWs.output).sort((a, b) => a.idx - b.idx) : []
    readonly property var otherOutputs: menuWs ? [...new Set(Niri.workspaces.map(x => x.output))].filter(o => o && o !== menuWs.output).sort() : []

    function openMenu(wid, anchor) {
        if (menuOpen && menuWid === wid) { Ui.popout = ""; return; }
        if (Ui.popout === "window") Ui.popout = "";   // re-open under the new pill
        menuWid = wid;
        menuAnchor = anchor;
        Ui.togglePopout("window", screenName);
    }
    function act(args) {
        Quickshell.execDetached(["niri", "msg", "action"].concat(args));
    }
    // niri reads a workspace number on the focused monitor, so: focus the
    // window (it's on this monitor's active workspace), then move it.
    function moveWs(dir) {
        const id = String(menuWid);
        Ui.popout = "";
        Quickshell.execDetached(["sh", "-c", `niri msg action focus-window --id ${id} && niri msg action move-window-to-workspace-${dir} --focus false`]);
    }
    function menuAct(args) {
        Ui.popout = "";
        act(args);
    }

    BarPopout {
        anchorItem: root.menuAnchor ?? root
        screen: Quickshell.screens.find(s => s.name === root.screenName) ?? null
        open: root.menuOpen
        cardWidth: 260
        padding: 6
        onDismissed: Ui.popout = ""

        Column {
            width: parent.width
            spacing: 0

            // Which window: app icon + name, its title under it.
            Item {
                width: parent.width
                height: 48
                readonly property var info: root.menuWin ? root.appInfo(root.menuWin) : null
                IconImage {
                    id: menuIcon
                    x: 10
                    anchors.verticalCenter: parent.verticalCenter
                    implicitSize: 24
                    source: parent.info?.icon ?? ""
                }
                Column {
                    anchors.left: menuIcon.right
                    anchors.leftMargin: 10
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 1
                    Label { width: parent.width; text: parent.parent.info?.name ?? ""; font.weight: Font.DemiBold }
                    Label {
                        width: parent.width
                        visible: text !== "" && text !== parent.parent.info?.name
                        text: root.menuWin?.title ?? ""
                        secondary: true
                        elide: Text.ElideRight
                    }
                }
            }
            Rectangle { width: parent.width; height: 9; color: "transparent"
                Rectangle { anchors.centerIn: parent; width: parent.width - 16; height: 1; color: Colors.outlineVariant } }

            MenuRow {
                leading: "fullscreen"
                label: "Fullscreen"
                onActivated: root.menuAct(["fullscreen-window", "--id", String(root.menuWid)])
            }
            MenuRow {
                leading: root.menuWin?.is_floating ? "view_column" : "picture_in_picture"
                label: root.menuWin?.is_floating ? "Tile" : "Float"
                onActivated: root.menuAct(["toggle-window-floating", "--id", String(root.menuWid)])
            }
            MenuRow {
                readonly property int at: root.menuWsList.findIndex(x => x.id === root.menuWs?.id)
                visible: at > 0
                leading: "arrow_upward"
                label: "Move to workspace above"
                onActivated: root.moveWs("up")
            }
            MenuRow {
                readonly property int at: root.menuWsList.findIndex(x => x.id === root.menuWs?.id)
                // niri keeps an empty workspace at the end: below it is nothing.
                visible: at >= 0 && at < root.menuWsList.length - 1
                leading: "arrow_downward"
                label: "Move to workspace below"
                onActivated: root.moveWs("down")
            }
            Repeater {
                model: root.otherOutputs
                delegate: MenuRow {
                    required property string modelData
                    leading: "move_to_inbox"
                    label: root.otherOutputs.length === 1 ? "Move to other monitor" : "Move to " + modelData
                    onActivated: root.menuAct(["move-window-to-monitor", "--id", String(root.menuWid), modelData])
                }
            }
            Rectangle { width: parent.width; height: 9; color: "transparent"
                Rectangle { anchors.centerIn: parent; width: parent.width - 16; height: 1; color: Colors.outlineVariant } }
            MenuRow {
                leading: "close"
                label: "Close"
                onActivated: root.menuAct(["close-window", "--id", String(root.menuWid)])
            }
            MenuRow {
                leading: "dangerous"
                label: "Force quit…"
                onActivated: { const w = root.menuWin; Ui.popout = ""; if (w) ForceQuit.ask(w); }
            }
        }
    }

    ParallelAnimation {
        id: swap
        // The old row is gone once it has slid away: empty it, or its
        // (invisible) pills keep their blur behind the bar.
        onFinished: outgoingModel.clear()
        property real outY: 0
        property real inY: 0
        property bool slide: false
        readonly property int dur: slide ? root.slideDur : 180

        NumberAnimation { target: outgoing; property: "y"; from: 0; to: swap.outY; duration: swap.dur; easing.type: Easing.OutCubic }
        NumberAnimation { target: outgoing; property: "opacity"; from: 1; to: 0; duration: swap.slide ? swap.dur : 120; easing.type: swap.slide ? Easing.InQuad : Easing.OutCubic }
        NumberAnimation { target: incoming; property: "y"; from: swap.inY; to: 0; duration: swap.dur; easing.type: Easing.OutCubic }
        NumberAnimation { target: incoming; property: "opacity"; from: swap.slide ? 1 : 0; to: 1; duration: swap.dur; easing.type: Easing.OutCubic }
    }
}
