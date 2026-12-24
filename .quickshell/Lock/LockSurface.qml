import QtQuick
import Quickshell
import qs.Common
import qs.Services
import qs.Widgets

// What one screen of the lock shows, a copy of Taylor's hyprlock.conf
// (dot_config/hypr before the switch): the blurred wallpaper, date and time,
// the user, the password field, battery bottom left and power icons bottom
// right. Sizes are written as they were on the 2880x1800 laptop screen, in
// hyprlock's pixels and font points; hp() and fp() scale them to this screen,
// so the lock looks the same at any resolution or output scale.
Item {
    id: root

    // The Lock scope: password, state and actions are shared by every screen.
    required property var lock
    // Off for the copy that fades in and out (Lock.qml): it shows the lock
    // as it stands, without replaying the dots' typing animations.
    property bool animated: true
    // The wallpaper. The preview's surface, hidden nearly all the time, turns
    // this off so it holds no copy of the picture (Lock.qml).
    property bool showBackground: true

    // matugen's tertiary in the light and dark scheme ($light and $lighter
    // in hyprlock.conf), held back by the Lock while the wallpaper changes.
    readonly property color light: lock.light
    readonly property color lighter: lock.lighter
    // One pixel of the 2880x1800 screen on this one. The smaller ratio, like
    // CSS's vmin, so a wider or narrower screen doesn't push anything off it.
    // 1 until the surface has a size: a font size of 0 makes Qt print a warning.
    readonly property real unit: width > 0 && height > 0 ? Math.min(width / 2880, height / 1800) : 1

    // Screen pixels per logical pixel, from the window: the screen's own
    // (Theme.dpr) can be the scale rounded up, 2 for 1.875.
    readonly property real dpr: Window.window?.devicePixelRatio ?? Theme.dpr

    function hp(pixels) {
        return pixels * unit;
    }
    function fp(points) {
        return points * 4 / 3 * unit;
    }

    // Moves the date, time, user and field together so that, from the top of
    // the date's letters to the field's bottom edge, they're centred on the
    // screen. The percentages below are hyprlock's, before this shift.
    readonly property real contentShift: {
        const top = height * 0.23 + dateText.baselineOffset + dateInk.tightBoundingRect.y;
        const bottom = height * 0.75 + field.outlineWidth;
        return (height - top - bottom) / 2;
    }

    // "d" is as tall as the date gets, and every weekday has one.
    TextMetrics {
        id: dateInk
        font: dateText.font
        text: "d"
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

    // The same background as the overview and power menu. A new one while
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

    // Date: 42pt, top edge at 23% down.
    Text {
        id: dateText
        anchors.horizontalCenter: parent.horizontalCenter
        y: parent.height * 0.23 + root.contentShift
        text: Qt.formatDate(clock.date, "dddd, MMMM d")
        color: root.light
        font.family: "Inter Display"
        font.weight: Font.ExtraLight
        font.pixelSize: root.fp(42)
    }

    // Time: 180pt, top edge at 26% down.
    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        y: parent.height * 0.26 + root.contentShift
        // Qt's "h" is only 12-hour when "AP" is present, so format with it and drop it.
        text: Qt.formatTime(clock.date, "h:mm AP").split(" ")[0]
        color: root.lighter
        font.family: "Inter Display"
        font.weight: Font.ExtraLight
        font.pixelSize: root.fp(180)
    }

    // User: 48pt, bottom edge at 32% up.
    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        y: parent.height * 0.68 - height + root.contentShift
        text: "\uf2be   " + root.lock.userName
        color: root.lighter
        font.family: "Inter Display"
        font.weight: Font.ExtraLight
        font.pixelSize: root.fp(48)
    }

    // Password field: 460 x 84 on the 2880x1800 screen, the size of the boot
    // passphrase field (nixos/pkgs/plymouth-theme-minimal; change both), kept
    // in that shape on any other. Bottom edge at 25% up, not counting the 2px
    // outline, which fades from $lighter at the top to $light at the bottom.
    // Placed and sized in whole screen pixels, so the outline is even all
    // round; an anchor would round to whole logical pixels, which aren't.
    Item {
        id: field

        readonly property real outlineWidth: root.hp(2)

        x: Theme.snap((parent.width - width) / 2, root.dpr)
        y: Theme.snap(parent.height * 0.75 + outlineWidth - height + root.contentShift, root.dpr)
        width: Theme.snap(root.hp(460), root.dpr)
        height: Theme.snap(root.hp(84), root.dpr)

        Canvas {
            id: outline

            // Eases to check_color (rgb(800020) to rgb(D22B2B)) while the
            // password is being checked, and back. Only once a check has
            // taken a moment (Lock.showChecking): a right password, answered
            // at once, would otherwise flash red as if it were wrong.
            property real checking: root.lock.showChecking ? 1 : 0
            Behavior on checking {
                // Accepted: snap back rather than fade from red.
                enabled: !root.lock.unlocking
                NumberAnimation {
                    duration: 200
                }
            }
            onCheckingChanged: requestPaint()

            function mix(a, b, t) {
                return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, 1);
            }

            // A Canvas draws into a whole number of logical pixels, and the
            // field's size is rarely that: filling the field, its right edge
            // was cut off. So it's a little bigger than the field.
            readonly property size fieldSize: Qt.size(field.width, field.height)
            onFieldSizeChanged: requestPaint()
            width: Theme.wholeSize(field.width, root.dpr)
            height: Theme.wholeSize(field.height, root.dpr)
            onPaint: {
                const ctx = getContext("2d");
                ctx.reset();
                const w = field.outlineWidth;
                const r = (field.height - w) / 2;
                ctx.beginPath();
                ctx.roundedRect(w / 2, w / 2, field.width - w, field.height - w, r, r);
                ctx.fillStyle = Qt.rgba(0, 0, 0, 0.5);
                ctx.fill();
                const g = ctx.createLinearGradient(0, 0, 0, field.height);
                g.addColorStop(0, mix(root.lighter, Qt.color("#d22b2b"), checking));
                g.addColorStop(1, mix(root.light, Qt.color("#800020"), checking));
                ctx.lineWidth = w;
                ctx.strokeStyle = g;
                ctx.stroke();
            }
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            Connections {
                target: root
                function onLightChanged() {
                    outline.requestPaint();
                }
                function onLighterChanged() {
                    outline.requestPaint();
                }
                function onDprChanged() {
                    outline.requestPaint();
                }
            }
        }

        // "Password" with a lock while empty, "Try again" after a wrong one,
        // nothing while it's being checked.
        Row {
            anchors.centerIn: parent
            visible: root.lock.password === "" && root.lock.authState !== "checking"

            // Inter has no lock; this is the Nerd Font one hyprlock fell back to.
            Text {
                visible: root.lock.authState !== "failed"
                text: "\uf023"
                color: root.light
                font.family: "JetBrainsMono Nerd Font Mono"
                font.pixelSize: root.hp(28)
            }

            Text {
                text: root.lock.authState === "failed" ? "Try again" : "    Password"
                color: root.light
                font.family: "Inter"
                font.weight: Font.Light
                font.pixelSize: root.hp(28)
            }
        }

        // One dot per character, 20% of the field's height, half a dot apart.
        // They stay while the password is checked, as hyprlock's do. Matched
        // frame by frame to a recording of hyprlock: the newest dot fades in
        // on Hyprland's default curve (fast, then a long tail) and snaps to
        // full when the next key comes; the row glides to re-centre on the
        // same curve.
        Item {
            id: dots

            readonly property real dotSize: field.height * 0.2
            readonly property real step: dotSize * 1.5
            readonly property int count: root.lock.password.length

            // As many as fit, with the boot prompt's padding at both ends.
            // Past that the row stays put and scrolls: a new dot pushes the
            // others left, and the oldest fades out before the outline.
            readonly property int maxShown: Math.max(1, Math.floor((field.width - field.height * 0.34 * 2 + dotSize * 0.5) / step))
            // Left edge of a full row.
            readonly property real fullRowX: (field.width - maxShown * step + dotSize * 0.5) / 2

            // Where the row of `n` dots rests.
            function restX(n) {
                const shown = Math.min(n, maxShown);
                return (field.width - shown * step + dotSize * 0.5) / 2 - (n - shown) * step;
            }

            // 1 within a full row's place, down to 0 one dot's step outside it.
            function edgeFade(dotX) {
                const outside = Math.max(fullRowX - dotX, dotX - fullRowX - (maxShown - 1) * step);
                return Math.max(0, Math.min(1, 1 - outside / step));
            }

            // At rest, plus `glideOffset` while the row glides after a key.
            // Only a key moves it: when this lock screen is new its field has
            // no width yet, and animating x itself glided the dots in from
            // the left edge once the width arrived.
            x: restX(count) + glideOffset
            anchors.verticalCenter: parent.verticalCenter
            height: dotSize

            property real glideOffset: 0
            property int lastCount: 0

            Component.onCompleted: lastCount = count
            onCountChanged: {
                // Starts where the row was, then eases to its new place. An
                // emptied field (a wrong password) starts the next one afresh.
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
                    color: root.lighter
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

    // Battery: 32pt, left edge 47px in, bottom edge 34px up.
    Text {
        x: root.hp(47)
        y: parent.height - root.hp(34) - height
        text: root.lock.batteryText
        visible: BatteryInfo.present
        color: root.light
        font.family: "Inter Display"
        font.weight: Font.ExtraLight
        font.pixelSize: root.fp(32)
    }

    // Power icons, JetBrainsMono Nerd Font: right edges 290/210/130/50px in.
    Repeater {
        model: [
            {
                "glyph": "\uf28c",
                "size": 52,
                "right": 290,
                "bottom": 17,
                "command": "systemctl suspend"
            },
            {
                "glyph": "\u{f0425}",
                "size": 48,
                "right": 210,
                "bottom": 20,
                "command": "systemctl poweroff"
            },
            {
                "glyph": "\uead2",
                "size": 48,
                "right": 130,
                "bottom": 20,
                "command": "systemctl reboot"
            },
            {
                "glyph": "\u{f05b3}",
                "size": 48,
                "right": 50,
                "bottom": 20,
                "command": "$HOME/scripts/refind_boot-to-windows.sh"
            }
        ]

        delegate: Text {
            id: powerIcon

            required property var modelData

            x: root.width - root.hp(modelData.right) - width
            y: root.height - root.hp(modelData.bottom) - height
            text: modelData.glyph
            // Brightens under the pointer, like the power menu's icons.
            color: powerMouse.containsMouse ? root.lighter : root.light
            font.family: "JetBrainsMono Nerd Font Mono"
            font.pixelSize: root.fp(modelData.size)

            Behavior on color {
                ColorAnimation {
                    duration: 150
                }
            }

            MouseArea {
                id: powerMouse
                // A little larger than the glyph, so it's easy to hit.
                anchors.fill: parent
                anchors.margins: -root.hp(8)
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Quickshell.execDetached(["sh", "-c", powerIcon.modelData.command])
            }
        }
    }
}
