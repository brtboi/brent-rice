pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Glass materials: three named recipes, "light", "dark" and "background"
// (big feathered blurs behind a panel, like the control center's), that every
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
        background: {
            radius: 24, saturation: 1.8, maxBrightness: 1, minBrightness: 0, noise: 0,
            tint: "white", tintOpacity: 0, outline: 0,
            rimWidth: 0, rimTop: 0.3, rimBottom: 0.15, sheen: 0,
        },
        surfaces: {
            launcher: "light", results: "dark", cc: "background", tiles: "dark",
            popouts: "dark", notifs: "dark", overlays: "dark", dialogs: "dark",
            picker: "light", clips: "dark",
            terminal: "dark", settings: "dark", firefox: "light", bar: "dark",
        },
        terminalOpacity: 0.86,
    })

    // What each surface is, for the Settings page (same keys as settings.py),
    // and whether it has a shape of the shell's own to draw a rim on (apps
    // and the control center's feathered backdrop don't).
    readonly property var surfaceNames: [
        // the shell, roughly from what you see most to least
        ["launcher", "Launcher search bar", true],
        ["results", "Launcher results", true],
        ["bar", "Bar pills", true],
        ["popouts", "Bar popouts", true],
        ["notifs", "Notifications", true],
        ["tiles", "Control center tiles", true],
        ["cc", "Control center backdrop", false],
        ["dialogs", "Pop-ups (force quit, close workspace)", true],
        ["overlays", "Keyboard shortcuts", true],
        ["picker", "Emoji & clipboard panel", true],
        ["clips", "Clipboard entries", true],
        // apps
        ["settings", "Settings app", false],
        ["terminal", "Terminal", false],
        ["firefox", "Firefox", false],
    ]
    readonly property var names: [["light", "Light", "light_mode"], ["dark", "Dark", "dark_mode"], ["background", "Background", "blur_on"]]
    readonly property var tints: [["grey", "Grey"], ["black", "Black"], ["white", "White"], ["accent", "Accent"]]

    property var saved: ({})        // settings.json's "materials"
    readonly property var light: Object.assign({}, defaults.light, saved.light ?? {})
    readonly property var dark: Object.assign({}, defaults.dark, saved.dark ?? {})
    readonly property var background: Object.assign({}, defaults.background, saved.background ?? {})
    readonly property var surfaces: Object.assign({}, defaults.surfaces, saved.surfaces ?? {})
    readonly property real terminalOpacity: saved.terminalOpacity ?? defaults.terminalOpacity

    // Rim light per surface, on top of its material's rim (on by default;
    // still needs the material's rim width > 0).
    readonly property var rims: saved.rims ?? {}
    function rimOn(surface) { return rims[surface] !== false; }

    // The launcher's grey film over light backgrounds (BrightnessFilm):
    // on unless turned off in Settings > Glass.
    readonly property bool lightFilm: saved.lightFilm !== false

    // Bar pills: glass (niri's blur behind each pill, tinted by the bar's
    // material) unless turned off in Settings > Glass, then solid.
    readonly property bool barGlass: saved.barGlass !== false
    function setBarGlass(on) { set("", "barGlass", on); }
    readonly property bool barRim: barGlass && rimOn("bar") && forSurface("bar").rimWidth > 0
    readonly property color barPill: {
        if (!barGlass) return Qt.alpha(Colors.surfaceContainer, Theme.pillOpacity);
        const m = forSurface("bar");
        return Qt.alpha(tintColor(m), m.tintOpacity);
    }
    function setLightFilm(on) { set("", "lightFilm", on); }

    function of(name) { return name === "light" ? light : name === "background" ? background : dark; }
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

    // Change one value of a recipe ("light"/"dark"/"background"), or `surfaces` /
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
    function setRim(surface, on) {
        set("", "rims", Object.assign({}, saved.rims ?? {}, { [surface]: on }));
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
