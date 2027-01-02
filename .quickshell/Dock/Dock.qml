import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import qs.Common
import qs.Services
import qs.Widgets

// The dock: a vertical strip on the left
// (or right), pinned apps first, a dot per open window beside the icon, or one
// line along the whole icon for the focused app. Settings live on the settings window's Dock
// page.
//   click        launch, or focus (click again to step through its windows)
//   middle click open a new window
//   right click  new window, pin/unpin, close
// With auto-hide on it slides out of view and comes back when the pointer
// reaches its edge of the screen, and while niri's overview is open.
PanelWindow {
    id: root

    required property var modelData

    readonly property bool onLeft: Settings.dockPosition !== "right"
    readonly property real iconSize: Settings.dockIconSize
    readonly property real spacing: Settings.dockSpacing
    readonly property real border: Settings.dockBorder ? 1 : 0
    readonly property real dockWidth: iconSize + spacing * 2
    // Attached to the screen edge: the panel reaches this far past it, so its
    // corners and border on that side are off screen and it looks square
    // there, like the attached flyouts.
    readonly property real overshoot: Theme.flyoutRadius + 1

    // The app whose right-click menu is open, or "". It keeps the dock out
    // and the icon lit while the menu is up.
    property string menuApp: ""
    property bool hovering: false
    readonly property bool revealed: !Settings.dockAutoHide || hovering || menuApp !== "" || Niri.overviewOpen

    screen: modelData
    visible: Settings.dockEnabled
    anchors {
        top: true
        bottom: true
        left: onLeft
        right: !onLeft
    }
    implicitWidth: dockWidth + Theme.spacingS
    // Without auto-hide the dock keeps its space, like a bar.
    exclusionMode: ExclusionMode.Normal
    exclusiveZone: Settings.dockAutoHide ? 0 : dockWidth
    color: "transparent"

    // Only the dock itself takes input; while hidden, a thin strip along the
    // screen edge (the height of the dock) brings it back.
    mask: Region {
        item: root.revealed ? panel : edgeTrigger
    }

    WlrLayershell.namespace: "qstest:dock"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Compositor blur behind the dock (needs a recent Quickshell). Kept
    // inside the window: the panel reaches past the screen edge.
    Item {
        Region {
            id: blurRegion
            x: panel.x
            y: panel.y
            width: panel.width
            height: panel.height

            Region {
                intersection: Intersection.Intersect
                width: root.width
                height: root.height
            }
        }
    }

    function applyBlur() {
        // Region.radius only exists in newer Quickshell builds.
        if ("radius" in blurRegion)
            blurRegion.radius = panel.radius;
        if (root.BackgroundEffect !== undefined)
            root.BackgroundEffect.blurRegion = Settings.blur && !Wallpaper.xrayBackdrop ? blurRegion : null;
    }

    Component.onCompleted: applyBlur()
    onVisibleChanged: applyBlur()

    Connections {
        target: Settings
        function onBlurChanged() {
            root.applyBlur();
        }
    }

    Item {
        id: edgeTrigger
        x: root.onLeft ? 0 : parent.width - width
        y: panel.y
        width: 2
        height: panel.height
    }

    HoverHandler {
        onHoveredChanged: {
            if (hovered) {
                hideDelay.stop();
                root.hovering = true;
            } else {
                hideDelay.restart();
            }
        }
    }

    Timer {
        id: hideDelay
        interval: 400
        onTriggered: root.hovering = false
    }

    Rectangle {
        id: panel

        // X-ray: the blurred wallpaper under the panel's colour.
        WallpaperBackdrop {
            id: backdrop
            tint: Theme.barBackground
            window: root
            onActiveChanged: root.applyBlur()
        }

        // All the way out, not still sliding.
        readonly property bool settled: root.revealed && x === shownX
        readonly property real shownX: root.onLeft ? -root.overshoot : root.width - width + root.overshoot
        readonly property real hiddenX: root.onLeft ? -width : root.width

        x: root.revealed ? shownX : hiddenX
        anchors.verticalCenter: parent.verticalCenter
        width: root.dockWidth + root.overshoot
        height: column.implicitHeight + root.spacing * 2
        radius: Theme.flyoutRadius
        color: backdrop.panelColor
        // The Dock page's Border toggle turns it on; its colour is the panel
        // border from Settings > Appearance.
        border.width: root.border
        border.color: Theme.blurBorder

        Behavior on x {
            NumberAnimation {
                duration: Theme.animDuration
                easing.type: Easing.OutCubic
            }
        }

        Column {
            id: column

            // Clear of the strip past the screen edge.
            x: root.spacing + (root.onLeft ? root.overshoot : 0)
            y: root.spacing
            spacing: root.spacing

            Repeater {
                // Keyed by app id, so delegates (and their hover state) survive
                // windows opening and closing.
                model: ScriptModel {
                    values: DockApps.ids
                }

                delegate: Item {
                    id: app

                    required property string modelData
                    readonly property var item: DockApps.items[modelData] ?? null
                    readonly property var windows: item?.windows ?? []
                    readonly property bool focused: windows.some(w => w.id === Niri.focusedWindowId)
                    readonly property string name: Apps.nameFor(modelData)

                    width: root.iconSize
                    height: root.iconSize

                    Rectangle {
                        anchors.centerIn: parent
                        width: root.iconSize + 6
                        height: root.iconSize + 6
                        radius: Theme.cornerRadius / 1.5
                        color: appMouse.containsMouse || root.menuApp === app.modelData ? Theme.widgetHover : "transparent"
                    }

                    IconImage {
                        id: icon
                        anchors.fill: parent
                        source: Apps.iconFor(app.modelData)
                        asynchronous: true
                    }

                    MaterialIcon {
                        anchors.centerIn: parent
                        visible: icon.status !== Image.Ready
                        name: "apps"
                        size: root.iconSize * 0.8
                        color: Theme.surfaceVariantText
                    }

                    // Running dots in the padding between the icon and the
                    // screen edge, as circles. For the focused app one line as
                    // long as the icon looks (most have a clear margin) takes
                    // their place: there's no room for dots beside it.
                    Column {
                        readonly property real dot: Math.max(4, root.iconSize * 0.1)

                        x: root.onLeft ? -(root.spacing + dot) / 2 : root.iconSize + (root.spacing - dot) / 2
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.spacingXXS

                        Repeater {
                            model: Math.min(app.windows.length, 3)

                            delegate: Rectangle {
                                required property int index
                                readonly property real dot: Math.max(4, root.iconSize * 0.1)

                                visible: index === 0 || !app.focused
                                width: dot
                                height: app.focused && index === 0 ? Theme.snap(root.iconSize * 0.85) : dot
                                radius: dot / 2
                                color: app.focused && index === 0 ? Theme.primary : Theme.surfaceVariantText

                                Behavior on height {
                                    NumberAnimation {
                                        duration: Theme.animShort
                                    }
                                }
                            }
                        }
                    }

                    MouseArea {
                        id: appMouse
                        anchors.fill: parent
                        anchors.margins: -root.spacing / 2
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton)
                                root.openMenu(app.modelData, app.mapToItem(null, 0, app.height / 2).y);
                            else if (mouse.button === Qt.MiddleButton)
                                DockApps.launch(app.modelData);
                            else
                                DockApps.activate(app.modelData);
                        }
                    }

                    // Waits for the slide: a tooltip is a window of its own,
                    // and building one drops frames.
                    Tooltip {
                        target: app
                        side: root.onLeft ? "right" : "left"
                        gap: Theme.spacingS
                        text: app.name
                        shown: appMouse.containsMouse && root.menuApp === "" && panel.settled
                    }
                }
            }
        }
    }

    // Right-click menu floating beside the dock, centred on the icon
    // (`centerY`; this window starts at the top of the screen).
    function openMenu(appId, centerY) {
        const windowCount = DockApps.items[appId]?.windows.length ?? 0;
        const pinned = DockApps.isPinned(appId);
        const rows = [
            {
                text: Apps.nameFor(appId)
            }
        ].concat(DockApps.launchRows(appId), [
            {
                icon: pinned ? "keep_off" : "keep",
                text: pinned ? "Unpin from dock" : "Pin to dock",
                action: () => DockApps.togglePin(appId)
            }
        ]);
        if (windowCount > 0)
            rows.push({
                icon: "close",
                text: windowCount > 1 ? "Close " + windowCount + " windows" : "Close",
                action: () => DockApps.closeAll(appId)
            });
        menuApp = appId;
        // dockWidth is the part of the panel that's on screen.
        const gap = dockWidth + Theme.spacingS;
        Popouts.openContextMenuBeside(screen, onLeft ? "right" : "left", onLeft ? gap : screen.width - gap, centerY, rows);
    }

    Connections {
        target: Popouts
        function onContextMenuScreenChanged() {
            if (Popouts.contextMenuScreen === null)
                root.menuApp = "";
        }
    }
}
