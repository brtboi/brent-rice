pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Services.SystemTray
import QtQuick

// The input method (fcitx5; not "InputMethod": QtQuick has a type by that name): which language you're typing in, and the list
// to pick from (fcitx5's input method group, ~/.config/fcitx5/profile).
// Talks to fcitx5's D-Bus controller with busctl. fcitx5 has no "changed"
// signal of its own, but its tray item's icon changes on every switch, so
// that's what triggers a refresh (no polling). Super+` switches in a text
// field (fcitx5's own key); the bar pill shows it (bar/InputPill.qml).
Singleton {
    id: root

    // [{ name: "pinyin", title: "Pinyin", native: "拼音", lang: "zh_CN", short: "中" }]
    property var methods: []
    property string current: ""
    property bool available: false
    readonly property var currentMethod: methods.find(m => m.name === current) ?? null
    readonly property string shortLabel: currentMethod?.short ?? ""

    // Short pill label per language: EN, 中, あ, 한 ...; else fcitx's own.
    function shortFor(m) {
        const lang = (m.lang || "").toLowerCase();
        if (lang.startsWith("zh")) return "中";
        if (lang.startsWith("ja")) return "あ";
        if (lang.startsWith("ko")) return "한";
        if (m.name.startsWith("keyboard-") || !m.label) return (lang.split(/[_-]/)[0] || "?").toUpperCase();
        return m.label;
    }
    // A friendlier name for the list: "English (US)", "中文 · Pinyin".
    function titleFor(m) {
        if (m.name.startsWith("keyboard-")) return m.title.replace(/^Keyboard - /, "");
        const lang = (m.lang || "").toLowerCase();
        if (lang.startsWith("zh")) return "中文 · " + m.title;
        return m.native ? m.native + " · " + m.title : m.title;
    }

    readonly property var call: ["busctl", "--user", "--json=short", "call", "org.fcitx.Fcitx5", "/controller", "org.fcitx.Fcitx.Controller1"]

    function refresh() { if (!groupProc.running) groupProc.running = true; }
    function set(name) {
        current = name;   // show it right away
        Quickshell.execDetached(call.concat(["SetCurrentIM", "s", name]));
        refreshSoon.restart();
    }
    // Right click on the pill: the next one in the list (with two, a toggle).
    function next() {
        if (methods.length < 2) return;
        const i = methods.findIndex(m => m.name === current);
        set(methods[(i + 1) % methods.length].name);
    }
    function openSettings() { Ui.launch(["fcitx5-configtool"]); }

    Timer { id: refreshSoon; interval: 250; onTriggered: root.refresh() }

    // Group (all input methods) and the current one, in one go.
    Process {
        id: groupProc
        command: ["sh", "-c",
            'c="busctl --user --json=short call org.fcitx.Fcitx5 /controller org.fcitx.Fcitx.Controller1"; '
            + 'g=$($c CurrentInputMethodGroup) || exit 1; '
            + 'name=$(printf "%s" "$g" | sed -E \'s/.*"data":\\["([^"]*)".*/\\1/\'); '
            + '$c FullInputMethodGroupInfo s "$name"; $c CurrentInputMethod']
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                if (lines.length < 2) { root.available = false; return; }
                try {
                    const group = JSON.parse(lines[0]).data;
                    root.methods = group[4].map(t => {
                        const m = { name: t[0], title: t[1], native: t[2], label: t[4], lang: t[5] };
                        m.short = root.shortFor(m);
                        m.display = root.titleFor(m);
                        return m;
                    });
                    root.current = JSON.parse(lines[1]).data[0];
                    root.available = true;
                } catch (e) {
                    root.available = false;
                }
            }
        }
        onExited: code => { if (code !== 0) root.available = false; }
    }

    // fcitx5's tray item: its icon / tooltip change on every switch.
    readonly property var trayItem: SystemTray.items.values.find(i => i.id === "Fcitx") ?? null
    readonly property string trayState: trayItem ? `${trayItem.icon}|${trayItem.tooltipTitle}` : ""
    onTrayStateChanged: refresh()
    Component.onCompleted: refresh()
}
