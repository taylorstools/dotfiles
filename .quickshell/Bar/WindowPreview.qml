import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import qs.Common
import qs.Services
import qs.Widgets

// Windows-style previews over the taskbar: hovering an app shows a picture of
// its window (each of them, when apps are grouped) with the title and a close
// button. Click one to go to the window, middle click to close it.
//
// A preview only shows once its pictures are loaded: a hovered pill is
// `pendingPill` first, its cards made but hidden, and becomes `pill` when they
// are ready. Until then the last app's preview stays up, or nothing does.
//
// The pictures come from `grim -T <id>`: niri gives each window its own id as
// the identifier of its ext-foreign-toplevel handle. Quickshell's
// ScreencopyView can't do it (single windows only through a Hyprland protocol,
// and see SnippingTool.qml for its crash), and niri's screenshot-window action
// overwrites the clipboard. They're taken again every second while showing,
// written to $XDG_RUNTIME_DIR (memory, only readable by you) and deleted after.
Scope {
    id: root

    required property var screen
    // The running-app pill being previewed. It has `previewWindows` and
    // `previewX`, the middle of the pill on the screen. Kept while fading out.
    property Item pill: null
    property Item pendingPill: null
    property Item hoveredPill: null
    property bool open: false

    readonly property var windows: pill?.previewWindows ?? []
    readonly property var pendingWindows: pendingPill?.previewWindows ?? []
    readonly property bool shown: open && windows.length > 0

    readonly property string folder: Quickshell.env("XDG_RUNTIME_DIR") + "/qstest-previews-" + (screen?.name ?? "")

    // The picture fits in a box this wide and 5/8 as tall (Shell Settings >
    // Taskbar > Window preview size).
    readonly property real pictureSize: Math.max(160, Math.min(480, Number(Settings.windowPreviewSize) || 240))
    readonly property real maxPictureHeight: pictureSize * 5 / 8
    readonly property real cardPadding: Theme.spacingS
    readonly property real headerHeight: 24
    // Narrower when a group's windows wouldn't all fit across the screen.
    function maxPictureWidth(windowCount) {
        const room = (screen?.width ?? 1536) - Theme.spacingS * 4;
        return Math.max(60, Math.min(pictureSize, room / Math.max(1, windowCount) - cardPadding * 2));
    }

    function enter(item) {
        hoveredPill = item;
        hideDelay.stop();
        // Already showing one: go straight to the next.
        if (open)
            prepare(item);
        else
            openDelay.restart();
    }

    // The next pill can be entered before this one is left.
    function leave(item) {
        if (hoveredPill !== item)
            return;
        hoveredPill = null;
        pendingPill = null;
        openDelay.stop();
        hideDelay.restart();
    }

    function hide() {
        pendingPill = null;
        openDelay.stop();
        hideDelay.stop();
        open = false;
    }

    function prepare(item) {
        if (!item || Popouts.contextMenuScreen !== null)
            return;
        // Back on the app that's showing.
        if (open && item === pill) {
            pendingPill = null;
            return;
        }
        pendingPill = item;
        tooSlow.restart();
        Qt.callLater(showIfReady);
    }

    function showIfReady() {
        if (!pendingPill)
            return;
        for (const w of pendingWindows) {
            let ready = false;
            for (let i = 0; i < cardList.count; i++) {
                const card = cardList.itemAt(i);
                if (card?.modelData === w.id)
                    ready = card.ready;
            }
            if (!ready)
                return;
        }
        showPending();
    }

    // In this order the cards stay in the list throughout.
    function showPending() {
        pill = pendingPill;
        open = true;
        pendingPill = null;
    }

    // Short, because taking and loading the pictures takes about as long
    // again; long enough that sweeping across the bar takes none.
    Timer {
        id: openDelay
        interval: 200
        onTriggered: root.prepare(root.hoveredPill)
    }

    // Something's wrong with the pictures: show the app's icon instead.
    Timer {
        id: tooSlow
        interval: 1000
        onTriggered: {
            if (root.pendingPill)
                root.showPending();
        }
    }

    // Time to cross the gap between the taskbar and the preview.
    Timer {
        id: hideDelay
        interval: 250
        onTriggered: root.hide()
    }

    Connections {
        target: Popouts
        function onContextMenuScreenChanged() {
            if (Popouts.contextMenuScreen !== null)
                root.hide();
        }
    }

    Connections {
        target: Niri
        function onOverviewOpenChanged() {
            root.hide();
        }
    }

    Component.onCompleted: Quickshell.execDetached(["mkdir", "-p", "-m", "700", folder])

    // A little after closing, once the last grim is gone.
    Timer {
        interval: 1000
        running: !motion.mapped && root.pendingPill === null
        onTriggered: Quickshell.execDetached(["sh", "-c", 'rm -f -- "$1"/*.ppm', "sh", root.folder])
    }

    PanelMotion {
        id: motion
        shown: root.shown
    }

    // As wide as the screen, with the panel moving inside it, so going from
    // one app to the next doesn't resize a window. It reaches the bottom of
    // the screen, over the bar, but only the panel takes the pointer.
    PanelWindow {
        id: window

        screen: root.screen
        visible: motion.mapped && root.windows.length > 0
        anchors {
            left: true
            right: true
            bottom: true
        }
        exclusionMode: ExclusionMode.Ignore
        implicitHeight: Theme.wholeSize(Theme.barThickness + Theme.spacingS * 3 + root.cardPadding * 2 + root.headerHeight + Theme.spacingXS + root.maxPictureHeight)
        color: "transparent"
        mask: Region {
            item: panel
        }

        WlrLayershell.namespace: "qstest:preview"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        Item {
            Region {
                id: blurRegion
                x: panel.x
                y: panel.y + panel.rise
                width: panel.width
                height: panel.height
            }
        }

        Connections {
            target: Settings
            function onBlurChanged() {
                window.applyBlur();
            }
        }

        onVisibleChanged: applyBlur()

        function applyBlur() {
            // Region.radius only exists in newer Quickshell builds.
            if ("radius" in blurRegion)
                blurRegion.radius = panel.radius;
            if (window.BackgroundEffect !== undefined)
                window.BackgroundEffect.blurRegion = Settings.blur && !Wallpaper.xrayBackdrop ? blurRegion : null;
        }

        Rectangle {
            id: panel

            readonly property real rise: (1 - motion.progress) * 8

            // X-ray: the blurred wallpaper under the panel's colour.
            WallpaperBackdrop {
                id: backdrop
                window: window
                slideY: panel.rise
                onActiveChanged: window.applyBlur()
            }

            opacity: motion.progress
            transform: Translate {
                y: panel.rise
            }

            // Centred over the app, kept on screen.
            x: Theme.snap(Math.max(Theme.spacingS, Math.min((root.pill?.previewX ?? 0) - width / 2, parent.width - width - Theme.spacingS)))
            y: Theme.snap(parent.height - Theme.barThickness - Theme.spacingS - height)
            width: cards.implicitWidth + Theme.spacingXS * 2
            height: cards.implicitHeight + Theme.spacingXS * 2
            radius: Theme.flyoutRadius
            color: backdrop.panelColor
            border.width: 1
            border.color: Theme.blurBorder

            HoverHandler {
                onHoveredChanged: {
                    if (hovered)
                        hideDelay.stop();
                    else
                        hideDelay.restart();
                }
            }

            Row {
                id: cards
                x: Theme.spacingXS
                y: Theme.spacingXS

                Repeater {
                    id: cardList

                    // The app that's showing, and the one being prepared.
                    // Empty while closed, so each opening makes new cards and
                    // takes new pictures. Cards kept from last time reloaded
                    // their picture when the window came back, after its file
                    // had been deleted, and came up blank.
                    model: ScriptModel {
                        values: Array.from(new Set((motion.mapped ? root.windows : []).concat(root.pendingWindows).map(w => w.id)))
                    }

                    delegate: Rectangle {
                        id: card

                        required property var modelData
                        readonly property var info: Niri.windows[modelData] ?? null
                        readonly property string appId: info?.app_id ?? ""
                        readonly property var size: info?.layout?.window_size ?? [16, 9]
                        readonly property bool showing: root.windows.some(w => w.id === modelData)
                        readonly property real maxWidth: root.maxPictureWidth((showing ? root.windows : root.pendingWindows).length)
                        // Its picture is loaded, or there can't be one.
                        readonly property bool ready: image.loaded || grab.failed
                        onReadyChanged: Qt.callLater(root.showIfReady)

                        visible: showing
                        readonly property real fit: Math.min(maxWidth / size[0], root.maxPictureHeight / size[1], 1)

                        width: Theme.snap(Math.max(picture.width, Math.min(160, maxWidth)) + root.cardPadding * 2)
                        height: root.cardPadding * 2 + root.headerHeight + Theme.spacingXS + Theme.snap(root.maxPictureHeight)
                        radius: Math.max(0, Theme.flyoutRadius - Theme.spacingXS)
                        color: cardHover.hovered ? Theme.widgetHover : "transparent"

                        HoverHandler {
                            id: cardHover
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                            onClicked: mouse => {
                                if (mouse.button === Qt.MiddleButton) {
                                    Niri.closeWindow(card.modelData);
                                } else {
                                    Niri.focusWindow(card.modelData);
                                    root.hide();
                                }
                            }
                        }

                        IconImage {
                            id: icon
                            x: root.cardPadding
                            y: root.cardPadding + (root.headerHeight - height) / 2
                            implicitSize: 16
                            source: Apps.iconFor(card.appId)
                            asynchronous: true
                        }

                        StyledText {
                            anchors.left: icon.right
                            anchors.leftMargin: Theme.spacingS
                            anchors.right: closeButton.left
                            anchors.rightMargin: Theme.spacingXS
                            anchors.verticalCenter: icon.verticalCenter
                            text: card.info?.title || Apps.nameFor(card.appId)
                            textFormat: Text.PlainText
                            font.pixelSize: Theme.fontSizeSmall
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }

                        IconButton {
                            id: closeButton
                            anchors.right: parent.right
                            anchors.rightMargin: root.cardPadding
                            y: root.cardPadding
                            implicitHeight: root.headerHeight
                            icon: "close"
                            iconSize: 16
                            opacity: cardHover.hovered ? 1 : 0
                            onClicked: Niri.closeWindow(card.modelData)
                        }

                        ClippingRectangle {
                            id: picture

                            anchors.horizontalCenter: parent.horizontalCenter
                            y: root.cardPadding + root.headerHeight + Theme.spacingXS + Theme.snap((root.maxPictureHeight - height) / 2)
                            width: Theme.snap(card.size[0] * card.fit)
                            height: Theme.snap(card.size[1] * card.fit)
                            radius: Theme.cornerRadius / 2
                            color: Theme.surfaceContainerHigh

                            // If there's no picture.
                            IconImage {
                                anchors.centerIn: parent
                                visible: !image.loaded
                                implicitSize: Math.min(48, picture.height * 0.6)
                                source: icon.source
                                asynchronous: true
                            }

                            Image {
                                id: image

                                anchors.fill: parent
                                // Shrunk here, off the main thread: grim's own
                                // scaling takes two or three times as long.
                                sourceSize: Qt.size(Math.round(width * Theme.dpr), Math.round(height * Theme.dpr))
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: false
                                retainWhileLoading: true

                                // Stays true while the next picture loads.
                                property bool loaded: false
                                onStatusChanged: {
                                    if (status === Image.Ready)
                                        loaded = true;
                                    else if (status === Image.Error)
                                        loaded = false;
                                }
                                visible: loaded
                            }
                        }

                        // Two files in turn, so grim never writes the one
                        // being read.
                        Process {
                            id: grab

                            property int turn: 0
                            property bool failed: false
                            readonly property string file: root.folder + "/" + card.modelData + "-" + turn + ".ppm"

                            running: true
                            command: ["grim", "-t", "ppm", "-T", String(card.modelData), file]
                            onExited: code => {
                                failed = code !== 0;
                                if (code === 0) {
                                    image.source = "file://" + file;
                                    turn = 1 - turn;
                                }
                                again.start();
                            }
                        }

                        Timer {
                            id: again
                            interval: 1000
                            onTriggered: grab.running = true
                        }
                    }
                }
            }
        }
    }
}
