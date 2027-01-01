import QtQuick
import Quickshell
import Quickshell.Widgets
import qs.Common
import qs.Services
import qs.Widgets

// What one screen of the lock shows, straight on the blurred wallpaper with no
// card: the date and time, below them the user and the password field, the
// battery bottom left and power buttons bottom right.
//
// Sizes and places are the mockup's, for taylorpc's screen (1536x960 logical
// pixels). px() scales them to this screen, so the lock looks the same on any.
// Settings.lockScale makes the two groups in the middle bigger or smaller:
// each grows from its own centre (at()), so both stay where they are. The
// corners don't follow it.
Item {
    id: root

    // The Lock scope: password, state, colours and actions, shared by every screen.
    required property var lock
    // Off for the copy that fades in and out (Lock.qml): it shows the lock
    // as it stands, without replaying the dots' typing animations.
    property bool animated: true
    // The wallpaper. The preview's surface, hidden nearly all the time, turns
    // this off so it holds no copy of the picture (Lock.qml).
    property bool showBackground: true

    readonly property var colors: lock.colors
    // The smaller ratio, like CSS's vmin, so a wider or narrower screen
    // doesn't push anything off it. 1 until the surface has a size: a font
    // size of 0 makes Qt print a warning.
    readonly property real unit: width > 0 && height > 0 ? Math.min(width / 1536, height / 960) : 1
    // Kept to what fits without the two groups meeting, whatever
    // settings.json says.
    readonly property real groupScale: Math.max(0.5, Math.min(1.5, Number(Settings.lockScale) || 1))
    // The groups' centres, down the mockup's 960.
    readonly property real clockCentre: 229
    readonly property real userCentre: 681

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
    // The same for what's in the two groups.
    function sized(size) {
        return px(size * groupScale);
    }
    function sizedFont(size) {
        return fontPx(size * groupScale);
    }
    // Where the mockup's y is on this screen, for a group with this centre.
    function at(y, centre) {
        return Theme.snap(height / 2 + (centre - 480 + (y - centre) * groupScale) * unit, dpr);
    }
    function centredX(itemWidth) {
        return Theme.snap((width - itemWidth) / 2, dpr);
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

    // Both lines are placed by their baseline, which no font moves.
    StyledText {
        x: root.centredX(width)
        y: root.at(159, root.clockCentre) - Theme.snap(baselineOffset, root.dpr)
        text: Qt.formatDate(clock.date, "dddd, MMMM d")
        color: root.colors.primary
        font.pixelSize: root.sizedFont(24)
    }

    StyledText {
        readonly property int digitSize: root.sizedFont(168)

        // Without the (negative) spacing after the last digit, so the digits are centred.
        x: root.centredX(width - font.letterSpacing)
        y: root.at(315, root.clockCentre) - Theme.snap(baselineOffset, root.dpr)
        // Qt's "h" is only 12-hour when "AP" is present, so format with it and drop it.
        text: Config.use24HourClock ? Qt.formatTime(clock.date, "HH:mm") : Qt.formatTime(clock.date, "h:mm AP").split(" ")[0]
        color: root.colors.primary
        // Inter's cut for large sizes.
        font.family: Theme.fontFamily === "Inter" ? "Inter Display" : Theme.fontFamily
        font.weight: Font.DemiBold
        font.pixelSize: digitSize
        font.letterSpacing: -0.035 * digitSize
    }

    ClippingRectangle {
        id: avatarFrame

        x: root.centredX(width + userName.anchors.leftMargin + userName.width)
        y: root.at(616, root.userCentre)
        width: root.sized(56)
        height: width
        radius: width / 2
        color: root.colors.avatar
        border.width: root.sized(1.5)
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
            font.pixelSize: root.sizedFont(22)
        }
    }

    StyledText {
        id: userName

        anchors.verticalCenter: avatarFrame.verticalCenter
        anchors.left: avatarFrame.right
        anchors.leftMargin: root.sized(16)
        width: Math.min(implicitWidth, root.width / 2)
        text: root.lock.userName
        color: root.colors.text
        font.pixelSize: root.sizedFont(28)
        elide: Text.ElideRight
    }

    Rectangle {
        id: field

        x: root.centredX(width)
        y: root.at(698, root.userCentre)
        width: root.sized(300)
        height: root.sized(48)
        radius: height / 2
        color: Qt.rgba(0.05, 0.05, 0.07, 0.42)
        border.width: Math.max(1 / root.dpr, root.px(1))
        border.color: Theme.withAlpha(root.colors.text, 0.28)

        // Where the dots go: up to the arrow.
        Item {
            id: entry

            anchors.left: parent.left
            anchors.leftMargin: root.sized(20)
            anchors.right: arrow.left
            anchors.rightMargin: root.sized(12)
            height: parent.height

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.lock.password === ""
                text: root.lock.fingerReady ? "Password or fingerprint" : "Password"
                color: Theme.withAlpha(root.colors.text, 0.78)
                font.pixelSize: root.sizedFont(16)
            }

            // One dot per character. They stay while the
            // password is checked. The newest fades in on Hyprland's
            // default curve, as hyprlock's did (fast, then a long tail),
            // and snaps to full when the next key comes.
            Item {
                id: dots

                readonly property real dotSize: root.sized(9)
                readonly property real step: root.sized(16)
                readonly property int count: root.lock.password.length
                // As many as fit. Past that a new dot pushes the others
                // left, and the oldest fades out before the field's edge.
                readonly property int maxShown: Math.max(1, Math.floor((entry.width + step - dotSize) / step))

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
            anchors.rightMargin: root.sized(6)
            anchors.verticalCenter: parent.verticalCenter
            width: root.sized(36)
            height: width
            radius: width / 2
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
                size: root.sizedFont(21)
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
        x: root.centredX(width)
        anchors.top: field.bottom
        anchors.topMargin: root.sized(14)
        visible: root.lock.message !== "" && root.lock.password === ""
        text: root.lock.message
        color: root.colors.error
        font.pixelSize: root.sizedFont(15)
    }

    // No spacing: the glyph brings its own.
    Row {
        id: battery

        visible: BatteryInfo.present
        x: root.px(32)
        y: root.height - root.px(24) - height
        height: root.px(40)

        MaterialIcon {
            anchors.verticalCenter: parent.verticalCenter
            name: BatteryInfo.icon
            size: root.fontPx(24)
            filled: true
            color: root.colors.primary
        }

        StyledText {
            anchors.verticalCenter: parent.verticalCenter
            text: Math.round(BatteryInfo.level) + "%"
            color: root.colors.primary
            font.pixelSize: root.fontPx(16)
        }
    }

    Row {
        id: powerButtons

        // The buttons are bigger than their icons, which are 36 from the edge.
        x: root.width - root.px(28) - width
        y: root.height - root.px(24) - height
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
                radius: height / 2
                icon: modelData.icon
                iconSize: root.fontPx(24)
                contentColor: root.colors.primary
                hoverColor: root.colors.hover
                onClicked: Quickshell.execDetached(["sh", "-c", modelData.command])

                WindowsLogo {
                    x: root.px(11.5)
                    y: root.px(11.5)
                    visible: powerButton.icon === ""
                    size: root.fontPx(24)
                    color: root.colors.primary
                }
            }
        }
    }
}
