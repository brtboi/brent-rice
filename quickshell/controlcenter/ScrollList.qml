import QtQuick
import "../components"

// Vertical list that caps its height and scrolls; keeps the keyboard-
// focused row in view (rows call ensureItemVisible on focus).
Flickable {
    id: root

    default property alias content: column.data
    property real maxHeight: 280
    property alias spacing: column.spacing

    implicitHeight: Math.min(column.implicitHeight, maxHeight)
    contentHeight: column.implicitHeight
    contentWidth: width
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    interactive: column.implicitHeight > maxHeight

    // Keyboard moves glide (ensureItemVisible); the wheel and touchpad are
    // SmoothScroll's, the shell's scrolling.
    Behavior on contentY { enabled: !scroller.busy; NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
    SmoothScroll { id: scroller; parent: root; anchors.fill: parent; z: 1; flick: root }

    function ensureItemVisible(item) {
        const p = item.mapToItem(column, 0, 0);
        if (p.y < contentY) contentY = p.y;
        else if (p.y + item.height > contentY + height) contentY = p.y + item.height - height;
    }

    Column {
        id: column
        width: root.width
        spacing: 2
    }
}
