import QtQuick
import qs.Common
import qs.Services
import qs.Widgets

// Battery glyph + percentage (Services/BatteryInfo).
// Click for the battery flyout. Hidden on machines without a battery (the
// HTPCs).
Item {
    id: root

    property real barThickness: Theme.barThickness
    property var parentScreen: null

    readonly property bool open: Popouts.batteryScreen !== null && Popouts.batteryScreen === parentScreen
    readonly property bool present: BatteryInfo.present
    readonly property real level: BatteryInfo.level
    readonly property bool charging: BatteryInfo.charging
    readonly property string icon: BatteryInfo.icon

    visible: present
    implicitWidth: present ? row.implicitWidth + Theme.barButtonPadding * 2 : 0
    implicitHeight: barThickness

    Rectangle {
        anchors.fill: parent
        anchors.leftMargin: Theme.barHighlightInsetX
        anchors.rightMargin: Theme.barHighlightInsetX
        anchors.topMargin: Theme.barHighlightInsetY
        anchors.bottomMargin: Theme.barHighlightInsetY
        radius: Theme.barHighlightRadius
        color: Theme.barHighlight(root.open, mouse.containsMouse)
        border.width: root.open ? 1 : 0
        border.color: Theme.barHighlightBorder
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: Popouts.toggleBattery(root.parentScreen)
    }

    Row {
        id: row
        anchors.centerIn: parent
        // The text's box has a little blank after the "%", so 1 physical px to
        // the right (measured) puts what you see in the middle.
        anchors.horizontalCenterOffset: 1 / Theme.dpr
        spacing: Theme.snap(6.7)

        // As wide as the glyph looks: all the battery glyphs, charging ones
        // too, span 280-680 of Material Symbols' 960 grid, and the blank beside
        // them would push the contents off centre in the highlight.
        Item {
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.snap(batteryIcon.size * 400 / 960)
            height: batteryIcon.height

            MaterialIcon {
                id: batteryIcon
                x: -Theme.snap(size * 280 / 960)
                name: root.icon
                size: Theme.barIconSize(root.barThickness, false, -4)
                color: root.level < 10 && !root.charging ? Theme.error : Theme.widgetText
            }
        }

        // Tabular digits, at least as wide as "00%",
        // so the widget doesn't change width as the level changes.
        StyledText {
            id: percent
            anchors.verticalCenter: parent.verticalCenter
            width: Math.ceil(Math.max(implicitWidth, reserve.implicitWidth))
            horizontalAlignment: Text.AlignHCenter
            text: root.level + "%"
            font.pixelSize: Theme.barTextSize(root.barThickness)
            font.features: ({
                    "tnum": 1
                })

            // A hidden copy measures "00%" with the same font features.
            StyledText {
                id: reserve
                visible: false
                text: (root.level + "%").replace(/\d/g, "0")
                font: percent.font
            }
        }
    }
}
