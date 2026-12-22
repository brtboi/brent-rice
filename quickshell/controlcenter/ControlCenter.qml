import Quickshell
import Quickshell.Wayland
import QtQuick
import "../components"
import "../services"

// macOS-style control center that drops down under the bar's top-right.
//
// One layer surface covering the screen *below* the bar (so the bar stays
// clickable while it's open): clicks outside the panel close it. The whole
// reveal/retract is a GPU animation of the panel's clip height; the surface
// itself is only resized on open and close (it stays mapped at 1x1 while
// closed so opening never waits on creation).
//
// The panel is a blurred pane with no dark tint (just a hint of light),
// reaching a margin past what's on it: the home page's light frosted
// tiles, or a submenu (Wi-Fi, Bluetooth, ...) as one card like a big tile.
// Pages slide all the way across, clipped to the pane. The blur is niri's,
// live the whole time: BackgroundEffect asks niri to blur the pane's area,
// following the clip.
//
// Keys: arrows move focus, Enter/Space activate, Left/Right adjust sliders,
// Esc goes back from a submenu or closes.
PanelWindow {
    id: win

    // One of these per screen (Variants in shell.qml); only the one on the
    // target screen opens. Moving a single window between screens instead
    // crashes Qt Wayland (QWaylandSurface::oldestEnteredScreen on a freed
    // screen), reliably when it opens on one monitor, then the other.
    required property var modelData
    readonly property var targetScreen: modelData
    readonly property bool here: (Quickshell.screens.find(s => s.name === Ui.ccOutput) ?? Quickshell.screens[0])?.name === modelData?.name
    readonly property bool isOpen: Ui.ccOpen && here
    readonly property int fullHeight: host.height
    readonly property bool shown: win.isOpen || progress > 0

    screen: targetScreen
    anchors { top: true; right: true }
    margins { top: Theme.barHeight }
    implicitWidth: shown ? (targetScreen?.width ?? 1) : 1
    implicitHeight: shown ? (targetScreen?.height ?? 1) - Theme.barHeight : 1
    mask: shown ? null : noInput
    Region { id: noInput }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-cc"
    WlrLayershell.keyboardFocus: win.isOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    visible: true

    // 0 = closed, 1 = open; drives the drop-down animation.
    property real progress: win.isOpen ? 1 : 0
    Behavior on progress {
        NumberAnimation {
            duration: win.isOpen ? 320 : 220
            easing.type: win.isOpen ? Easing.OutQuint : Easing.OutCubic
        }
    }

    // ---- page navigation ----
    property string page: "main"
    // The page being left: the only other page that slides (the ones in
    // between jump across hidden, instead of streaming through).
    property string prevPage: ""
    property string shownPage: "main"
    onPageChanged: { prevPage = shownPage; shownPage = page; Ui.ccPage = page; }
    readonly property var pageOrder: ["main", "wifi", "bluetooth", "sound", "power", "kdeconnect", "display"]
    property var openers: []           // focus to restore when going back

    function push(name) {
        openers = openers.concat([keys.Window.aciveFocusItem]);
        page = name;
        Qt.callLater(() => CcNav.focusFirst(pageItem(name)));
    }
    function pop() {
        if (page === "main") { close(); return; }
        const back = openers[openers.length - 1];
        openers = openers.slice(0, -1);
        page = "main";
        Qt.callLater(() => back ? back.forceActiveFocus() : CcNav.focusFirst(pageItem("main")));
    }
    function close() { Ui.closeCc(); }
    function pageItem(name) {
        return { main: mainPage, wifi: wifiPage.item, bluetooth: btPage.item, sound: soundPage.item,
                 power: powerPage.item, kdeconnect: kdePage.item, display: displayPage.item }[name] ?? mainPage;
    }

    Connections {
        target: Ui
        function onCcOpenChanged() {
            if (win.isOpen) {
                win.page = "main";
                win.openers = [];
                CcNav.keyboard = false;
                Qt.callLater(() => CcNav.focusFirst(mainPage));
                if (Ui.ccStartPage !== "main") win.push(Ui.ccStartPage);
            }
        }
        function onCcPageRequested(page) {
            if (!win.here) return;
            if (page === "main") { win.page = "main"; win.openers = []; Qt.callLater(() => CcNav.focusFirst(mainPage)); }
            else if (page !== win.page) win.push(page);
        }
    }

    // Two blurs, so only the tiles' is toned down (niri's max-brightness,
    // layer-rule quickshell-cc: light text stays readable over something
    // bright) while the pane around and between them keeps the full,
    // bright blur:
    //  * this surface blurs just behind the tiles (each one's rounded
    //    shape, clipped to the panel as it reveals and as pages slide);
    //  * `backdrop` below it blurs the whole panel area, reaching `feather`
    //    px past it. niri fades that in from its outer edge over a wider
    //    band (layer-rule `feather` on quickshell-cc-backdrop, our niri
    //    fork) that runs on into the pane.
    // Both are off for the last bit of a close, which is a fade.
    readonly property int feather: 130
    readonly property bool blurOn: win.shown && win.progress > 0.1

    property var tiles: []
    function addTile(t) { tiles = tiles.concat([t]); }
    function removeTile(t) { tiles = tiles.filter(x => x !== t); }
    Variants {
        id: tileRegions
        model: win.tiles
        // Plain rectangles: niri rounds each tile's blur itself, smoothly
        // (layer-rule region-corner-radius, our niri fork); a rounded
        // Region would be a staircase of rectangles, jagged over white.
        Region {
            required property var modelData
            item: modelData.visible ? modelData : null
        }
    }
    BackgroundEffect.blurRegion: Region {
        item: win.blurOn ? panel : null
        Region { intersection: Intersection.Intersect; regions: tileRegions.instances }
        // Rebuilt every frame of a page slide (the tiles' own geometry
        // doesn't change when their page moves): adds nothing itself.
        Region { x: Math.round(mainSlot.x); width: 0; height: 0 }
        // Never empty: niri treats an empty blur region as the whole
        // surface and saturates the entire screen, so "off" is 1x1 px.
        Region { width: 1; height: 1 }
    }

    PanelWindow {
        id: backdrop
        screen: win.targetScreen
        anchors { top: true; right: true }
        margins { top: Theme.barHeight }
        implicitWidth: win.implicitWidth
        implicitHeight: win.implicitHeight
        mask: Region {}
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        // Under the panel (which is on Overlay), above windows.
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "quickshell-cc-backdrop"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        visible: true

        Item {
            id: blurArea
            x: panel.x - win.feather
            y: panel.y - win.feather
            width: panel.width + win.feather * 2
            height: panel.height + win.feather * 2
        }
        BackgroundEffect.blurRegion: Region {
            item: win.blurOn ? blurArea : null
            width: 1; height: 1
        }
    }

    // Click outside the panel (below the bar) → close.
    MouseArea {
        anchors.fill: parent
        enabled: win.isOpen
        onClicked: win.close()
    }

    Item {
        id: keys
        anchors.fill: parent
        focus: true

        Keys.onPressed: e => {
            const dirs = { [Qt.Key_Left]: "left", [Qt.Key_Right]: "right", [Qt.Key_Up]: "up", [Qt.Key_Down]: "down" };
            if (e.key in dirs) {
                CcNav.move(win.pageItem(win.page), dirs[e.key]);
                e.accepted = true;
            } else if (e.key === Qt.Key_Escape) {
                win.pop();
                e.accepted = true;
            } else if (e.key === Qt.Key_Tab || e.key === Qt.Key_Backtab) {
                CcNav.keyboard = true;
            }
        }

        // Reveal: the panel's clip grows down from the bar (and retracts
        // up on close) with the glass and content inside it.
        Item {
            id: panel

            readonly property int margin: 12    // blurred pane around the tiles / card
            readonly property real eased: win.progress

            x: (win.targetScreen?.width ?? 0) - width - Theme.edgeMargin
            y: 4
            width: 360
            height: win.fullHeight * eased
            visible: win.shown
            clip: true
            // The last bit of the close (and first of the open) is a fade,
            // so no empty sliver of glass lingers.
            opacity: Math.min(1, win.progress * 4)

            // Swallow clicks so they don't reach the close-on-outside area.
            MouseArea { anchors.fill: parent }

            // The pane is only niri's blur (reaching `margin` past the tiles,
            // macOS style, with a feathered edge): nothing drawn here, so no
            // hard border and no tint.

            // Content fades in a touch behind the reveal.
            Item {
                width: parent.width
                height: win.fullHeight
                opacity: Math.min(1, win.progress * 1.4)

            Item {
                id: host
                readonly property var ccWin: win    // Tile registers here
                width: panel.width
                height: panel.margin * 2 + (win.page === "main" ? mainPage.implicitHeight
                      : (win.pageItem(win.page)?.implicitHeight ?? 0))
                Behavior on height { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }

                // Pages have a fixed left-to-right order (main first, then the
                // submenus as their icons sit in the bar: Wi-Fi, Bluetooth,
                // Sound, ...). Pages left of the current one wait one panel
                // width to the left, pages right of it to the right, so
                // opening Wi-Fi slides the whole home page out left as Wi-Fi
                // comes in from the right (no fade; the panel's clip cuts them).
                // Only the old and new page are shown while sliding.
                component PageSlot: Item {
                    property string name
                    readonly property bool current: win.page === name
                    readonly property int side: win.pageOrder.indexOf(name) < win.pageOrder.indexOf(win.page) ? -1 : 1
                    readonly property real away: parent.width + 24
                    width: parent.width
                    height: parent.height
                    x: current ? 0 : side * away
                    visible: current || (name === win.prevPage && Math.abs(x) < away - 0.5)
                    enabled: current
                    Behavior on x { NumberAnimation { duration: 340; easing.type: Easing.OutCubic } }
                }

                PageSlot {
                    id: mainSlot
                    name: "main"
                    MainPage { id: mainPage; x: panel.margin; y: panel.margin; width: host.width - panel.margin * 2; host: win }
                }

                // A submenu: its header and bubbles, straight on the blur.
                component SubPage: PageSlot {
                    id: sub
                    property alias source: loader.sourceComponent
                    property alias item: loader.item
                    // No card of its own: the page's bubbles (Group / Tile)
                    // sit straight on the blur, like the home page's tiles.
                    Loader {
                        id: loader
                        x: panel.margin
                        y: panel.margin
                        width: parent.width - panel.margin * 2
                        active: sub.current || sub.visible
                    }
                }

                SubPage {
                    id: wifiPage
                    name: "wifi"
                    source: Component { WifiPage { host: win } }
                }
                SubPage {
                    id: btPage
                    name: "bluetooth"
                    source: Component { BluetoothPage { host: win } }
                }
                SubPage {
                    id: soundPage
                    name: "sound"
                    source: Component { SoundPage { host: win } }
                }
                SubPage {
                    id: powerPage
                    name: "power"
                    source: Component { PowerPage { host: win } }
                }
                SubPage {
                    id: kdePage
                    name: "kdeconnect"
                    source: Component { KdeConnectPage { host: win } }
                }
                SubPage {
                    id: displayPage
                    name: "display"
                    source: Component { DisplayPage { host: win } }
                }
            }
            }
        }
    }
}
