pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import QtQuick

// Who is using the microphone / camera / screen right now.
//   mic:    PipeWire recording streams (Audio.recorders)
//   camera: PipeWire video capture streams + any process holding /dev/video*
//           open directly (polled; v4l2 apps bypass PipeWire)
//   screen: niri's screencasts; the app is whoever PipeWire links the
//           cast's video to (wlr-screencopy casts come with a pid instead)
// Entries: { kind: "mic"|"camera"|"screen", name, icon, pid (or ""), node (or null) }
Singleton {
    id: root

    // [{ pid, comm }] from the /dev/video* scan.
    property var v4lUsers: []

    readonly property var mic: Audio.recorders.map(n => ({
        kind: "mic", node: n,
        name: Audio.appName(n), icon: Audio.appIcon(n),
        pid: n.properties?.["application.process.id"] ?? "",
        bin: n.properties?.["application.process.binary"] ?? ""
    }))

    // Video streams fed by a screencast (they look like camera users
    // otherwise): cast node id -> consumer stream nodes.
    readonly property var castIds: Niri.casts.map(c => c.pw_node_id).filter(id => id !== null && id !== undefined)
    function castConsumers(nodeId) {
        return Pipewire.links.values
            .filter(l => l.source?.id === nodeId && l.target)
            .map(l => l.target)
            .filter((n, i, a) => a.indexOf(n) === i);
    }
    readonly property var screenConsumers: castIds.reduce((all, id) => all.concat(castConsumers(id)), [])

    readonly property var screen: Niri.casts.map(c => {
        const app = c.pw_node_id != null ? castConsumers(c.pw_node_id)[0] ?? null : null;
        const win = c.target?.Window ? Niri.windows[c.target.Window.id] : null;
        const entry = win ? DesktopEntries.heuristicLookup(win.app_id ?? "") : null;
        return {
            kind: "screen", node: null, cast: c,
            name: app ? Audio.appName(app) : (c.pid ? "Screen recorder" : "Screen sharing"),
            icon: app ? Audio.appIcon(app) : Quickshell.iconPath("video-display", "video-display"),
            pid: app?.properties?.["application.process.id"] ?? (c.pid ?? ""),
            bin: app?.properties?.["application.process.binary"] ?? "",
            what: !c.is_active ? "Screen sharing paused"
                : c.target?.Output ? "Sharing screen " + c.target.Output.name
                : win ? "Sharing " + (entry?.name || win.app_id || "a window")
                : "Sharing screen"
        };
    })

    readonly property var camera: {
        const out = Audio.cameraStreams.filter(n => !screenConsumers.includes(n)).map(n => ({
            kind: "camera", node: n,
            name: Audio.appName(n), icon: Audio.appIcon(n),
            pid: n.properties?.["application.process.id"] ?? "",
            bin: n.properties?.["application.process.binary"] ?? ""
        }));
        for (const u of v4lUsers) {
            if (out.some(o => String(o.pid) === u.pid)) continue;
            const entry = DesktopEntries.heuristicLookup(u.comm);
            out.push({ kind: "camera", node: null, pid: u.pid, bin: u.comm,
                       name: entry?.name || u.comm,
                       icon: Quickshell.iconPath(entry?.icon || u.comm, "camera-web") });
        }
        return out;
    }

    readonly property bool micActive: mic.length > 0
    readonly property bool cameraActive: camera.length > 0
    readonly property bool screenActive: screen.length > 0
    readonly property bool active: micActive || cameraActive || screenActive

    function canQuit(entry) { return entry.pid !== "" || entry.bin !== "" || entry.cast?.kind === "PipeWire"; }
    function quit(entry) {
        // A screen share is stopped, not its app (the call/browser stays).
        if (entry.cast?.kind === "PipeWire") { Niri.stopCast(entry.cast); return; }
        if (entry.pid !== "") Quickshell.execDetached(["kill", String(entry.pid)]);
        else if (entry.bin !== "") Quickshell.execDetached(["pkill", "-x", entry.bin]);
    }
    function toggleMute(entry) {
        if (entry.node?.audio) entry.node.audio.muted = !entry.node.audio.muted;
    }

    // Processes with a camera device open. PipeWire/WirePlumber hold it on
    // behalf of portal clients, which already show up as streams above.
    Process {
        id: scan
        command: ["sh", "-c", "find /proc/[0-9]*/fd -lname '/dev/video*' 2>/dev/null | cut -d/ -f3 | sort -u | while read p; do printf '%s\\t%s\\n' \"$p\" \"$(cat /proc/$p/comm 2>/dev/null)\"; done"]
        stdout: StdioCollector {
            onStreamFinished: {
                const users = text.split("\n").filter(l => l.includes("\t")).map(l => {
                    const [pid, comm] = l.split("\t");
                    return { pid, comm };
                }).filter(u => !/^(pipewire|wireplumber)$/.test(u.comm));
                if (JSON.stringify(users) !== JSON.stringify(root.v4lUsers)) root.v4lUsers = users;
            }
        }
    }
    Timer {
        interval: 4000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: if (!scan.running) scan.running = true
    }
}
