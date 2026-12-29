import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Widgets
import qs.Common
import qs.Services

// X-ray blur, drawn by the shell: the wallpaper, blurred, lined up with the
// wallpaper on screen, under a panel's translucent colour. niri's own x-ray
// does the same but with jagged corners, so NiriBlur leaves it off for the
// shell's surfaces and they use this instead.
//
// It also keeps flyouts the bar's colour: maximized windows stop at the
// bar, so the bar only ever blurs the wallpaper, and a flyout that blurred
// the window behind it came out grey next to it.
//
// A child of the panel (z -1), so it shares the panel's shape, opacity,
// scale and slide. The panel is assumed to sit straight in its window
// (panelX/panelY otherwise, as the notification cards do); a slide done with
// a Translate goes in slideX/slideY. The window should drop niri's blur
// while this is active: it would only blur what this covers.
//
// While active it also draws the panel's colour (tint), and the panel takes
// panelColor - transparent - instead of its own. Wallpaper and tint are then
// clipped and antialiased once, together. With the tint on the panel, each
// layer was antialiased on its own, and an edge that fell between physical
// pixels (fractional scaling, a slide, a rounded corner) let through more
// wallpaper than the inside: a bright line along that edge.
//
// With Settings.acrylic, a shader over the blur (Shaders/panel-acrylic.frag) makes
// the panel's colour instead, and the tint isn't drawn.
ClippingRectangle {
    id: root

    required property var window
    readonly property Item panel: parent
    property real panelX: panel.x
    property real panelY: panel.y
    property real slideX: 0
    property real slideY: 0
    // The panel's colour. The panel sets `color: backdrop.panelColor`.
    property color tint: Theme.popupBackground
    readonly property color panelColor: active ? "transparent" : tint

    // The lock screen sets these: it keeps the old wallpaper and colour under
    // the new ones while they fade over, and its first frame can't wait for
    // the picture to load.
    property string path: Wallpaper.path
    property color base: Theme.acrylicBase
    property alias asynchronous: picture.asynchronous

    readonly property bool active: Settings.blur && Settings.blurXray && path !== ""
    readonly property bool acrylic: active && Settings.acrylic

    readonly property real screenWidth: window.screen?.width ?? window.width
    readonly property real screenHeight: window.screen?.height ?? window.height
    // Where the window sits on its screen, from its anchors. The shell's only
    // exclusive zones are the bar's (bottom) and the dock's (left), and
    // nothing anchored only to the left but the dock itself, so only a
    // bottom-anchored window that keeps clear of exclusive zones (the OSD)
    // has to allow for one.
    readonly property real windowX: {
        if (window.anchors.right)
            return screenWidth - window.margins.right - window.width;
        if (window.anchors.left)
            return window.margins.left;
        return (screenWidth - window.width) / 2;
    }
    readonly property real windowY: {
        if (window.anchors.top)
            return window.margins.top;
        if (window.anchors.bottom) {
            const bar = window.exclusionMode === ExclusionMode.Normal ? Theme.barThickness : 0;
            return screenHeight - window.margins.bottom - window.height - bar;
        }
        return (screenHeight - window.height) / 2;
    }

    anchors.fill: parent
    z: -1
    visible: active
    radius: panel.radius ?? 0
    // Until the picture has loaded.
    color: acrylic ? base : Theme.surface

    // How much smaller than the screen the picture is blurred. A light blur
    // needs the detail that a quarter of the size loses.
    readonly property int shrink: Settings.blurStrength < 10 ? 1 : 4

    // The whole screen at a quarter of its size, scaled back up: a quarter of
    // the pixels to blur, and the scale-up smooths it further. Placed against
    // the panel's scale (about its centre) and slide, so it stays put on
    // screen while the panel grows or rises.
    Item {
        readonly property real panelScale: root.panel.scale || 1

        x: root.width / 2 + (-root.windowX - root.panelX - root.width / 2 - root.slideX) / panelScale
        y: root.height / 2 + (-root.windowY - root.panelY - root.height / 2 - root.slideY) / panelScale
        width: root.screenWidth / root.shrink
        height: root.screenHeight / root.shrink
        scale: root.shrink / panelScale
        transformOrigin: Item.TopLeft

        Image {
            id: picture
            anchors.fill: parent
            visible: false
            fillMode: Image.PreserveAspectCrop
            sourceSize: Qt.size(Math.round(width * density), Math.round(height * density))
            // Pixels per unit of size: the screen's own when it isn't shrunk.
            readonly property real density: root.shrink === 1 ? Theme.dpr : 1
            asynchronous: true
            // Keeps the old wallpaper up while the picker's new one loads.
            retainWhileLoading: true
            source: root.active ? "file://" + root.path : ""

            // A picture has loaded (an old one stays up while the next loads).
            property bool shown: status === Image.Ready
            onStatusChanged: {
                if (status === Image.Ready)
                    shown = true;
            }
        }

        MultiEffect {
            anchors.fill: parent
            visible: !root.acrylic
            source: picture
            autoPaddingEnabled: false
            // Follows the strength slider; 0 is no blur.
            blurEnabled: Settings.blurStrength > 0
            blur: 1
            blurMax: Math.max(2, Math.round(Settings.blurStrength * 1.28 / root.shrink))
        }

        // Acrylic has a true Gaussian: MultiEffect's blur keeps some of the
        // sharp picture, which the tint hides but acrylic brings out as hard
        // patches of colour. Across, then down, then acrylic, at the picture's
        // quarter size; but the acrylic shader runs per screen pixel (the item
        // is scaled up), so its grain stays fine.
        Loader {
            anchors.fill: parent
            active: root.acrylic
            // The Gaussian comes out black until there's a picture.
            visible: picture.shown
            sourceComponent: Item {
                id: acrylicPicture

                readonly property size pixels: Qt.size(Math.max(1, Math.round(width * picture.density)), Math.max(1, Math.round(height * picture.density)))
                // In the shrunk picture's pixels: strength 75 is 30 px on screen,
                // as Windows has it, and 0 is no blur.
                readonly property real sigma: Settings.blurStrength * 0.4 * picture.density / root.shrink

                // An Image that crops hands shaders its whole file; this is what shows.
                ShaderEffectSource {
                    id: cropped
                    anchors.fill: parent
                    visible: false
                    sourceItem: picture
                    textureSize: acrylicPicture.pixels
                }

                ShaderEffect {
                    id: across
                    anchors.fill: parent
                    visible: false
                    layer.enabled: true
                    layer.textureSize: acrylicPicture.pixels
                    readonly property var source: cropped
                    readonly property vector2d texel: Qt.vector2d(1 / acrylicPicture.pixels.width, 0)
                    readonly property real sigma: acrylicPicture.sigma
                    readonly property real dim: 1
                    fragmentShader: Qt.resolvedUrl("../Shaders/gaussian.frag.qsb")
                }

                ShaderEffect {
                    anchors.fill: parent
                    readonly property var source: across
                    readonly property vector2d texel: Qt.vector2d(0, 1 / acrylicPicture.pixels.height)
                    readonly property real sigma: acrylicPicture.sigma
                    readonly property real dim: 1
                    fragmentShader: Qt.resolvedUrl("../Shaders/gaussian.frag.qsb")

                    layer.enabled: true
                    layer.smooth: true
                    layer.textureSize: acrylicPicture.pixels
                    layer.effect: ShaderEffect {
                        readonly property real luminosity: Settings.acrylicLuminosity
                        readonly property real tint: Settings.acrylicTint
                        readonly property real grain: Settings.acrylicGrain
                        readonly property color base: root.base
                        readonly property real fill: Settings.acrylicOpacity
                        fragmentShader: Qt.resolvedUrl("../Shaders/panel-acrylic.frag.qsb")
                    }
                }
            }
        }
    }

    // The panel's colour, inside the clip. It also goes under the panel's
    // border, which Qt leaves unpainted, so a see-through border (Border
    // opacity) doesn't show the bare wallpaper as a bright ring.
    Rectangle {
        anchors.fill: parent
        visible: !root.acrylic
        color: root.tint
    }
}
