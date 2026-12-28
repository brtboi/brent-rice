pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// The launcher (tap Super): search apps, files and the web.
//   qs ipc call launcher toggle | open | close
//   echo toggle 1<> $XDG_RUNTIME_DIR/qs-launcher.fifo   (fast; what Super uses)
//   qs ipc call launcher search "<text>"   (open with text, prefixes work: "/notes")
//
// Modes, picked by the first character typed:
//   (none)  apps, ranked by match quality and how often you launch them
//   /       files and folders in ~ (fd: skips hidden and git-ignored files)
//   ?       the web: opens a new Firefox window (a URL goes straight there)
//   =       math: qalc computes it, MathJax typesets it (launcher/math/
//           helper.mjs); Enter or a click copies the answer
Singleton {
    id: root

    property bool open: false
    property string output: ""
    property string mode: "apps"          // apps | files | web | math
    property string query: ""

    readonly property var prefixes: ({ "/": "files", "?": "web", "=": "math" })
    readonly property string searchUrl: "https://www.google.com/search?q="

    function show() {
        Ui.quiet(400);
        Ui.closeCc();
        Ui.popout = "";
        mode = "apps";
        query = "";
        output = Ui.focusedOutput();
        open = true;
    }
    function hide() { open = false; }
    // Asks the panel to put text in the search field.
    signal searchRequested(string text)
    // Tapping Super while the shortcut viewer is up does nothing (you were
    // only showing the Super layer).
    function toggle() {
        if (Shortcuts.open) return;
        open ? hide() : show();
    }

    // Fast path for the Super tap: `qs ipc call` starts a whole new qs
    // process (~80 ms), long enough for a key typed right after the tap to
    // land in the window underneath. Instead the bind writes "toggle" into
    // this FIFO (a few ms). The reader holds it open read-write, so it never
    // sees EOF, and a writer never blocks even if the shell is down.
    readonly property string fifo: Quickshell.env("XDG_RUNTIME_DIR") + "/qs-launcher.fifo"
    Process {
        running: true
        command: ["setpriv", "--pdeathsig", "TERM", "sh", "-c",
            'f="$1"; [ -p "$f" ] || { rm -f "$f"; mkfifo -m 600 "$f"; }; exec cat 0<>"$f"', "sh", root.fifo]
        stdout: SplitParser {
            onRead: line => {
                const cmd = line.trim();
                if (cmd === "toggle") root.toggle();
                else if (cmd === "open") root.show();
                else if (cmd === "close") root.hide();
            }
        }
    }

    IpcHandler {
        target: "launcher"
        function toggle(): void { root.toggle(); }
        function open(): void { root.show(); }
        function close(): void { root.hide(); }
        function search(text: string): void { if (!root.open) root.show(); root.searchRequested(text); }
    }

    // ---------- results ----------
    // Each result: { kind, title, subtitle, icon (theme icon) | glyph
    // (Material Symbol), run() }.
    readonly property var results: mode === "apps" ? (autoMath ? mathResults.filter(r => r.ok).concat(appResults) : appResults)
                                 : mode === "files" ? fileResults
                                 : mode === "math" ? mathResults
                                 : webResults

    // ---- apps ----
    readonly property var apps: DesktopEntries.applications.values.filter(a => !a.noDisplay)

    function score(text, q) {
        if (!text) return 0;
        const t = text.toLowerCase();
        if (t === q) return 100;
        if (t.startsWith(q)) return 90;
        const i = t.indexOf(q);
        if (i > 0 && /[\s\-_.]/.test(t[i - 1])) return 75;
        if (i > 0) return 55;
        // Letters in order ("ffx" → "Firefox"), weaker the more spread out.
        let j = 0, gaps = 0, last = -1;
        for (let k = 0; k < t.length && j < q.length; k++) {
            if (t[k] === q[j]) { if (last >= 0) gaps += k - last - 1; last = k; j++; }
        }
        return j === q.length ? Math.max(5, 30 - gaps * 2) : 0;
    }

    function appResult(a) {
        return {
            kind: "app", key: a.id, title: a.name,
            subtitle: a.genericName || a.comment || "",
            icon: a.icon, glyph: "apps",
            run: () => { root.launchApp(a); root.used(a.id); }
        };
    }

    // Through niri, so each app gets its own scope (see Ui.launch).
    function launchApp(a) {
        let cmd = Array.from(a.command ?? []);
        if (!cmd.length) { a.execute(); return; }
        // Terminal apps (htop, ...) open in kitty, in the app's folder if
        // it names one.
        if (a.runInTerminal)
            cmd = ["kitty"].concat(a.workingDirectory ? ["--directory", a.workingDirectory] : [], ["-e"], cmd);
        else if (a.workingDirectory)
            cmd = ["sh", "-c", 'cd "$1" && shift && exec "$@"', "sh", a.workingDirectory].concat(cmd);
        Ui.launch(cmd);
    }

    // Extra names to find apps by (desktop-entry id → words), for apps
    // whose real name isn't what you'd type.
    readonly property var aliases: ({
        "com.heroicgameslauncher.hgl": ["epic", "epic games", "gog"],
        "yazi": ["files", "file", "explorer", "file explorer", "file manager"],
        "kitty": ["terminal", "console"],
    })

    // Shell tools found by name like apps.
    readonly property var tools: [
        { title: "Snip", subtitle: "Screenshot a selection or the whole screen", glyph: "screenshot_region",
          words: ["snip", "snipping tool", "screenshot", "screen shot", "print screen", "capture"],
          run: () => Snip.show(350) },
        { title: "Settings", subtitle: "Wi-Fi, Bluetooth, sound, display, touchpad, power, default apps…", glyph: "settings",
          words: ["settings", "preferences", "control panel", "system settings", "config"],
          run: () => Settings.show("") },
        { title: "Wallpaper", subtitle: "Pick a wallpaper; the colors follow it", glyph: "wallpaper",
          words: ["wallpaper", "background", "theme", "colors", "desktop background"],
          run: () => Wallpaper.show() },
    ]
    function toolHits(q) {
        return tools.map(t => ({ t, s: t.words.reduce((m, w) => Math.max(m, score(w, q)), 0) }))
                    .filter(x => x.s >= 55);
    }

    readonly property var appResults: {
        const q = query.trim().toLowerCase();
        const counts = usage.counts;
        if (q === "") {
            // Nothing typed: your 6 most used apps, then every other app
            // A-Z (the list scrolls).
            const top = apps.filter(a => counts[a.id])
                            .sort((x, y) => counts[y.id] - counts[x.id])
                            .slice(0, 6);
            const rest = apps.filter(a => !top.includes(a))
                             .sort((x, y) => (x.name ?? "").localeCompare(y.name ?? ""));
            return top.concat(rest).map(appResult);
        }
        const scored = [];
        for (const a of apps) {
            const s = Math.max(score(a.name, q),
                               score(a.genericName, q) * 0.6,
                               (a.keywords ?? []).reduce((m, k) => Math.max(m, score(k, q) * 0.5), 0),
                               // An alias typed exactly wins outright ("file" → yazi, not Filelight).
                               (aliases[a.id] ?? []).reduce((m, k) => Math.max(m, score(k, q) === 100 ? 120 : score(k, q) * 0.9), 0),
                               score(a.id, q) * 0.4);
            if (s > 0) scored.push({ r: appResult(a), s: s + Math.min(20, Math.log2(1 + (counts[a.id] ?? 0)) * 4) });
        }
        for (const x of toolHits(q))
            scored.push({ r: { kind: "action", title: x.t.title, subtitle: x.t.subtitle, glyph: x.t.glyph, run: x.t.run }, s: x.s + 10 });
        scored.sort((x, y) => y.s - x.s);
        const out = scored.slice(0, 30).map(x => x.r);
        // Nothing matched: offer the other modes.
        if (out.length === 0) {
            out.push({ kind: "action", title: `Search files for “${query.trim()}”`, subtitle: "/  Files and folders",
                       glyph: "folder_open", run: () => { root.mode = "files"; return false; } });
            out.push(webResult(query.trim()));
        }
        return out;
    }

    // ---- web ----
    function webResult(text) {
        const looksUrl = /^(https?:\/\/)?[\w-]+(\.[\w-]+)+(:\d+)?(\/\S*)?$/i.test(text) && !/\s/.test(text);
        const url = looksUrl ? (/^https?:\/\//i.test(text) ? text : "https://" + text)
                             : root.searchUrl + encodeURIComponent(text);
        return {
            kind: "web",
            title: looksUrl ? `Open ${text}` : `Search the web for “${text}”`,
            subtitle: "New Firefox window",
            glyph: looksUrl ? "link" : "travel_explore",
            run: () => Ui.launch(["firefox", "--new-window", url])
        };
    }
    readonly property var webResults: query.trim() === "" ? [] : [webResult(query.trim())]

    // ---- files ----
    property var fileResults: []
    readonly property string home: Quickshell.env("HOME")

    function tildify(p) { return p.startsWith(home) ? "~" + p.slice(home.length) : p; }

    function fileGlyph(name, dir) {
        if (dir) return "folder";
        const ext = (name.match(/\.([^.]+)$/)?.[1] ?? "").toLowerCase();
        const kinds = [
            ["image", "png jpg jpeg gif webp svg bmp heic avif tiff"],
            ["movie", "mp4 mkv webm mov avi m4v"],
            ["music_note", "mp3 flac wav ogg m4a opus aac"],
            ["picture_as_pdf", "pdf"],
            ["code", "c h cpp hpp py js ts tsx jsx qml rs go java kt sh zsh lua rb css scss html json yaml yml toml kdl xml"],
            ["table", "csv xlsx xls ods tsv"],
            ["slideshow", "pptx ppt odp key"],
            ["article", "doc docx odt rtf md txt tex"],
            ["folder_zip", "zip tar gz xz zst bz2 7z rar"],
        ];
        for (const [g, exts] of kinds) if (exts.split(" ").includes(ext)) return g;
        return "draft";
    }

    function fileResult(path) {
        const dir = path.endsWith("/");
        const p = dir ? path.slice(0, -1) : path;
        const name = p.slice(p.lastIndexOf("/") + 1);
        const parent = p.slice(0, p.lastIndexOf("/"));
        return {
            kind: "file", title: name, subtitle: tildify(parent) || "/",
            glyph: fileGlyph(name, dir), path: p, dir,
            run: () => Ui.launch(["xdg-open", p]),
            reveal: () => Ui.launch(["dolphin", "--select", p])
        };
    }

    // Debounced fd run on the longest word; the other words filter the
    // full path. Ranked: name starts with the query, then word starts,
    // folders slightly ahead, shallower paths first.
    readonly property string fileQuery: mode === "files" && open ? query.trim() : ""
    onFileQueryChanged: { fileTimer.restart(); if (fileQuery === "") fileResults = []; }
    Timer {
        id: fileTimer
        interval: 90
        onTriggered: {
            if (root.fileQuery === "") return;
            const words = root.fileQuery.toLowerCase().split(/\s+/);
            const key = words.reduce((a, b) => b.length > a.length ? b : a, "");
            fd.words = words;
            fd.running = false;
            fd.command = ["fd", "-i", "-F", "--color", "never", "--max-results", "400", key, root.home];
            fd.running = true;
        }
    }
    Process {
        id: fd
        property var words: []
        stdout: StdioCollector {
            onStreamFinished: {
                const words = fd.words;
                const q = words.join(" ");
                const rows = [];
                for (const line of text.split("\n")) {
                    if (!line) continue;
                    const lower = line.toLowerCase();
                    if (!words.every(w => lower.includes(w))) continue;
                    const r = root.fileResult(line);
                    const n = r.title.toLowerCase();
                    let s = n === q ? 100 : n.startsWith(q) ? 80
                          : (" ._-".includes(n[n.indexOf(words[0]) - 1] ?? " ") && n.includes(words[0])) ? 60 : 30;
                    if (r.dir) s += 6;
                    s -= r.path.split("/").length;
                    rows.push({ r, s });
                }
                rows.sort((a, b) => b.s - a.s);
                root.fileResults = rows.slice(0, 40).map(x => x.r);
            }
        }
    }

    // ---- math ----
    // One long-running helper (node + MathJax); started the first time "="
    // is used. Requests carry an id; only the answer to the latest counts.
    readonly property string mathQuery: (mode === "math" || autoMath) && open ? query.trim() : ""
    // Plain arithmetic typed into the app search ("2+2", "sqrt(2)/2",
    // "5 ft to cm") gets its answer as the top row, Spotlight style, without
    // "=". Kept strict, so app names never trigger it.
    readonly property bool autoMath: mode === "apps" && looksLikeMath(query.trim())
    function looksLikeMath(q) {
        if (q.length < 2 || !/\d/.test(q)) return false;
        // "5 ft to cm", "100 usd in eur"
        if (/^\d[\d.,]*\s*[a-zA-Z$€£°]+\s+(to|in)\s+[a-zA-Z$€£°]+$/.test(q)) return true;
        // Numbers, operators and a few function names / constants only,
        // with at least one operator or function.
        const funcs = /\b(sqrt|cbrt|sin|cos|tan|asin|acos|atan|ln|log|log10|log2|exp|abs|floor|ceil|round|pi|e)\b/g;
        const bare = q.replace(funcs, "");
        if (!/^[\d\s.,+\-*\/^()%!×÷]*$/.test(bare)) return false;
        return /[+\-*\/^%!×÷]/.test(bare) || bare.length !== q.length;
    }
    property int mathId: 0
    property var mathReply: null
    onMathQueryChanged: {
        if (mathQuery === "") { mathReply = null; return; }
        if (!mathProc.running) mathProc.running = true;
        mathTimer.restart();
    }
    Timer {
        id: mathTimer
        interval: 60
        onTriggered: {
            if (root.mathQuery === "") return;
            const c = Colors.fixed.surfaceText;
            const hex = "#" + [c.r, c.g, c.b].map(v => Math.round(v * 255).toString(16).padStart(2, "0")).join("");
            root.mathId++;
            mathProc.write(JSON.stringify({ id: root.mathId, expr: root.mathQuery, color: hex }) + "\n");
        }
    }
    Process {
        id: mathProc
        command: ["setpriv", "--pdeathsig", "TERM",
                  root.home + "/.local/share/fnm/aliases/default/bin/node",
                  Quickshell.shellDir + "/launcher/math/helper.mjs"]
        stdinEnabled: true
        stdout: SplitParser {
            onRead: line => {
                try {
                    const r = JSON.parse(line);
                    if (r.id === root.mathId) root.mathReply = r;
                } catch (e) {}
            }
        }
        // It died (or never started): try again on the next keystroke.
        onExited: root.mathReply = null
    }
    function copy(text) { Quickshell.execDetached(["wl-copy", "--", text]); }

    readonly property var mathResults: {
        const r = mathReply;
        if (mathQuery === "" || !r || r.expr !== mathQuery) {
            // Still working (or nothing typed): keep showing the last answer.
            return r && mathQuery !== "" ? mathRows(r, true) : [];
        }
        return mathRows(r, false);
    }
    function mathRows(r, stale) {
        if (!r.ok) {
            if (!r.inSvg && !r.error) return [];
            return [{ kind: "math", title: r.error || "…", subtitle: r.expr, inSvg: r.inSvg, outSvg: null,
                      ok: false, glyph: "calculate", run: () => false }];
        }
        return [{ kind: "math", title: r.result, subtitle: r.expr, inSvg: r.inSvg, outSvg: r.outSvg, equation: r.equation ?? false,
                  ok: true, stale, glyph: "calculate", run: () => root.copy(r.result) }];
    }

    // ---- launch counts (ranking) ----
    function used(id) {
        const c = Object.assign({}, usage.counts);
        c[id] = (c[id] ?? 0) + 1;
        usage.counts = c;
        usageFile.writeAdapter();
    }
    FileView {
        id: usageFile
        path: Quickshell.statePath("launcher.json")
        printErrors: false
        onLoadFailed: err => { if (err === FileViewError.FileNotFound) writeAdapter(); }
        JsonAdapter {
            id: usage
            property var counts: ({})
        }
    }
}
