import Quickshell
import Quickshell.Io
import QtQuick
import "../components"
import "../services"

// Settings → Display: where the displays sit relative to each other, like
// Windows' display arrangement. Drag a display; on release it snaps to the
// nearest side of the main display (the laptop's) and niri moves it
// (`niri msg output … position set`, live; "Save display layout" keeps it).
//
// With physical crossing on (our niri fork; Settings → Mouse), displays are
// drawn at their real size in mm, since that's how the pointer crosses
// between them. The offset along the shared edge is then mm at the average
// mm-per-pixel of the two, the same rule niri uses (Niri::physical_crossing).
// Off, they're drawn by logical pixels.
Rectangle {
    id: root

    property bool physical: Settings.values["pointer.physical-crossing"] ?? true
    property var outputs: []    // [{ name, label, internal, x, y, w, h, mmW, mmH }] (enabled only)
    readonly property var main: outputs.find(o => o.internal) ?? outputs[0] ?? null

    implicitHeight: 250
    radius: 16
    color: Qt.alpha(Colors.surfaceText, 0.08)
    visible: outputs.length > 1

    function refresh() { query.running = true; }
    Component.onCompleted: refresh()

    Process {
        id: query
        command: ["niri", "msg", "-j", "outputs"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const o = JSON.parse(text);
                    root.outputs = Object.values(o).filter(x => x.logical).map(x => ({
                        name: x.name,
                        label: x.name.startsWith("eDP") ? "Built-in" : ([x.make, x.model].filter(v => v && v !== "Unknown").join(" ") || x.name),
                        internal: x.name.startsWith("eDP"),
                        x: x.logical.x, y: x.logical.y, w: x.logical.width, h: x.logical.height,
                        mmW: x.physical_size?.[0] ?? 0, mmH: x.physical_size?.[1] ?? 0
                    })).sort((a, b) => b.internal - a.internal || a.name.localeCompare(b.name));
                } catch (e) { console.warn("arrange: " + e); }
            }
        }
    }
    Process { id: setter; onExited: refreshTimer.restart() }
    Timer { id: refreshTimer; interval: 300; onTriggered: root.refresh() }
    // Pick up changes made elsewhere (scale, on/off, plugging in).
    Timer { interval: 2500; running: true; repeat: true; onTriggered: if (!setter.running) root.refresh() }

    // ---- geometry in "layout units": mm when physical, else logical px ----
    function usePhys(o) { return physical && o.mmW > 0 && o.mmH > 0; }
    function physOk() { return outputs.every(o => usePhys(o)); }
    function size(o) { return physOk() ? { w: o.mmW, h: o.mmH } : { w: o.w, h: o.h }; }
    // mm per logical px along one axis, averaged over two outputs.
    function kAvg(a, b, horizontalEdge) {
        return horizontalEdge ? (a.mmW / a.w + b.mmW / b.w) / 2 : (a.mmH / a.h + b.mmH / b.h) / 2;
    }
    // Which side of the main display `o` is on, from niri's layout.
    function sideOf(o) {
        const m = main;
        if (o.x >= m.x + m.w - 1) return "right";
        if (o.x + o.w <= m.x + 1) return "left";
        if (o.y >= m.y + m.h - 1) return "below";
        return "above";
    }
    // Layout-unit rect of every output, the main one at 0,0.
    function layoutRects() {
        const m = main;
        if (!m) return [];
        const ms = size(m);
        return outputs.map(o => {
            const s = size(o);
            if (o === m) return { o, x: 0, y: 0, w: s.w, h: s.h };
            const side = sideOf(o);
            const vertEdge = side === "left" || side === "right";   // shared edge is vertical
            const k = physOk() ? kAvg(m, o, !vertEdge) : 1;
            const along = vertEdge ? (o.y - m.y) * k : (o.x - m.x) * k;
            if (side === "right") return { o, x: ms.w, y: along, w: s.w, h: s.h };
            if (side === "left") return { o, x: -s.w, y: along, w: s.w, h: s.h };
            if (side === "below") return { o, x: along, y: ms.h, w: s.w, h: s.h };
            return { o, x: along, y: -s.h, w: s.w, h: s.h };
        });
    }

    readonly property var rects: { outputs; physical; return layoutRects(); }
    // Fit everything with room to drag around.
    readonly property var view: {
        if (!rects.length) return { s: 1, ox: 0, oy: 0 };
        let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
        for (const r of rects) {
            x0 = Math.min(x0, r.x); y0 = Math.min(y0, r.y);
            x1 = Math.max(x1, r.x + r.w); y1 = Math.max(y1, r.y + r.h);
        }
        const pad = 0.35;
        const bw = (x1 - x0) * (1 + pad), bh = (y1 - y0) * (1 + pad);
        const s = Math.min((width - 40) / bw, (height - 56) / bh);
        return { s, ox: width / 2 - (x0 + x1) / 2 * s, oy: (height - 24) / 2 - (y0 + y1) / 2 * s };
    }

    // Snap a dropped display (layout units, top-left) to the main display
    // and move it there in niri.
    function drop(r, lx, ly) {
        const m = main, ms = size(m), o = r.o;
        const cx = lx + r.w / 2 - ms.w / 2, cy = ly + r.h / 2 - ms.h / 2;
        const horiz = Math.abs(cx) / (ms.w + r.w) >= Math.abs(cy) / (ms.h + r.h);
        const side = horiz ? (cx > 0 ? "right" : "left") : (cy > 0 ? "below" : "above");
        // Keep at least a fifth of the smaller edge shared.
        const vertEdge = horiz;
        const minShare = Math.min(vertEdge ? ms.h : ms.w, vertEdge ? r.h : r.w) * 0.2;
        let along = vertEdge ? ly : lx;
        along = Math.max(-(vertEdge ? r.h : r.w) + minShare, Math.min(along, (vertEdge ? ms.h : ms.w) - minShare));
        const k = physOk() ? kAvg(m, o, !vertEdge) : 1;
        const alongPx = Math.round(along / k);
        let x, y;
        if (side === "right") { x = m.x + m.w; y = m.y + alongPx; }
        else if (side === "left") { x = m.x - o.w; y = m.y + alongPx; }
        else if (side === "below") { x = m.x + alongPx; y = m.y + m.h; }
        else { x = m.x + alongPx; y = m.y - o.h; }
        // Keep everything at non-negative coordinates.
        const pos = outputs.map(p => p === o ? { n: p.name, x, y } : { n: p.name, x: p.x, y: p.y });
        const dx = -Math.min(...pos.map(p => p.x)), dy = -Math.min(...pos.map(p => p.y));
        Ui.quiet(2500);
        setter.command = ["sh", "-c", pos.map(p =>
            `niri msg output '${p.n}' position set ${p.x + dx} ${p.y + dy}`).join(" && ")];
        setter.running = true;
    }

    Repeater {
        model: root.rects

        Rectangle {
            id: mon
            required property var modelData
            readonly property bool isMain: modelData.o === root.main
            readonly property real homeX: root.view.ox + modelData.x * root.view.s
            readonly property real homeY: root.view.oy + modelData.y * root.view.s
            x: homeX; y: homeY
            width: modelData.w * root.view.s
            height: modelData.h * root.view.s
            radius: 8
            z: drag.pressed ? 2 : 1
            color: drag.pressed || drag.containsMouse && !isMain ? Qt.alpha(Colors.primary, 0.28) : Qt.alpha(Colors.primary, 0.16)
            border.width: 2
            border.color: drag.pressed ? Colors.primary : Qt.alpha(Colors.primary, 0.5)
            Behavior on x { enabled: !drag.pressed; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            Behavior on y { enabled: !drag.pressed; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

            Column {
                anchors.centerIn: parent
                width: parent.width - 12
                MaterialIcon {
                    anchors.horizontalCenter: parent.horizontalCenter
                    icon: mon.modelData.o.internal ? "laptop" : "desktop_windows"
                    size: 20
                    color: Colors.primary
                }
                Label { width: parent.width; horizontalAlignment: Text.AlignHCenter; text: mon.modelData.o.label; font.pixelSize: 12 }
                Label {
                    width: parent.width; horizontalAlignment: Text.AlignHCenter; secondary: true; font.pixelSize: 11
                    text: root.physOk() ? Math.round(Math.hypot(mon.modelData.o.mmW, mon.modelData.o.mmH) / 25.4) + "″" : mon.modelData.o.w + "×" + mon.modelData.o.h
                }
            }

            MouseArea {
                id: drag
                anchors.fill: parent
                enabled: !mon.isMain
                hoverEnabled: true
                cursorShape: mon.isMain ? Qt.ArrowCursor : (pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor)
                drag.target: mon
                drag.threshold: 2
                onReleased: {
                    root.drop(mon.modelData, (mon.x - root.view.ox) / root.view.s, (mon.y - root.view.oy) / root.view.s);
                    mon.x = Qt.binding(() => mon.homeX);
                    mon.y = Qt.binding(() => mon.homeY);
                }
            }
        }
    }

    Label {
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        anchors.margins: 12
        secondary: true
        font.pixelSize: 12
        text: root.physOk() ? "Drag a display to where it sits on your desk · drawn at real size"
                            : "Drag a display to where it sits on your desk"
    }
}
