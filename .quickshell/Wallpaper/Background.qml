import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Common
import qs.Services

// The wallpaper on one screen, on niri's background layer. A new wallpaper
// fades in over the old one once it has loaded.
PanelWindow {
    id: root

    required property var modelData

    screen: modelData
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    WlrLayershell.namespace: "qstest:wallpaper"
    WlrLayershell.layer: WlrLayer.Background

    // Decode at the screen's pixel size instead of the image's.
    readonly property size decodeSize: Qt.size(width * (screen?.devicePixelRatio ?? 1), height * (screen?.devicePixelRatio ?? 1))
    // Nothing until the login's wallpaper is decided (Wallpaper.startupPending).
    readonly property string source: Wallpaper.path && !Wallpaper.startupPending ? "file://" + Wallpaper.path : ""

    onSourceChanged: {
        if (current.source.toString() === source)
            return;
        fadeIn.stop();
        // Changed again before the last one loaded: keep what's on screen
        // underneath, not a picture that never showed.
        if (current.status === Image.Ready)
            previous.source = current.source;
        current.opacity = 0;
        current.source = source;
    }

    // With the taskbar fixed on screen in niri's overview, the space it keeps
    // on the workspace would show as an empty strip under the windows. Cut off
    // there, so the overview's backdrop shows instead; the fixed taskbar
    // covers the strip as it goes and comes back.
    readonly property bool cropped: Niri.overviewZoomed && !Settings.barZoomsWithOverview

    Rectangle {
        id: view
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: parent.height - (root.cropped ? Theme.barThickness : 0)
        color: Theme.surface
        clip: true

        Image {
            id: previous
            width: root.width
            height: root.height
            fillMode: Image.PreserveAspectCrop
            sourceSize: root.decodeSize
            asynchronous: true
        }

        Image {
            id: current
            width: root.width
            height: root.height
            fillMode: Image.PreserveAspectCrop
            sourceSize: root.decodeSize
            asynchronous: true
            source: root.source

            onStatusChanged: {
                if (status === Image.Ready && opacity < 1)
                    fadeIn.restart();
                if (status !== Image.Loading && !Wallpaper.startupPending)
                    Wallpaper.shown = true;
            }
            // No wallpaper set: nothing will load, so there's nothing to wait for.
            Component.onCompleted: {
                if (status !== Image.Loading && !Wallpaper.startupPending)
                    Wallpaper.shown = true;
            }

            Connections {
                target: Wallpaper
                function onStartupPendingChanged() {
                    if (!Wallpaper.startupPending && current.status !== Image.Loading && root.source === "")
                        Wallpaper.shown = true;
                }
            }

            NumberAnimation {
                id: fadeIn
                target: current
                property: "opacity"
                to: 1
                // Its own setting, on the Wallpaper page.
                duration: Math.max(0, Number(Settings.wallpaperFadeDuration) || 0)
                easing.type: Easing.InOutQuad
                onFinished: previous.source = ""
            }
        }
    }
}
