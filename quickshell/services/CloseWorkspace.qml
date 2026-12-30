pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Close workspace (Super+Shift+W): closes the focused workspace and its
// partners on the other monitors (ws-sync.py pairs them by position), with
// every window on them, after a confirmation (overlays/CloseWorkspaceDialog.qml)
// when there are windows. niri/scripts/close-workspace.py does the closing.
//   qs ipc call closews ask      first press: ask; second press: do it
//   qs ipc call closews cancel
//
// Same rules as force quit (ForceQuit.qml): only a second Super+Shift+W
// (or the button) closes; any other key, a click outside the buttons, any
// niri action, or 30 s cancels. An empty workspace closes right away.
Singleton {
    id: root

    property bool open: false
    property string output: ""
    // Captured on the first press: { ids, name, windows, monitors, list: [{ app, title, icon }] }.
    property var target: null
    property real openedAt: 0
    readonly property int timeout: 30
    property int remaining: timeout
    Timer {
        interval: 1000
        repeat: true
        running: root.open
        onTriggered: if (--root.remaining <= 0) root.cancel()
    }

    function ask() {
        if (open) { confirm(); return; }
        const ws = Niri.workspaces.find(w => w.is_focused);
        if (!ws) return;
        const group = Niri.workspaces.filter(w => w.id === ws.id || (w.output !== ws.output && w.idx === ws.idx));
        const ids = group.map(w => w.id);

        // Every window, in the order they sit (column, then row).
        const pos = w => w.layout?.pos_in_scrolling_layout ?? [999, 999];
        const wins = Object.values(Niri.windows)
            .filter(w => ids.includes(w.workspace_id))
            .sort((a, b) => ids.indexOf(a.workspace_id) - ids.indexOf(b.workspace_id)
                            || pos(a)[0] - pos(b)[0] || pos(a)[1] - pos(b)[1]);
        const list = wins.map(w => {
            const id = w.app_id ?? "";
            const entry = id ? DesktopEntries.heuristicLookup(id) : null;
            const app = entry?.name || id || "Window";
            return {
                app: app,
                title: w.title || app,
                icon: Quickshell.iconPath(entry?.icon || id, "application-x-executable"),
            };
        });

        target = {
            ids: ids,
            name: ws.name || `Workspace ${ws.idx}`,
            windows: wins.length,
            monitors: group.length,
            list: list,
        };
        if (wins.length === 0) { run(); return; }

        Ui.quiet(400);
        Ui.closeCc();
        Ui.popout = "";
        Launcher.hide();
        Picker.hide();
        ForceQuit.cancel();
        output = Ui.focusedOutput();
        openedAt = Date.now();
        remaining = timeout;
        open = true;
    }
    function cancel() { open = false; }

    function confirm() {
        open = false;
        run();
    }

    function run() {
        if (!target) return;
        Quickshell.execDetached(["python3", Quickshell.env("HOME") + "/.config/niri/scripts/close-workspace.py"]
                                .concat(target.ids.map(String)));
    }

    Connections {
        target: Niri
        function onUserAction() {
            if (root.open && Date.now() - root.openedAt > 300) root.cancel();
        }
    }

    IpcHandler {
        target: "closews"
        function ask(): void { root.ask(); }
        function cancel(): void { root.cancel(); }
    }
}
