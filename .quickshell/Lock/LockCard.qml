import QtQuick
import Quickshell
import qs.Common
import qs.Services
import qs.Widgets

// A card on the lock screen: a panel with the shell's acrylic. While the
// wallpaper changes under the lock, the old one stays underneath and the new
// one fades in over it, in step with the background.
Rectangle {
    id: card

    // The LockSurface it's on.
    required property var surface
    property bool outlined: true
    readonly property var lock: surface.lock
    // What WallpaperBackdrop reads from a window: this one fills its screen.
    readonly property var fullScreen: ({
            "screen": surface.screen ?? Quickshell.screens[0],
            "anchors": {
                "top": true,
                "left": true
            },
            "margins": {
                "top": 0,
                "left": 0
            }
        })

    radius: Theme.flyoutRadius
    color: backdrop.panelColor

    WallpaperBackdrop {
        id: oldBackdrop
        window: card.fullScreen
        path: card.surface.showBackground && card.lock.colorMix < 1 ? card.lock.heldPath : ""
        base: card.lock.heldColors.base
        tint: card.lock.heldColors.tint
        asynchronous: false
    }

    WallpaperBackdrop {
        id: backdrop

        // The first picture must be in the first frame (a cache hit: the
        // other panels hold the same one). Later ones load in the
        // background, while the old one shows.
        property bool started: false
        Component.onCompleted: started = true

        window: card.fullScreen
        path: card.surface.showBackground && !Wallpaper.startupPending ? Wallpaper.path : ""
        base: card.surface.colors.base
        tint: card.surface.colors.tint
        asynchronous: started
        opacity: oldBackdrop.active ? card.lock.colorMix : 1
    }

    // Not the card's own border: the acrylic comes on after the card exists
    // (the preview), and was then drawn over it.
    Rectangle {
        anchors.fill: parent
        visible: card.outlined
        radius: card.radius
        color: "transparent"
        border.width: 1
        border.color: card.surface.colors.border
    }
}
