import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Common
import qs.Services
import qs.Widgets

// Power menu: a centred panel with up to six buttons, floating over the
// desktop like the launcher.
// Keys: L lock, E log out, Z sleep, S shut down, R reboot,
// W reboot into Windows; Esc closes. Each button's command, and whether it
// shows, is on the settings window's Power page.
//   qs ipc call powermenu toggle    (the control center's power button too)
Scope {
    id: root

    property bool shown: false

    // One centred panel at a time: opening this one closes the others.
    onShownChanged: {
        if (shown)
            Popouts.centerPanel = "powermenu";
        else if (Popouts.centerPanel === "powermenu")
            Popouts.centerPanel = "";
    }
    Connections {
        target: Popouts
        function onCenterPanelChanged() {
            if (root.shown && Popouts.centerPanel !== "powermenu")
                root.shown = false;
        }
    }

    readonly property var allButtons: [
        {
            "icon": "lock",
            "text": "Lock",
            "key": "l",
            "shown": Settings.powerMenuShowLock,
            "run": () => Power.lock()
        },
        {
            "icon": "logout",
            "text": "Logout",
            "key": "e",
            "shown": Settings.powerMenuShowLogout,
            "run": () => Power.logout()
        },
        {
            "icon": "bedtime",
            "text": "Sleep",
            "key": "z",
            "shown": Settings.powerMenuShowSleep,
            "run": () => Power.sleep()
        },
        {
            "icon": "power_settings_new",
            "text": "Shutdown",
            "key": "s",
            "shown": Settings.powerMenuShowShutdown,
            "run": () => Power.shutdown()
        },
        {
            "icon": "restart_alt",
            "text": "Reboot",
            "key": "r",
            "shown": Settings.powerMenuShowReboot,
            "run": () => Power.restart()
        },
        {
            // Its logo is drawn below (WindowsLogo).
            "icon": "",
            "text": "Windows",
            "key": "w",
            "shown": Settings.powerMenuShowWindows,
            "run": () => Power.windows()
        }
    ]
    // Hidden buttons are gone, keys included; the card shrinks to fit the rest.
    readonly property var buttons: allButtons.filter(b => b.shown)

    function open() {
        if (!motion.mapped) {
            const screens = Array.from(Quickshell.screens);
            menuWindow.screen = screens.find(s => s.name === Niri.focusedOutput) ?? screens[0];
        }
        shown = true;
    }

    function choose(button) {
        shown = false;
        button.run();
    }

    Connections {
        target: Popouts
        function onPowerMenuRequested() {
            root.open();
        }
    }

    IpcHandler {
        target: "powermenu"

        function toggle(): void {
            if (root.shown)
                root.shown = false;
            else
                root.open();
        }
        function open(): void {
            root.open();
        }
        function close(): void {
            root.shown = false;
        }
    }

    PanelMotion {
        id: motion
        shown: root.shown
    }

    PanelWindow {
        id: menuWindow

        visible: motion.mapped
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        // Over the taskbar too, so a click there closes it.
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"

        WlrLayershell.namespace: "qstest:powermenu"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: root.shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        onVisibleChanged: {
            if (visible)
                applyBlur();
        }

        Item {
            // Follows the panel's open/close scaling, so the blur grows with it.
            Region {
                id: blurRegion
                x: panel.x + panel.width * (1 - panel.scale) / 2
                y: panel.y + panel.height * (1 - panel.scale) / 2
                width: panel.width * panel.scale
                height: panel.height * panel.scale
            }
        }

        Connections {
            target: Settings
            function onBlurChanged() {
                menuWindow.applyBlur();
            }
        }

        // niri's own blur, for when WallpaperBackdrop isn't drawing one.
        function applyBlur() {
            // Region.radius only exists in newer Quickshell builds.
            if ("radius" in blurRegion)
                blurRegion.radius = panel.radius;
            if (menuWindow.BackgroundEffect !== undefined)
                menuWindow.BackgroundEffect.blurRegion = Settings.blur && !Wallpaper.xrayBackdrop ? blurRegion : null;
        }

        Item {
            id: content

            anchors.fill: parent
            opacity: motion.progress
            focus: true

            Keys.onPressed: event => {
                if (event.key === Qt.Key_Escape) {
                    root.shown = false;
                    event.accepted = true;
                    return;
                }
                const button = root.buttons.find(b => b.key === event.text.toLowerCase());
                if (button) {
                    root.choose(button);
                    event.accepted = true;
                }
            }

            // A click outside the panel closes.
            MouseArea {
                anchors.fill: parent
                onClicked: root.shown = false
            }

            Rectangle {
                id: panel

                readonly property real pad: 16

                // Grows in from 95% like the launcher.
                scale: 0.95 + 0.05 * motion.progress
                x: Theme.snap((parent.width - width) / 2, menuWindow.devicePixelRatio)
                y: Theme.snap((parent.height - height) / 2, menuWindow.devicePixelRatio)
                width: grid.width + pad * 2
                height: grid.height + pad * 2
                radius: Theme.flyoutRadius
                color: backdrop.panelColor
                border.width: 1
                border.color: Theme.blurBorder

                WallpaperBackdrop {
                    id: backdrop
                    window: menuWindow
                    onActiveChanged: menuWindow.applyBlur()
                }

                // Swallow clicks between the buttons, so they don't close it.
                MouseArea {
                    anchors.fill: parent
                }

                Row {
                    id: grid

                    x: panel.pad
                    y: panel.pad
                    spacing: 8

                    Repeater {
                        model: root.buttons

                        delegate: Rectangle {
                            id: cell

                            required property var modelData

                            width: 112
                            height: 119
                            radius: Theme.cornerRadius / 1.5
                            // The launcher's selected row.
                            color: cellMouse.containsMouse ? Theme.withAlpha(Theme.primary, 0.18) : "transparent"

                            Column {
                                anchors.centerIn: parent

                                Item {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: 36
                                    height: 36

                                    MaterialIcon {
                                        visible: cell.modelData.icon !== ""
                                        name: cell.modelData.icon
                                        size: 36
                                        color: Theme.surfaceText
                                    }

                                    WindowsLogo {
                                        anchors.centerIn: parent
                                        visible: cell.modelData.icon === ""
                                        size: 36
                                        color: Theme.surfaceText
                                    }
                                }

                                StyledText {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    topPadding: 27
                                    text: cell.modelData.text
                                    color: Theme.surfaceText
                                    font.pixelSize: 14
                                }
                            }

                            MouseArea {
                                id: cellMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.choose(cell.modelData)
                            }
                        }
                    }
                }
            }
        }
    }
}
