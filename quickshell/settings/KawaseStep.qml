import QtQuick

// Settings > Glass preview (GlassStage.qml): one step of niri's dual Kawase blur.
// Draws `input` at `px` (physical pixels) with the down or up shader;
// `output` is the result. `dpr` = the screen's scale.
Item {
    id: st
    property real dpr: 1
    required property var input
    required property size px
    property size inPx
    property bool down: true
    property real offset: 1
    property bool used: true
    readonly property alias output: out
    ShaderEffect {
        id: fx
        width: st.px.width / st.dpr
        height: st.px.height / st.dpr
        visible: false
        property var source: st.input
        // Down: half a destination pixel; up: half a source pixel (as niri).
        property point halfPixel: st.down ? Qt.point(0.5 / st.px.width, 0.5 / st.px.height)
                                          : Qt.point(0.5 / st.inPx.width, 0.5 / st.inPx.height)
        property real offset: st.offset
        fragmentShader: Qt.resolvedUrl(st.down ? "../shaders/kawase_down.frag.qsb" : "../shaders/kawase_up.frag.qsb")
    }
    ShaderEffectSource {
        id: out
        sourceItem: fx
        hideSource: true
        live: st.used
        textureSize: st.px
        visible: false
    }
}
