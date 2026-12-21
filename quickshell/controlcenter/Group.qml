import QtQuick
import QtQuick.Layouts

// A submenu bubble: a Tile (frosted glass + rim light, like the home page's
// tiles) holding a column of rows. Submenus are just these bubbles over the
// control center's blur, no outer card.
Tile {
    default property alias content: col.data
    property alias spacing: col.spacing

    Layout.fillWidth: true
    implicitHeight: col.implicitHeight + 12

    ColumnLayout {
        id: col
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 6
        spacing: 2
    }
}
