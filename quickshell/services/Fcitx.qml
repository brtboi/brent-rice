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

    // ---------- theme ----------
    // fcitx5's candidate bar and the label at the caret, drawn like the
    // shell (Colors): a rounded dark card with a faint outline, the picked
    // candidate as an accent pill. Kept compact: little padding. Written to ~/.local/share/fcitx5/themes/
    // quickshell (classicui.conf: Theme=quickshell) and rewritten whenever
    // the colors change (they follow the wallpaper). Sizes are logical px
    // (fcitx scales them with the screen).
    function hex(c, a) {
        const h = v => Math.round(v * 255).toString(16).padStart(2, "0");
        return "#" + h(c.r) + h(c.g) + h(c.b) + (a === undefined ? "" : h(a));
    }
    function svgRect(size, radius, fill, fillOpacity, stroke) {
        const s = size, r = radius;
        return `<svg xmlns="http://www.w3.org/2000/svg" width="${s}" height="${s}" viewBox="0 0 ${s} ${s}">`
             + `<rect x="0.5" y="0.5" width="${s - 1}" height="${s - 1}" rx="${r}" ry="${r}" fill="${fill}" fill-opacity="${fillOpacity}"`
             + (stroke ? ` stroke="${stroke}" stroke-width="1"` : "") + `/></svg>`;
    }
    function svgChevron(left, color) {
        const d = left ? "M10 4 L6 8 L10 12" : "M6 4 L10 8 L6 12";
        return `<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16">`
             + `<path d="${d}" fill="none" stroke="${color}" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
    }
    readonly property string themeConf: {
        const text = hex(Colors.surfaceText), sub = hex(Colors.surfaceVariantText);
        const onAccent = hex(Colors.primaryText), accent = hex(Colors.primary);
        const m = (sec, l, r, t, b) => `[${sec}]\nLeft=${l}\nRight=${r}\nTop=${t}\nBottom=${b}\n\n`;
        return "[Metadata]\nName=Quickshell\nVersion=1\nAuthor=dotfiles\nDescription=Matches the quickshell bar (written by services/Fcitx.qml)\nScaleWithDPI=True\n\n"
             + `[InputPanel]\nNormalColor=${text}\nHighlightCandidateColor=${onAccent}\nHighlightColor=${onAccent}\nHighlightBackgroundColor=${accent}\nPageButtonAlignment=Last Candidate\n\n`
             + m("InputPanel/TextMargin", 6, 6, 3, 3)
             + m("InputPanel/ContentMargin", 4, 4, 4, 4)
             + "[InputPanel/Background]\nImage=panel.svg\n\n" + m("InputPanel/Background/Margin", 10, 10, 10, 10)
             + "[InputPanel/Highlight]\nImage=highlight.svg\n\n" + m("InputPanel/Highlight/Margin", 7, 7, 7, 7)
             + "[InputPanel/PrevPage]\nImage=prev.svg\n\n" + m("InputPanel/PrevPage/ClickMargin", 5, 5, 4, 4)
             + "[InputPanel/NextPage]\nImage=next.svg\n\n" + m("InputPanel/NextPage/ClickMargin", 5, 5, 4, 4)
             + `[Menu]\nNormalColor=${text}\nHighlightCandidateColor=${onAccent}\n\n`
             + "[Menu/Background]\nImage=panel.svg\n\n" + m("Menu/Background/Margin", 10, 10, 10, 10)
             + m("Menu/ContentMargin", 6, 6, 6, 6)
             + "[Menu/Highlight]\nImage=highlight.svg\n\n" + m("Menu/Highlight/Margin", 7, 7, 7, 7)
             + `[Menu/Separator]\nColor=${hex(Colors.outlineVariant)}\n\n`
             + m("Menu/TextMargin", 8, 8, 6, 6);
    }
    readonly property var themeFiles: [
        ["theme.conf", themeConf],
        ["panel.svg", svgRect(24, 10, hex(Colors.surfaceContainer), 0.97, hex(Colors.outlineVariant))],
        ["highlight.svg", svgRect(16, 7, hex(Colors.primary), 1, "")],
        ["prev.svg", svgChevron(true, hex(Colors.surfaceVariantText))],
        ["next.svg", svgChevron(false, hex(Colors.surfaceVariantText))],
    ]
    onThemeFilesChanged: themeWrite.restart()
    Timer {
        id: themeWrite
        interval: 500
        onTriggered: {
            const dir = Quickshell.env("HOME") + "/.local/share/fcitx5/themes/quickshell";
            const script = 'd="$1"; shift; mkdir -p "$d" || exit 1; '
                + 'while [ $# -gt 1 ]; do printf "%s" "$2" > "$d/$1.tmp" && mv -f "$d/$1.tmp" "$d/$1"; shift 2; done; '
                + 'fcitx5-remote -r 2>/dev/null; true';
            const args = ["sh", "-c", script, "sh", dir];
            for (const [name, body] of root.themeFiles) args.push(name, body);
            Quickshell.execDetached(args);
        }
    }

    // fcitx5's tray item: its icon / tooltip change on every switch.
    readonly property var trayItem: SystemTray.items.values.find(i => i.id === "Fcitx") ?? null
    readonly property string trayState: trayItem ? `${trayItem.icon}|${trayItem.tooltipTitle}` : ""
    onTrayStateChanged: refresh()
    Component.onCompleted: refresh()
}
