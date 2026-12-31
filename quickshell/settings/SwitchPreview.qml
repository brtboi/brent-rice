import Quickshell
import QtQuick
import "../services"
import "SwitchCurves.js" as Curves

// Settings > Animations: a small screen playing the workspace switch the way
// the niri fork draws it (src/layout/monitor.rs, TrackFrame): each workspace
// is offset, scaled, cropped, faded and tilted with the same perspective
// math, over the (still) wallpaper. Two made-up workspaces of windows:
// `goingUp` false switches from the top one to the one below.
Item {
    id: root

    property var anim: ({})
    property real progress: 0          // 0..1 through the switch
    property bool goingUp: false
    property string wallpaper: ""
    // Logical width of the real screen, for corner radii in px.
    readonly property real screenW: Quickshell.screens.length ? Quickshell.screens[0].width : 1755

    implicitHeight: width * 10 / 16
    clip: true

    // ---- niri's math ----
    function frame(t, p, flip) {
        t = t ?? {};
        const s = t.start ?? 0, e = t.end ?? 1;
        const local = e <= s ? (p >= s ? 1 : 0) : Math.max(0, Math.min(1, (p - s) / (e - s)));
        const k = Curves.curve(t.curve ?? "ease-out-cubic", local);
        const v = (pair, d) => { const a = pair ?? d; return a[0] + (a[1] - a[0]) * k; };
        const dir = flip ? -1 : 1;
        let top = v(t["crop-top"], [0, 0]), bottom = v(t["crop-bottom"], [0, 0]);
        if (flip) [top, bottom] = [bottom, top];
        const c = x => Math.max(0, Math.min(1, x));
        return {
            dx: v(t["move-x"], [0, 0]) * width,
            dy: v(t["move-y"], [0, 0]) * height * dir,
            scale: v(t.scale, [1, 1]),
            scaleX: v(t["scale-x"], [1, 1]),
            scaleY: v(t["scale-y"], [1, 1]),
            opacity: c(v(t.opacity, [1, 1])),
            radius: Math.max(0, v(t["corner-radius"], [0, 0])),
            tiltX: v(t["tilt-x"], [0, 0]) * Math.PI / 180 * dir,
            tiltY: v(t["tilt-y"], [0, 0]) * Math.PI / 180,
            crop: [c(top), c(bottom), c(v(t["crop-left"], [0, 0])), c(v(t["crop-right"], [0, 0]))],
        };
    }
    // workspace_to_output as a 4x4 (z unused): scale around the center,
    // tilt with the camera `focal` away, move.
    function matrix(f) {
        const w = width, h = height, kx = f.scale * f.scaleX, ky = f.scale * f.scaleY;
        const cx = w / 2 + f.dx, cy = h / 2 + f.dy;
        const fo = (anim.perspective ?? 1.5) * Math.max(w, h);
        const sa = Math.sin(f.tiltX), ca = Math.cos(f.tiltX);
        const sb = Math.sin(f.tiltY), cb = Math.cos(f.tiltY);
        // Rows of the projection, acting on (X, Y, 1), X/Y centered and scaled.
        const P = [[fo * cb + cx * sb, fo * sa * sb - cx * sa * cb, cx * fo],
                   [cy * sb, fo * ca - cy * sa * cb, cy * fo],
                   [sb, -sa * cb, fo]];
        const r = P.map(([a, b, c]) => [a * kx, b * ky, c - a * kx * w / 2 - b * ky * h / 2]);
        return Qt.matrix4x4(r[0][0], r[0][1], 0, r[0][2],
                            r[1][0], r[1][1], 0, r[1][2],
                            0, 0, 1, 0,
                            r[2][0], r[2][1], 0, r[2][2]);
    }

    function onTop(leaving) {
        return leaving ? (anim.outgoing?.["on-top"] ?? false) : (anim.incoming?.["on-top"] ?? true);
    }
    readonly property var outFrame: frame(anim.outgoing, progress, goingUp && (anim["flip-going-up"] ?? true))
    readonly property var inFrame: frame(anim.incoming, progress, goingUp && (anim["flip-going-up"] ?? true))

    // ---- drawing ----
    Rectangle { anchors.fill: parent; color: Colors.fixed.surfaceContainerLowest }
    Image {
        anchors.fill: parent
        source: root.wallpaper
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        sourceSize.width: 900
    }

    // Top workspace: two columns; bottom one: a wide window and a narrow one.
    Workspace {
        id: top
        layout: [[0.03, 0.06, 0.45, 0.9], [0.52, 0.06, 0.45, 0.42], [0.52, 0.54, 0.45, 0.42]]
        tint: Colors.primary
        readonly property bool leaving: !root.goingUp
        f: leaving ? root.outFrame : root.inFrame
        z: root.onTop(leaving) ? 2 : 1
    }
    Workspace {
        id: bottom
        layout: [[0.03, 0.06, 0.62, 0.9], [0.68, 0.06, 0.29, 0.9]]
        tint: Colors.tertiary
        readonly property bool leaving: root.goingUp
        f: leaving ? root.outFrame : root.inFrame
        z: root.onTop(leaving) ? 2 : 1
    }

    // A workspace: its windows (rectangles at fractions of the screen),
    // cropped, then transformed as a whole. Its outline (rounded like
    // corner-radius) shows the workspace's edges.
    component Workspace: Item {
        id: ws
        property var layout: []
        property color tint
        property var f: ({ crop: [0, 0, 0, 0], opacity: 1, radius: 0, scale: 1, scaleX: 1, scaleY: 1 })
        width: root.width
        height: root.height
        visible: f.opacity > 0 && f.scale > 0 && f.scaleX > 0 && f.scaleY > 0 && f.crop[0] + f.crop[1] < 1 && f.crop[2] + f.crop[3] < 1
        opacity: f.opacity
        transform: Matrix4x4 { matrix: root.matrix(ws.f) }

        Item {
            id: cropBox
            x: ws.f.crop[2] * ws.width
            y: ws.f.crop[0] * ws.height
            width: Math.max(0, (1 - ws.f.crop[2] - ws.f.crop[3]) * ws.width)
            height: Math.max(0, (1 - ws.f.crop[0] - ws.f.crop[1]) * ws.height)
            clip: true
            Rectangle {
                anchors.fill: parent
                radius: ws.f.radius * root.width / root.screenW
                color: Qt.alpha(ws.tint, 0.10)
                border.width: 1.5
                border.color: Qt.alpha(ws.tint, 0.55)
            }
            Repeater {
                model: ws.layout
                Rectangle {
                    required property var modelData
                    x: modelData[0] * ws.width - cropBox.x
                    y: modelData[1] * ws.height - cropBox.y
                    width: modelData[2] * ws.width
                    height: modelData[3] * ws.height
                    radius: 6
                    color: Qt.tint(Colors.fixed.surfaceContainer, Qt.alpha(ws.tint, 0.18))
                    border.width: 1
                    border.color: Qt.alpha(ws.tint, 0.5)
                    // Title-bar-ish strip and a few lines of "text".
                    Rectangle { x: 8; y: 8; width: parent.width * 0.4; height: 6; radius: 3; color: Qt.alpha(ws.tint, 0.7) }
                    Column {
                        x: 8; y: 22; spacing: 6
                        Repeater {
                            model: Math.max(0, Math.floor((parent.parent.height - 30) / 12))
                            Rectangle { required property int index; width: (parent.parent.width - 16) * (0.5 + 0.4 * ((index * 7) % 5) / 4); height: 4; radius: 2
                                        color: Qt.alpha(Colors.fixed.surfaceText, 0.18) }
                        }
                    }
                }
            }
        }
    }
}
