import QtQuick
import Quickshell
import Quickshell.Widgets
import qs.Common
import qs.Services
import qs.Widgets

// What one screen of the lock shows, styled like the shell's other panels:
// the blurred wallpaper, a card with the date, time, user and password field,
// the battery bottom left and power buttons bottom right.
//
// The two corner cards follow the flyouts' settings: attached to the screen's
// corners or floating off them (Settings.attachPanels), with a border when
// floating, and attached only with Settings.attachedPanelBorder. All three
// cards take the flyouts' corner radius.
//
// Sizes are the mockup's, for taylorpc's screen (1536x960 logical pixels).
// px() takes 90% of them (`shrink`) and scales that to this screen, so the lock
// looks the same on any. The radius is a setting, so it's left as it is.
Item {
    id: root

    // The Lock scope: password, state, colours and actions, shared by every screen.
    required property var lock
    // The ShellScreen it's on: the cards line their acrylic up with it.
    property var screen: null
    // Off for the copy that fades in and out (Lock.qml): it shows the lock
    // as it stands, without replaying the dots' typing animations.
    property bool animated: true
    // The wallpaper. The preview's surface, hidden nearly all the time, turns
    // this off so it holds no copy of the picture (Lock.qml).
    property bool showBackground: true

    readonly property var colors: lock.colors
    // Everything's size next to the mockup's, which was too big on screen.
    readonly property real shrink: 0.9
    // The smaller ratio, like CSS's vmin, so a wider or narrower screen
    // doesn't push anything off it. 1 until the surface has a size: a font
    // size of 0 makes Qt print a warning.
    readonly property real unit: width > 0 && height > 0 ? shrink * Math.min(width / 1536, height / 960) : 1

    // Screen pixels per logical pixel, from the window: the screen's own
    // (Theme.dpr) can be the scale rounded up, 2 for 1.875.
    readonly property real dpr: Window.window?.devicePixelRatio ?? Theme.dpr

    // In whole screen pixels, so edges are sharp and borders even.
    function px(size) {
        return Theme.snap(size * unit, dpr);
    }
    function fontPx(size) {
        return Math.max(1, Math.round(size * unit));
    }

    // Keyboard goes to the field; it's invisible, the dots below show it.
    function focusInput() {
        input.forceActiveFocus();
    }

    SystemClock {
        id: clock
        precision: SystemClock.Seconds
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
    }

    // The same background as the overview. A new one while
    // locked (the auto-change runs under the lock) fades in once the colours
    // are ready too, and the Lock fades the colours with it.
    BlurredWallpaper {
        anchors.fill: parent
        active: root.showBackground
        // The first frame must have it; a cache hit, normally (Backdrop.qml).
        asynchronous: false
        hold: root.lock.holdBackground
        fadeDuration: root.lock.backgroundFadeDuration
        onFading: root.lock.backgroundFading()
    }

    LockCard {
        id: main

        readonly property real pad: root.px(32)
        readonly property real restHeight: root.px(368)
        readonly property bool showMessage: root.lock.message !== "" && root.lock.password === ""

        surface: root
        // Centred without the message, which adds to the bottom: nothing
        // above it moves.
        x: root.px((root.width / root.unit - 440) / 2)
        y: root.px((root.height / root.unit - 368) / 2)
        width: root.px(440)
        height: restHeight + (showMessage ? root.px(30) : 0)

        Behavior on height {
            enabled: root.animated
            NumberAnimation {
                duration: Theme.animDuration
                easing.type: Easing.OutCubic
            }
        }

        StyledText {
            x: main.pad
            y: root.px(32)
            width: main.width - main.pad * 2
            height: root.px(28)
            text: Qt.formatDate(clock.date, "dddd, MMMM d")
            color: root.colors.primary
            font.pixelSize: root.fontPx(22)
            elide: Text.ElideRight
        }

        StyledText {
            // The digits' own margin, taken back so they line up with the rest.
            x: main.pad - root.px(2)
            y: root.px(64)
            height: root.px(104)
            // Qt's "h" is only 12-hour when "AP" is present, so format with it and drop it.
            text: Config.use24HourClock ? Qt.formatTime(clock.date, "HH:mm") : Qt.formatTime(clock.date, "h:mm AP").split(" ")[0]
            color: root.colors.text
            // Inter's cut for large sizes.
            font.family: Theme.fontFamily === "Inter" ? "Inter Display" : Theme.fontFamily
            font.weight: Font.Light
            font.pixelSize: root.fontPx(104)
            font.letterSpacing: -2 * root.unit
        }

        ClippingRectangle {
            id: avatarFrame

            x: main.pad
            y: root.px(212)
            width: root.px(48)
            height: width
            radius: width / 2
            color: root.colors.avatar
            border.width: 1
            border.color: root.colors.primary

            // As in the control center: AccountsService first, then ~/.face.
            // The preview's surface always exists and keeps the picture in
            // Qt's cache, so a new lock surface has it in its first frame.
            // The size is fixed because the cache goes by it.
            Image {
                id: avatar

                property int candidate: 0
                readonly property var candidates: ["/var/lib/AccountsService/icons/" + Quickshell.env("USER"), Quickshell.env("HOME") + "/.face"]

                anchors.fill: parent
                asynchronous: !root.lock.showing
                source: candidate < candidates.length ? "file://" + candidates[candidate] : ""
                sourceSize.width: 128
                sourceSize.height: 128
                fillMode: Image.PreserveAspectCrop
                mipmap: true
                onStatusChanged: {
                    if (status === Image.Error)
                        candidate++;
                }
            }

            StyledText {
                anchors.centerIn: parent
                visible: avatar.status !== Image.Ready
                text: root.lock.userName.charAt(0)
                color: root.colors.primary
                font.pixelSize: root.fontPx(18)
            }
        }

        StyledText {
            anchors.verticalCenter: avatarFrame.verticalCenter
            x: avatarFrame.x + avatarFrame.width + root.px(16)
            width: main.width - main.pad - x
            text: root.lock.userName
            color: root.colors.text
            font.pixelSize: root.fontPx(20)
            elide: Text.ElideRight
        }

        // The other panels' field (Widgets/InputField.qml), a size up.
        Rectangle {
            id: field

            x: main.pad
            y: root.px(284)
            width: main.width - main.pad * 2
            height: root.px(52)
            radius: Theme.cornerRadius / 1.5
            color: root.colors.field
            border.width: 1
            border.color: root.colors.primary

            MaterialIcon {
                id: padlock
                x: root.px(18)
                anchors.verticalCenter: parent.verticalCenter
                name: "lock"
                size: root.fontPx(22)
                color: root.colors.variantText
            }

            // Where the dots go: from the padlock to the arrow.
            Item {
                id: entry

                anchors.left: padlock.right
                anchors.leftMargin: root.px(12)
                anchors.right: arrow.left
                anchors.rightMargin: root.px(12)
                height: parent.height

                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.lock.password === ""
                    text: "Password"
                    color: Theme.withAlpha(root.colors.text, 0.6)
                    font.pixelSize: root.fontPx(16)
                }

                // One dot per character, half a dot apart. They stay while the
                // password is checked. The newest fades in on Hyprland's
                // default curve, as hyprlock's did (fast, then a long tail),
                // and snaps to full when the next key comes.
                Item {
                    id: dots

                    readonly property real dotSize: root.px(10)
                    readonly property real step: dotSize * 1.5
                    readonly property int count: root.lock.password.length
                    // As many as fit. Past that a new dot pushes the others
                    // left, and the oldest fades out before the padlock.
                    readonly property int maxShown: Math.max(1, Math.floor((entry.width + dotSize * 0.5) / step))

                    function restX(n) {
                        return -Math.max(0, n - maxShown) * step;
                    }

                    // 1 within the row's place, down to 0 one dot's step outside it.
                    function edgeFade(dotX) {
                        const outside = Math.max(-dotX, dotX - (maxShown - 1) * step);
                        return Math.max(0, Math.min(1, 1 - outside / step));
                    }

                    // At rest, plus `glideOffset` while the row glides after a
                    // key. Only a key moves it: when this lock screen is new
                    // its field has no width yet, and animating x itself would
                    // glide the dots in once the width arrived.
                    x: restX(count) + glideOffset
                    anchors.verticalCenter: parent.verticalCenter
                    height: dotSize

                    property real glideOffset: 0
                    property int lastCount: 0

                    Component.onCompleted: lastCount = count
                    onCountChanged: {
                        // An emptied field (a wrong password) starts afresh.
                        if (count === 0) {
                            glide.stop();
                            glideOffset = 0;
                        } else if (root.animated) {
                            glideOffset += restX(lastCount) - restX(count);
                            glide.restart();
                        }
                        lastCount = count;
                    }

                    NumberAnimation {
                        id: glide
                        target: dots
                        property: "glideOffset"
                        to: 0
                        duration: 1200
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: [0.05, 0.9, 0.1, 1.05, 1, 1]
                    }

                    Repeater {
                        model: dots.count

                        delegate: Rectangle {
                            required property int index
                            property real appear: root.animated ? 0 : 1

                            x: index * dots.step
                            width: dots.dotSize
                            height: width
                            radius: width / 2
                            color: root.colors.text
                            opacity: dots.edgeFade(dots.x + x) * (index < dots.count - 1 ? 1 : Math.min(1, appear))

                            NumberAnimation on appear {
                                running: root.animated
                                from: 0
                                to: 1
                                duration: 1300
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: [0.05, 0.9, 0.1, 1.05, 1, 1]
                            }
                        }
                    }
                }
            }

            // Same as Enter. Dimmed while the password is being checked.
            Rectangle {
                id: arrow

                anchors.right: parent.right
                anchors.rightMargin: root.px(8)
                anchors.verticalCenter: parent.verticalCenter
                width: root.px(44)
                height: root.px(36)
                radius: Theme.cornerRadius / 2
                color: arrowMouse.containsMouse ? Theme.withAlpha(root.colors.primary, 0.85) : root.colors.primary
                opacity: root.lock.authState === "checking" ? 0.5 : 1

                Behavior on opacity {
                    enabled: root.animated
                    NumberAnimation {
                        duration: 150
                    }
                }

                MaterialIcon {
                    anchors.centerIn: parent
                    name: "arrow_forward"
                    size: root.fontPx(22)
                    color: root.colors.onPrimary
                }

                MouseArea {
                    id: arrowMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.lock.submit()
                }
            }

            TextInput {
                id: input

                opacity: 0
                width: 1
                height: 1
                focus: true
                echoMode: TextInput.Password
                // Nothing to edit while it's being checked: the dots stay put.
                readOnly: root.lock.authState === "checking"
                text: root.lock.password
                onTextEdited: root.lock.password = text
                onAccepted: root.lock.submit()
                // Clears the field; closes the preview.
                Keys.onEscapePressed: {
                    if (root.lock.previewing)
                        root.lock.previewing = false;
                    else
                        root.lock.password = "";
                }
            }
        }

        // Goes once typing starts again.
        StyledText {
            x: main.pad
            y: root.px(348)
            width: main.width - main.pad * 2
            height: root.px(18)
            visible: main.showMessage
            text: root.lock.message
            color: root.colors.error
            font.pixelSize: root.fontPx(14)
            elide: Text.ElideRight
        }
    }

    // The corner cards. Attached, they reach `overshoot` past the screen's
    // edges like the flyouts do, so only the free corner is rounded and only
    // the free sides show a border; their content keeps clear of that strip.
    readonly property bool attached: Theme.attachPanels
    readonly property real overshoot: Theme.flyoutOvershoot
    readonly property real cornerMargin: attached ? -overshoot : px(16 / shrink)
    readonly property real cornerPad: px(attached ? 8 : 5)
    readonly property real cornerHeight: px(40) + cornerPad * 2 + overshoot

    LockCard {
        id: batteryCard

        readonly property real pad: root.px(root.attached ? 24 : 20)

        surface: root
        visible: BatteryInfo.present
        outlined: Theme.edgePanelBorder
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        anchors.margins: root.cornerMargin
        width: battery.width + pad * 2 + root.overshoot
        height: root.cornerHeight

        // No spacing: the glyph brings its own.
        Row {
            id: battery

            x: root.overshoot + batteryCard.pad
            y: root.cornerPad
            height: root.px(40)

            MaterialIcon {
                anchors.verticalCenter: parent.verticalCenter
                name: BatteryInfo.icon
                size: root.fontPx(22)
                filled: true
                color: root.colors.variantText
            }

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                text: Math.round(BatteryInfo.level) + "%"
                color: root.colors.variantText
                font.pixelSize: root.fontPx(16)
            }
        }
    }

    LockCard {
        id: powerCard

        surface: root
        outlined: Theme.edgePanelBorder
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: root.cornerMargin
        width: powerButtons.width + root.cornerPad * 2 + root.overshoot
        height: root.cornerHeight

        Row {
            id: powerButtons

            x: root.cornerPad
            y: root.cornerPad
            spacing: root.px(8)

            Repeater {
                model: [
                    {
                        "icon": "bedtime",
                        "command": "systemctl suspend"
                    },
                    {
                        "icon": "power_settings_new",
                        "command": "systemctl poweroff"
                    },
                    {
                        "icon": "restart_alt",
                        "command": "systemctl reboot"
                    },
                    {
                        // Restart into Windows: its logo is drawn below.
                        "icon": "",
                        "command": "$HOME/scripts/refind_boot-to-windows.sh"
                    }
                ]

                delegate: IconButton {
                    id: powerButton

                    required property var modelData

                    implicitHeight: root.px(40)
                    radius: Theme.cornerRadius / 1.5
                    icon: modelData.icon
                    iconSize: root.fontPx(24)
                    contentColor: root.colors.text
                    hoverColor: root.colors.hover
                    onClicked: Quickshell.execDetached(["sh", "-c", modelData.command])

                    WindowsLogo {
                        x: root.px(11.5)
                        y: root.px(11.5)
                        visible: powerButton.icon === ""
                        size: root.fontPx(24)
                        color: root.colors.text
                    }
                }
            }
        }
    }
}
