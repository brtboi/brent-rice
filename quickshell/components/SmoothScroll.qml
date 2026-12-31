import QtQuick
import "../services"

// The shell's one way of scrolling: put one over a Flickable / ListView /
// GridView (`SmoothScroll { flick: list }`, as a sibling on top, same area)
// and it takes the wheel and touchpad from Qt's own scrolling, which is
// slow and steppy. Clicks and hover go straight through to what's under it.
//
//  - Mouse wheel (no scroll phase; it may still carry a pixelDelta, and a
//    hi-res wheel sends a click as several 15-unit steps): 80 px per click
//    (120 units, ~4 lines like Firefox), smoothed over 120 ms, no momentum;
//    fast spins add up.
//  - Touchpad (begin/update/end phases): follows the fingers 1:1 (from
//    angleDelta, which keeps the fractions pixelDelta rounds away); new
//    contact stops a fling at once; on lift, a short fling that slows by
//    0.5 % of its speed per ms (Firefox's apz.fling_friction is 0.2 %: a
//    longer glide) until under 0.02 px/ms. Fingers resting on the touchpad
//    stop it too (niri fork's TouchpadHoldStarted: Qt can't see holds).
//
// Nothing to scroll (content fits): the wheel passes on to what's behind,
// e.g. the page around a short list.
MouseArea {
    id: root

    property Flickable flick: null
    // Scrolling right now (a glide, a fling or fingers on the touchpad), for
    // a list's own contentY animations to stay out of the way.
    readonly property bool busy: wheelGlide.running || fling.running || fingersUp.running

    acceptedButtons: Qt.NoButton      // only the wheel
    onWheel: e => root.handleWheel(e)

    readonly property real minY: flick ? flick.originY - flick.topMargin : 0
    readonly property real maxY: flick ? Math.max(minY, flick.originY + flick.contentHeight + flick.bottomMargin - flick.height) : 0
    function clampY(y) { return Math.max(minY, Math.min(maxY, y)); }
    function stop() { wheelGlide.stop(); fling.stop(); recent = []; }

    NumberAnimation { id: wheelGlide; target: root.flick; property: "contentY"; duration: 120; easing.type: Easing.OutQuad }
    property var recent: []          // [ms, dy] of recent touchpad moves
    property real flingV: 0          // px/ms, > 0 = toward the bottom
    FrameAnimation {
        id: fling
        onTriggered: {
            const dt = Math.min(50, frameTime * 1000);
            const y = root.clampY(root.flick.contentY + root.flingV * dt);
            if (y === root.flick.contentY) { stop(); return; }   // hit an end
            root.flick.contentY = y;
            root.flingV *= Math.pow(1 - 0.005, dt);
            if (Math.abs(root.flingV) < 0.02) stop();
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
    Connections {
        target: Niri
        function onTouchpadHold() { fling.stop(); root.recent = []; }
    }
    // In case the end-of-scroll event never comes.
    Timer { id: fingersUp; interval: 150; onTriggered: root.startFling() }

    function handleWheel(e) {
        if (!flick || maxY <= minY) { e.accepted = false; return; }
        const phase = e.phase ?? 0;          // Qt.NoScrollPhase = mouse wheel
        if (phase === Qt.NoScrollPhase) {
            fling.stop();
            const from = wheelGlide.running ? wheelGlide.to : flick.contentY;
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
            flick.contentY = clampY(flick.contentY + dy);
            recent = recent.concat([[Date.now(), dy]]).slice(-16);
            fingersUp.restart();
        }
        e.accepted = true;
    }
}
