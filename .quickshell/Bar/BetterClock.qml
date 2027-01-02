import QtQuick
import Quickshell
import qs.Common
import qs.Widgets

// Port of Taylor's old BetterClock plugin (horizontal layout): fixed-width digits
// so the time doesn't jiggle as it changes, with the date right-aligned
// underneath. Settings are in Common/Config.qml.
//
// Clicking it emits clockClicked, which
// Bar.qml uses to open the clock flyout.
Item {
    id: root

    property real barThickness: Theme.barThickness
    // True while the clock flyout is open on this bar's screen.
    property bool active: false
    signal clockClicked

    readonly property real padding: Theme.barButtonPadding
    readonly property bool compact: Config.clockCompactMode

    implicitWidth: clockColumn.implicitWidth + padding * 2
    implicitHeight: barThickness

    component Digit: StyledText {
        font.pixelSize: clockColumn.fontSize
        width: clockColumn.digitWidth
        horizontalAlignment: Text.AlignHCenter
    }

    component Glyph: StyledText {
        font.pixelSize: clockColumn.fontSize
    }

    SystemClock {
        id: systemClock
        precision: Config.showSeconds ? SystemClock.Seconds : SystemClock.Minutes
    }

    Rectangle {
        anchors.fill: parent
        anchors.leftMargin: Theme.barHighlightInsetX
        anchors.rightMargin: Theme.barHighlightInsetX
        anchors.topMargin: Theme.barHighlightInsetY
        anchors.bottomMargin: Theme.barHighlightInsetY
        radius: Theme.barHighlightRadius
        color: Theme.barHighlight(root.active, mouse.containsMouse)
        border.width: root.active ? 1 : 0
        border.color: Theme.barHighlightBorder
    }

    Column {
        id: clockColumn
        anchors.centerIn: parent
        // 1 physical px up, measured: the text sat low in the highlight.
        anchors.verticalCenterOffset: -1 / Theme.dpr
        spacing: 0

        readonly property real fontSize: Theme.barTextSize(root.barThickness)
        readonly property real digitWidth: fontSize * 0.6
        readonly property var date: systemClock.date

        readonly property string hoursStr: {
            const hours = date ? date.getHours() : 0;
            if (Config.use24HourClock)
                return String(hours).padStart(2, "0");
            const display = hours === 0 ? 12 : hours > 12 ? hours - 12 : hours;
            if (Config.padHours12Hour)
                return String(display).padStart(2, "0");
            return String(display);
        }
        readonly property string minutesStr: String(date ? date.getMinutes() : 0).padStart(2, "0")
        readonly property string secondsStr: String(date ? date.getSeconds() : 0).padStart(2, "0")
        readonly property string ampmStr: {
            if (Config.use24HourClock)
                return "";
            const hours = date ? date.getHours() : 0;
            return hours >= 12 ? " PM" : " AM";
        }

        Row {
            spacing: 0
            anchors.right: parent.right

            // The first digit keeps its natural width: a narrow 1 centred in a
            // full slot left a gap that pushed the time right of centre. It
            // only changes with the hour, so nothing jiggles.
            Digit {
                visible: clockColumn.hoursStr.length > 1
                width: implicitWidth
                text: clockColumn.hoursStr.charAt(0)
            }
            Digit {
                width: clockColumn.hoursStr.length > 1 ? clockColumn.digitWidth : implicitWidth
                text: clockColumn.hoursStr.length > 1 ? clockColumn.hoursStr.charAt(1) : clockColumn.hoursStr.charAt(0)
            }
            Glyph {
                text: ":"
            }
            Digit {
                text: clockColumn.minutesStr.charAt(0)
            }
            Digit {
                text: clockColumn.minutesStr.charAt(1)
            }
            Glyph {
                visible: Config.showSeconds
                text: ":"
            }
            Digit {
                visible: Config.showSeconds
                text: clockColumn.secondsStr.charAt(0)
            }
            Digit {
                visible: Config.showSeconds
                text: clockColumn.secondsStr.charAt(1)
            }
            Glyph {
                visible: !Config.use24HourClock
                text: clockColumn.ampmStr
            }
        }

        StyledText {
            anchors.right: parent.right
            visible: !root.compact
            text: {
                const d = clockColumn.date;
                if (!d)
                    return "";
                const fmt = Config.clockDateFormat && Config.clockDateFormat.length > 0 ? Config.clockDateFormat : "ddd d";
                return d.toLocaleDateString(Qt.locale(), fmt);
            }
            font.pixelSize: Theme.fontSizeSmall * 0.8
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clockClicked()
    }
}
