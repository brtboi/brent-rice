pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Glass materials: two named recipes, "light" and "dark", that every
// blurred surface picks from instead of tuning its own numbers (like
// Apple's thin/thick materials or Windows' Acrylic).
//
// A recipe has two halves:
//   blur (niri)   radius, saturation, maxBrightness, minBrightness, noise:
//                 written by scripts/settings.py to ~/.config/niri/materials.kdl
//                 as layer/window rules; niri reloads it live.
//   look (here)   tint, tintOpacity, outline, rimWidth, rimTop, rimBottom,
//                 sheen: read by components/Glass.qml and RimLight.qml.
//
// Which surface uses which recipe is `surfaces` (keys = settings.py's
// SURFACES). Values live in ~/.config/niri/settings.json under "materials";
// the Settings app's Glass page edits them (set()), which updates the shell
// at once and writes the file shortly after.
Singleton {
    id: root

    readonly property var defaults: ({
        light: {
            radius: 24, saturation: 1.8, maxBrightness: 1, minBrightness: 0, noise: 0,
            tint: "white", tintOpacity: 0, outline: 0,
            rimWidth: 1.5, rimTop: 0.55, rimBottom: 0.28, sheen: 0.10,
        },
        dark: {
            radius: 24, saturation: 1.6, maxBrightness: 0.5, minBrightness: 0, noise: 0,
            tint: "grey", tintOpacity: 0.7, outline: 0.5,
            rimWidth: 0, rimTop: 0.3, rimBottom: 0.15, sheen: 0.04,
        },
        surfaces: {
            launcher: "light", results: "dark", cc: "light", tiles: "dark",
            popouts: "dark", notifs: "dark", overlays: "dark",
            terminal: "dark", settings: "dark", firefox: "light",
        },
        terminalOpacity: 0.86,
    })

    // What each surface is, for the Settings page (same keys as settings.py).
    readonly property var surfaceNames: [
        ["launcher", "Launcher search bar"],
        ["results", "Launcher results"],
        ["cc", "Control center backdrop"],
        ["tiles", "Control center tiles"],
        ["popouts", "Bar popouts"],
        ["notifs", "Notifications"],
        ["overlays", "Shortcuts, picker, force quit"],
        ["terminal", "Terminal"],
        ["settings", "Settings app"],
        ["firefox", "Firefox"],
    ]
    readonly property var tints: [["grey", "Grey"], ["black", "Black"], ["white", "White"], ["accent", "Accent"]]

    property var saved: ({})        // settings.json's "materials"
    property bool preview: true     // Settings > Glass: show the preview cards
    readonly property var light: Object.assign({}, defaults.light, saved.light ?? {})
    readonly property var dark: Object.assign({}, defaults.dark, saved.dark ?? {})
    readonly property var surfaces: Object.assign({}, defaults.surfaces, saved.surfaces ?? {})
    readonly property real terminalOpacity: saved.terminalOpacity ?? defaults.terminalOpacity

    function of(name) { return name === "light" ? light : dark; }
    // The recipe a surface uses (`surface` = a key of `surfaces`).
    function forSurface(surface) { return of(surfaces[surface] ?? "dark"); }
    function tintColor(m) {
        switch (m.tint) {
        case "black": return "#000000";
        case "white": return "#ffffff";
        case "accent": return Colors.primary;
        default: return Colors.fixed.glassTint;
        }
    }

    // Change one value of a recipe ("light"/"dark"), or `surfaces` /
    // `terminalOpacity` (mat = ""), and save it soon (dragging a slider
    // writes ~10 times a second, not on every move).
    function set(mat, key, value) {
        const s = JSON.parse(JSON.stringify(saved));
        if (mat) {
            s[mat] = Object.assign({}, s[mat] ?? {});
            s[mat][key] = value;
        } else {
            s[key] = value;
        }
        saved = s;
        writer.restart();
    }
    function setSurface(surface, mat) {
        set("", "surfaces", Object.assign({}, saved.surfaces ?? {}, { [surface]: mat }));
    }
    function reset(mat) {
        const s = JSON.parse(JSON.stringify(saved));
        delete s[mat];
        saved = s;
        writer.restart();
    }

    Timer {
        id: writer
        interval: 100
        onTriggered: Quickshell.execDetached(["python3", Settings.script, "set", "materials", JSON.stringify(root.saved)])
    }

    FileView {
        path: Quickshell.env("HOME") + "/.config/niri/settings.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            // Our own write coming back: keep what's on screen (a drag may
            // already be further along).
            if (writer.running) return;
            try { root.saved = JSON.parse(text()).materials ?? {}; }
            catch (e) { console.warn("materials: " + e); }
        }
    }
}
