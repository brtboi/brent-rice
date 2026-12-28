import QtQuick
import QtQuick.Effects
import QtQuick.Window
import "../components"
import "../services"

// Settings > Glass's preview: a light, a dark and a background glass card over a test
// background (rainbow, stripes, text, the wallpaper, white), inside the
// window. niri can't blur inside our own window, so each card redoes its
// material here the way niri does: its dual Kawase blur (same shaders,
// passes and offsets, in physical pixels: shaders/kawase_*.frag.in), its
// color math (shaders/material.frag.in = postprocess.frag: color boost,
// brightness cap/floor, grain), then the tint, outline and rim on top
// (Glass). Drag the cards around.
Rectangle {
    id: stage
    property string background: "rainbow"
    readonly property var backgrounds: [
        ["rainbow", "Rainbow"], ["stripes", "Stripes"], ["text", "Text"],
        ["wallpaper", "Wallpaper"], ["white", "White"],
    ]
    implicitHeight: 270
    radius: 18
    color: "black"
    clip: true
    // Rounded corners (clip alone cuts a plain rectangle).
    layer.enabled: true
    layer.effect: MultiEffect {
        maskEnabled: true
        maskSource: stageMask
        maskThresholdMin: 0.5
        maskSpreadAtMin: 1.0
    }
    Rectangle {
        id: stageMask
        width: stage.width
        height: stage.height
        radius: stage.radius
        visible: false
        layer.enabled: true
    }

    // Sticky over the page: clicks on it mustn't reach what's under it.
    MouseArea { anchors.fill: parent }

    // The test background, bigger than the stage so a card near the edge
    // still has something to blur.
    Item {
        id: pattern
        readonly property int pad: 120
        x: -pad
        y: -pad
        width: stage.width + pad * 2
        height: stage.height + pad * 2

        Item {
            anchors.fill: parent
            visible: stage.background === "rainbow"
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: "#ff3b30" }
                    GradientStop { position: 0.17; color: "#ff9500" }
                    GradientStop { position: 0.33; color: "#ffcc00" }
                    GradientStop { position: 0.5; color: "#34c759" }
                    GradientStop { position: 0.67; color: "#007aff" }
                    GradientStop { position: 0.83; color: "#5856d6" }
                    GradientStop { position: 1.0; color: "#ff2d55" }
                }
            }
            // Light at the top, dark at the bottom: every brightness.
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.75) }
                    GradientStop { position: 0.5; color: Qt.rgba(1, 1, 1, 0) }
                    GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.75) }
                }
            }
        }
        Item {
            anchors.fill: parent
            visible: stage.background === "stripes"
            clip: true
            Row {
                anchors.centerIn: parent
                rotation: 35
                Repeater {
                    model: 90
                    Rectangle {
                        required property int index
                        width: 18
                        height: pattern.width * 1.5
                        color: index % 2 ? "white" : "black"
                    }
                }
            }
        }
        Flow {
            anchors.fill: parent
            visible: stage.background === "text"
            Repeater {
                model: stage.background === "text" ? 320 : 0
                Rectangle {
                    required property int index
                    width: t.implicitWidth + 12
                    height: 22
                    color: ["#e57373", "#81c784", "#64b5f6", "#fff176", "#ba68c8", "#4dd0e1", "#ffb74d"][index % 7]
                    Text {
                        id: t
                        anchors.centerIn: parent
                        text: "WHITE TEXT " + parent.index
                        color: "white"
                        font.family: "monospace"
                        font.pixelSize: 13
                    }
                }
            }
        }
        Image {
            anchors.fill: parent
            visible: stage.background === "wallpaper"
            source: stage.background === "wallpaper" && Wallpaper.current ? "file://" + Wallpaper.current : ""
            fillMode: Image.PreserveAspectCrop
            sourceSize.width: 1600
            asynchronous: true
        }
        Rectangle {
            anchors.fill: parent
            visible: stage.background === "white"
            color: "white"
        }
    }

    readonly property real dpr: Screen.devicePixelRatio || 1

    component Card: Item {
        id: card
        required property string material
        readonly property var m: Materials.of(material)
        readonly property var info: Materials.names.find(n => n[0] === material) ?? ["", "", ""]
        width: Math.round((stage.width - 16 * 4) / 3)
        height: 172

        // niri's blur, step for step (render_helpers/blur.rs): radius ->
        // passes/offset exactly as scripts/settings.py's blur_strength();
        // only what's under the card is blurred, clamped at its edges.
        readonly property int passes: Math.min(6, Math.max(1, Math.round(Math.log2(Math.max(2, m.radius) / 3))))
        readonly property real offset: Math.round(Math.max(2, m.radius) / Math.pow(2, passes) * 100) / 100
        readonly property var pxs: {
            let w = Math.max(1, Math.round(width * stage.dpr)), h = Math.max(1, Math.round(height * stage.dpr));
            const r = [Qt.size(w, h)];
            for (let i = 0; i < 6; i++) { w = Math.max(1, Math.floor(w / 2)); h = Math.max(1, Math.floor(h / 2)); r.push(Qt.size(w, h)); }
            return r;
        }

        ShaderEffectSource {
            id: under
            sourceItem: pattern
            sourceRect: Qt.rect(card.x + pattern.pad, card.y + pattern.pad, card.width, card.height)
            textureSize: card.pxs[0]
            visible: false
        }
        KawaseStep { id: d1; dpr: stage.dpr; input: under; px: card.pxs[1]; offset: card.offset }
        KawaseStep { id: d2; dpr: stage.dpr; input: d1.output; px: card.pxs[2]; offset: card.offset; used: card.passes >= 2 }
        KawaseStep { id: d3; dpr: stage.dpr; input: d2.output; px: card.pxs[3]; offset: card.offset; used: card.passes >= 3 }
        KawaseStep { id: d4; dpr: stage.dpr; input: d3.output; px: card.pxs[4]; offset: card.offset; used: card.passes >= 4 }
        KawaseStep { id: d5; dpr: stage.dpr; input: d4.output; px: card.pxs[5]; offset: card.offset; used: card.passes >= 5 }
        KawaseStep { id: d6; dpr: stage.dpr; input: d5.output; px: card.pxs[6]; offset: card.offset; used: card.passes >= 6 }
        KawaseStep { id: u5; dpr: stage.dpr; down: false; input: d6.output; inPx: card.pxs[6]; px: card.pxs[5]; offset: card.offset; used: card.passes >= 6 }
        KawaseStep { id: u4; dpr: stage.dpr; down: false; input: card.passes === 5 ? d5.output : u5.output; inPx: card.pxs[5]; px: card.pxs[4]; offset: card.offset; used: card.passes >= 5 }
        KawaseStep { id: u3; dpr: stage.dpr; down: false; input: card.passes === 4 ? d4.output : u4.output; inPx: card.pxs[4]; px: card.pxs[3]; offset: card.offset; used: card.passes >= 4 }
        KawaseStep { id: u2; dpr: stage.dpr; down: false; input: card.passes === 3 ? d3.output : u3.output; inPx: card.pxs[3]; px: card.pxs[2]; offset: card.offset; used: card.passes >= 3 }
        KawaseStep { id: u1; dpr: stage.dpr; down: false; input: card.passes === 2 ? d2.output : u2.output; inPx: card.pxs[2]; px: card.pxs[1]; offset: card.offset; used: card.passes >= 2 }
        KawaseStep { id: u0; dpr: stage.dpr; down: false; input: card.passes === 1 ? d1.output : u1.output; inPx: card.pxs[1]; px: card.pxs[0]; offset: card.offset }

        // Then niri's color math (shaders/material.frag.in), rounded.
        ShaderEffect {
            anchors.fill: parent
            property var source: u0.output
            property real saturation: card.m.saturation
            property real maxBrightness: card.m.maxBrightness >= 1 ? 0 : card.m.maxBrightness
            property real minBrightness: card.m.minBrightness
            property real noise: card.m.noise
            property real radius: 22
            property size size: Qt.size(width, height)
            fragmentShader: Qt.resolvedUrl("../shaders/material.frag.qsb")
        }

        Glass {
            anchors.fill: parent
            radius: 22
            materialName: card.material
        }
        Column {
            x: 18
            y: 16
            width: parent.width - 36
            spacing: 8
            Row {
                spacing: 10
                Rectangle {
                    width: 30; height: 30; radius: 15
                    color: Colors.primary
                    MaterialIcon {
                        anchors.centerIn: parent
                        icon: card.info[2]
                        size: 17; fill: 1; color: Colors.primaryText
                    }
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: card.width - 36 - 40
                    Label { width: parent.width; text: card.info[1] }
                    Label { width: parent.width; text: "Secondary text"; secondary: true }
                }
            }
            Repeater {
                model: [["apps", "A row", false], ["search", "Selected", true]]
                Rectangle {
                    required property var modelData
                    width: parent.width
                    height: 40
                    radius: 12
                    color: modelData[2] ? Qt.alpha(Colors.surfaceContainerHighest, Theme.glassTileOpacity) : "transparent"
                    Row {
                        x: 10
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 10
                        MaterialIcon { icon: parent.parent.modelData[0]; size: 18; color: Colors.surfaceText }
                        Label { anchors.verticalCenter: parent.verticalCenter; width: card.width - 36 - 48; text: parent.parent.modelData[1] }
                    }
                }
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: drag.active ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            drag.target: card
            drag.minimumX: 0
            drag.maximumX: stage.width - card.width
            drag.minimumY: 0
            drag.maximumY: stage.height - card.height
        }
    }

    // Background picker, along the bottom.
    Row {
        z: 1
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 10
        spacing: 4
        Repeater {
            model: stage.backgrounds
            Rectangle {
                id: bg
                required property var modelData
                readonly property bool sel: stage.background === modelData[0]
                width: bgLabel.implicitWidth + 22
                height: 26
                radius: 13
                color: sel ? Colors.secondaryContainer : Qt.rgba(0, 0, 0, bgMouse.containsMouse ? 0.62 : 0.5)
                Label {
                    id: bgLabel
                    anchors.centerIn: parent
                    text: bg.modelData[1]
                    color: bg.sel ? Colors.secondaryContainerText : "white"
                }
                MouseArea {
                    id: bgMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: stage.background = bg.modelData[0]
                }
            }
        }
    }

    Card { material: "light"; x: 16; y: 16 }
    Card { material: "dark"; x: Math.round((stage.width - width) / 2); y: 16 }
    Card { material: "background"; x: stage.width - width - 16; y: 16 }
}
