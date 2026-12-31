import QtQuick
import "../services"

// A number you can type (Settings rows, next to their sliders). Clicking it
// selects everything, so typing replaces the value; Enter (or a short pause
// in typing) applies it, Esc puts the old one back. No up/down arrows.
// `percent` shows 0.5 as "50" with a % after it.
Rectangle {
    id: nf

    property real value: 0
    property int decimals: 0
    property bool percent: false
    property string suffix: ""
    property real min: -1e9
    property real max: 1e9
    signal edited(real v)

    readonly property string unit: percent ? "%" : suffix
    function fmt(v) { return percent ? String(Math.round(v * 100)) : Number(v).toFixed(decimals); }
    function commit() {
        const x = parseFloat(input.text.replace(",", ".").replace("−", "-"));
        if (isNaN(x)) return;
        let v = percent ? x / 100 : x;
        v = Math.max(min, Math.min(max, v));
        const k = percent ? 100 : Math.pow(10, decimals);
        v = Math.round(v * k) / k;
        if (v !== value) nf.edited(v);
    }

    implicitWidth: Math.max(64, input.contentWidth + unitLabel.implicitWidth + 24)
    implicitHeight: 30
    radius: 8
    color: input.activeFocus ? Colors.fixed.surfaceContainerHighest : Colors.fixed.surfaceContainerHigh
    border.width: input.activeFocus ? 1.5 : 0
    border.color: Colors.primary

    TextInput {
        id: input
        anchors.left: parent.left
        anchors.leftMargin: 10
        anchors.right: unitLabel.left
        anchors.rightMargin: 2
        anchors.verticalCenter: parent.verticalCenter
        horizontalAlignment: TextInput.AlignRight
        color: Colors.fixed.surfaceText
        selectionColor: Qt.alpha(Colors.primary, 0.4)
        selectedTextColor: Colors.fixed.surfaceText
        font.family: Theme.font
        font.pixelSize: 13
        font.features: { "tnum": 1 }
        selectByMouse: true
        inputMethodHints: Qt.ImhFormattedNumbersOnly
        text: nf.fmt(nf.value)
        // Click: select it all (after the click has placed the cursor).
        onActiveFocusChanged: {
            if (activeFocus) Qt.callLater(selectAll);
            else { nf.commit(); text = Qt.binding(() => nf.fmt(nf.value)); }
        }
        onTextEdited: typing.restart()
        Keys.onReturnPressed: { typing.stop(); nf.commit(); selectAll(); }
        Keys.onEnterPressed: { typing.stop(); nf.commit(); selectAll(); }
        Keys.onEscapePressed: { typing.stop(); text = nf.fmt(nf.value); focus = false; }
    }
    Timer { id: typing; interval: 700; onTriggered: nf.commit() }
    Text {
        id: unitLabel
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        text: nf.unit
        color: Colors.fixed.surfaceVariantText
        font.family: Theme.font
        font.pixelSize: 13
    }
}
