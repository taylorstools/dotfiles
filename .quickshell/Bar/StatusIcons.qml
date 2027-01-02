import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Services.Pipewire
import qs.Common
import qs.Services
import qs.Widgets

// The network / bluetooth / volume cluster that the control-center button
// shows. Click opens the control center on this bar's screen, scroll changes
// the volume, middle click toggles mute.
Item {
    id: root

    property real barThickness: Theme.barThickness
    property var parentScreen: null
    readonly property bool open: Popouts.controlCenterScreen !== null && Popouts.controlCenterScreen === parentScreen

    // The -4 icon offset: 16 px on your bar.
    readonly property real iconSize: Theme.barIconSize(barThickness, false, -4)
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var audio: sink ? sink.audio : null

    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property bool btConnected: (Bluetooth.devices ? Bluetooth.devices.values : []).some(d => d.connected)
    readonly property string btIcon: {
        if (!adapter)
            return "";
        if (!adapter.enabled)
            return "bluetooth_disabled";
        return "bluetooth";
    }

    readonly property string volumeIcon: {
        if (!audio)
            return "volume_off";
        if (audio.muted)
            return "volume_off";
        if (audio.volume === 0)
            return "volume_mute";
        return audio.volume <= 0.33 ? "volume_down" : "volume_up";
    }

    implicitWidth: row.implicitWidth + Theme.barButtonPadding * 2
    implicitHeight: barThickness

    PwObjectTracker {
        objects: [root.sink]
    }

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

    // Each icon's item is as wide as the glyph looks, without the blank beside
    // it in Material Symbols' 960 grid (bluetooth spans 200-708, volume_up
    // 120-840, wifi all of it), so the gaps are even and the three sit in the
    // middle of the highlight. The narrower volume icons keep volume_up's place.
    Row {
        id: row
        anchors.centerIn: parent
        spacing: Theme.snap(9.5)

        MaterialIcon {
            visible: Network.icon !== ""
            name: Network.icon
            size: root.iconSize
        }

        Item {
            visible: root.btIcon !== ""
            width: Theme.snap(root.iconSize * 508 / 960)
            height: root.iconSize

            MaterialIcon {
                // Plus 1 physical px, measured, to even the gaps.
                x: -Theme.snap(root.iconSize * 200 / 960) - 1 / Theme.dpr
                name: root.btIcon
                size: root.iconSize
                filled: root.btConnected
                color: root.btConnected ? Theme.primary : Theme.widgetText
            }
        }

        Item {
            width: Theme.snap(root.iconSize * 720 / 960)
            height: root.iconSize

            MaterialIcon {
                x: -Theme.snap(root.iconSize * 120 / 960)
                name: root.volumeIcon
                size: root.iconSize
            }
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        onClicked: mouse => {
            if (mouse.button === Qt.LeftButton)
                Popouts.toggleControlCenter(root.parentScreen);
            else if (root.audio)
                root.audio.muted = !root.audio.muted;
        }
        onWheel: wheel => {
            if (!root.audio)
                return;
            const step = 0.05 * (wheel.angleDelta.y > 0 ? 1 : -1);
            root.audio.volume = Math.max(0, Math.min(1, root.audio.volume + step));
            wheel.accepted = true;
        }
    }

    Tooltip {
        target: root
        shown: mouse.containsMouse && !root.open
        text: root.audio ? ("Volume " + Math.round(root.audio.volume * 100) + "%" + (root.audio.muted ? " (muted)" : "")) : ""
    }
}
