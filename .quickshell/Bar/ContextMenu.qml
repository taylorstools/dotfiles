import QtQml
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import qs.Common
import qs.Services
import qs.Widgets

// The right-click menu, floating above the taskbar or beside the dock, opened
// through Popouts: the shell's own rows, or the menu a tray app sent (the app
// says what's in it, this draws it; a submenu replaces the menu, with a row
// to go back). Not a PopupWindow: niri's blur and WallpaperBackdrop both
// need a layer-shell window, so a popup's colour came out different from the
// bar's. This covers the whole screen, bar included, so a click anywhere else
// closes the menu.
Scope {
    id: root

    readonly property bool shown: Popouts.contextMenuScreen !== null

    // The tray app's menu and the submenus opened from it, the last one showing.
    property var trayPath: []
    readonly property var trayEntries: {
        const level = openers.count > 0 ? openers.objectAt(openers.count - 1) : null;
        return level?.children?.values ?? [];
    }

    onShownChanged: {
        if (shown) {
            window.screen = Popouts.contextMenuScreen;
            trayPath = Popouts.contextMenuHandle ? [Popouts.contextMenuHandle] : [];
        }
    }

    // One per level: letting go of a menu deletes its submenus. Kept through
    // the closing animation.
    Instantiator {
        id: openers
        model: motion.mapped ? root.trayPath.length : 0

        delegate: QsMenuOpener {
            required property int index
            menu: root.trayPath[index] ?? null
        }
    }

    // The app sends its menu when asked. If nothing comes (or it quits), don't
    // leave an empty window over the screen, taking every click.
    Timer {
        interval: 700
        running: root.shown && root.trayPath.length > 0 && root.trayEntries.length === 0
        onTriggered: Popouts.closeContextMenu()
    }

    function choose(entry) {
        if (entry.hasChildren) {
            trayPath = trayPath.concat([entry]);
            return;
        }
        entry.triggered();
        Popouts.closeContextMenu();
        Popouts.trayScreen = null;
    }

    // Keeps the window up until the closing animation is done.
    PanelMotion {
        id: motion
        shown: root.shown
    }

    PanelWindow {
        id: window

        visible: motion.mapped
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"

        WlrLayershell.namespace: "qstest:contextmenu"
        // Above the bar, which is on the Top layer.
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: root.shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        onVisibleChanged: {
            if (visible)
                applyBlur();
        }

        Item {
            Region {
                id: blurRegion
                x: panel.x
                y: panel.y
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

        function applyBlur() {
            // Region.radius only exists in newer Quickshell builds.
            if ("radius" in blurRegion)
                blurRegion.radius = panel.radius;
            if (window.BackgroundEffect !== undefined)
                window.BackgroundEffect.blurRegion = Settings.blur && !Wallpaper.xrayBackdrop ? blurRegion : null;
        }

        Shortcut {
            sequences: ["Escape"]
            enabled: root.shown
            onActivated: Popouts.closeContextMenu()
        }

        // A click outside the menu, with any button, closes it.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
            onClicked: Popouts.closeContextMenu()
        }

        Rectangle {
            id: panel

            readonly property real pad: Theme.spacingXS

            readonly property real wantedX: {
                switch (Popouts.contextMenuSide) {
                case "left":
                    return Popouts.contextMenuX - width;
                case "right":
                    return Popouts.contextMenuX;
                default:
                    return Popouts.contextMenuX - width / 2;
                }
            }
            readonly property real wantedY: Popouts.contextMenuSide === "top" ? Popouts.contextMenuY - height : Popouts.contextMenuY - height / 2

            // Kept on screen and clear of the taskbar, with the same gap it
            // floats above the taskbar with.
            x: Theme.snap(Math.max(Theme.spacingS, Math.min(wantedX, window.width - width - Theme.spacingS)))
            y: Theme.snap(Math.max(Theme.spacingS, Math.min(wantedY, window.height - Theme.barThickness - height - Theme.spacingS)))
            width: rows.width + pad * 2
            height: rows.height + pad * 2
            // Nothing to show until a tray app has sent its menu.
            visible: root.trayPath.length === 0 || root.trayEntries.length > 0
            radius: Theme.flyoutRadius
            color: backdrop.panelColor
            border.width: 1
            border.color: Theme.blurBorder

            // Fades and grows like the centred panels.
            opacity: motion.progress
            scale: 0.95 + 0.05 * motion.progress
            // No second click while it fades out: pinning would undo itself.
            enabled: root.shown

            // X-ray: the blurred wallpaper under the panel's colour.
            WallpaperBackdrop {
                id: backdrop
                window: window
                onActiveChanged: window.applyBlur()
            }

            // Swallows clicks so they don't close the menu.
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
            }

            Column {
                id: rows

                // Some of the app's rows have an icon or a tick: keep a place
                // for one in every row, so the text lines up.
                readonly property bool marks: root.trayEntries.some(e => e.icon !== "" || e.buttonType !== QsMenuButtonType.None)

                x: panel.pad
                y: panel.pad
                // As wide as the longest row, so every row's hover fills it.
                width: Theme.snap(Math.max(0, ...Array.from(children).map(c => c.implicitWidth ?? 0)))

                MenuRow {
                    visible: root.trayPath.length > 1
                    width: rows.width
                    icon: "arrow_back"
                    text: root.trayPath[root.trayPath.length - 1]?.text ?? ""
                    onClicked: root.trayPath = root.trayPath.slice(0, -1)
                }

                Repeater {
                    model: root.trayEntries

                    delegate: MenuRow {
                        required property var modelData
                        readonly property bool ticked: modelData.checkState === Qt.Checked

                        width: rows.width
                        separator: modelData.isSeparator
                        enabled: modelData.enabled
                        marked: rows.marks
                        icon: {
                            if (modelData.buttonType === QsMenuButtonType.RadioButton)
                                return ticked ? "radio_button_checked" : "radio_button_unchecked";
                            return modelData.buttonType === QsMenuButtonType.CheckBox && ticked ? "check" : "";
                        }
                        picture: icon === "" ? modelData.icon : ""
                        text: modelData.text
                        hasSubmenu: modelData.hasChildren
                        onClicked: root.choose(modelData)
                    }
                }

                Repeater {
                    model: Popouts.contextMenuItems

                    delegate: MenuRow {
                        required property var modelData
                        required property int index

                        width: rows.width
                        icon: modelData.icon ?? ""
                        text: modelData.text
                        // A row with no action is a label, like the dock's app name.
                        isLabel: !modelData.action
                        onClicked: {
                            Popouts.contextMenuItems[index].action();
                            Popouts.closeContextMenu();
                        }
                    }
                }
            }
        }
    }

    component MenuRow: Rectangle {
        id: menuRow

        property string icon
        property string text
        property bool isLabel: false
        // For tray apps' menus: a line, a picture from the app, room kept for
        // an icon, an arrow at the end.
        property bool separator: false
        property string picture: ""
        property bool marked: false
        property bool hasSubmenu: false

        signal clicked

        implicitWidth: separator ? 0 : line.implicitWidth + Theme.spacingS * 2 + (hasSubmenu ? arrow.width + Theme.spacingS : 0)
        height: separator ? 9 : (isLabel ? 24 : 32)
        // Follows the panel's corner, inside its padding.
        radius: Math.max(0, Theme.flyoutRadius - Theme.spacingXS)
        color: rowArea.containsMouse ? Theme.widgetHover : "transparent"

        Rectangle {
            visible: menuRow.separator
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: Theme.spacingS
            anchors.verticalCenter: parent.verticalCenter
            height: 1
            color: Theme.withAlpha(Theme.outline, 0.4)
        }

        MaterialIcon {
            id: arrow
            visible: menuRow.hasSubmenu
            anchors.right: parent.right
            anchors.rightMargin: Theme.spacingS
            anchors.verticalCenter: parent.verticalCenter
            name: "chevron_right"
            size: 16
            color: Theme.surfaceVariantText
        }

        Row {
            id: line

            visible: !menuRow.separator
            opacity: menuRow.enabled ? 1 : 0.45
            anchors.left: parent.left
            anchors.leftMargin: Theme.spacingS
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.spacingS

            Item {
                anchors.verticalCenter: parent.verticalCenter
                visible: menuRow.marked || menuRow.icon !== ""
                width: 16
                height: 16

                MaterialIcon {
                    visible: menuRow.icon !== ""
                    name: menuRow.icon
                    size: 16
                    color: Theme.surfaceVariantText
                }

                IconImage {
                    anchors.fill: parent
                    visible: menuRow.picture !== ""
                    source: menuRow.picture
                    asynchronous: true
                }
            }

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                text: menuRow.text
                color: menuRow.isLabel ? Theme.outline : Theme.widgetText
                font.pixelSize: Theme.fontSizeSmall
            }
        }

        MouseArea {
            id: rowArea
            anchors.fill: parent
            enabled: !menuRow.isLabel && !menuRow.separator
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: menuRow.clicked()
        }
    }
}
