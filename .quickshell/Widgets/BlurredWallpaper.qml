import QtQuick
import qs.Common
import qs.Services

// The full-screen wallpaper background: the overview backdrop
// (Wallpaper/Backdrop.qml) and the lock screen. Only the
// wallpaper, blurred (Settings.fullscreenBlur, sharp at 0) and darkened
// (Settings.fullscreenDim). Not acrylic like the panels: that evens out the
// brightness and mutes the colours, which looks grey on a whole screen.
//
// The picture is decoded at a third of the screen's size (every copy asks
// for the same size, so they share one decode in Qt's image cache) and
// blurred with a true Gaussian (Shaders/gaussian.frag), across and then down,
// each pass kept in a texture. The whole picture is blurred before it's
// cropped to the screen. Qt's MultiEffect was tried first: its blur keeps
// half the sharp picture mixed in, and fine detail showed through.
//
// A new wallpaper fades in over the old one once it has loaded, like the
// desktop's (Wallpaper/Background.qml).
Item {
    id: root

    // Off: draws nothing and holds no picture (the lock's preview while closed).
    property bool active: true
    // The first picture loads on the main thread: the lock's first frame must
    // have it. It's normally already decoded for the backdrop, so that's a
    // cache hit. Later ones always load on another thread.
    property bool asynchronous: true
    // While set, a newly loaded picture waits before fading in: the lock holds
    // it until its colours are ready, so both change together.
    property bool hold: false
    property int fadeDuration: Math.max(0, Number(Settings.wallpaperFadeDuration) || 0)
    // A new picture has started fading in.
    signal fading

    // On taylorpc's screen (1536x960 logical pixels) it's in px, on the same
    // scale as acrylic panels. Other sizes get the same share of the screen,
    // so the picture looks as blurred at any resolution or scaling.
    readonly property real baseSigma: Math.max(0, Settings.fullscreenBlur) * 0.4
    readonly property real sigma: baseSigma * Math.min(width / 1536, height / 960)
    // With little or no blur, a third of the size would show.
    readonly property size decodeSize: {
        const part = baseSigma >= 2 ? 3 : 1;
        return Qt.size(Math.ceil(Theme.largestScreenPixels.width / part), Math.ceil(Theme.largestScreenPixels.height / part));
    }
    // Nothing until the login's wallpaper is decided, as on the desktop.
    readonly property string path: active && !Wallpaper.startupPending ? Wallpaper.path : ""

    clip: true

    // No binding on current.path: it would race this handler.
    onPathChanged: {
        if (current.path === path)
            return;
        fade.stop();
        const onScreen = current.status === Image.Ready || previous.status === Image.Ready;
        if (!onScreen || path === "") {
            previous.path = "";
            current.opacity = 1;
            current.path = path;
            return;
        }
        // Changed again before the last one loaded: keep what's on screen
        // underneath, not a picture that never showed.
        if (current.status === Image.Ready)
            previous.path = current.path;
        current.asynchronous = true;
        current.opacity = 0;
        current.path = path;
    }

    onHoldChanged: tryFade()

    function tryFade() {
        if (current.status === Image.Ready && current.opacity < 1 && !hold && !fade.running) {
            fade.restart();
            fading();
        }
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
    }

    BlurredPicture {
        id: previous
        decodeSize: root.decodeSize
        sigma: root.sigma
    }

    BlurredPicture {
        id: current
        decodeSize: root.decodeSize
        sigma: root.sigma
        Component.onCompleted: {
            asynchronous = root.asynchronous;
            path = root.path;
        }
        onStatusChanged: root.tryFade()
    }

    Rectangle {
        anchors.fill: parent
        color: Qt.rgba(0, 0, 0, Settings.fullscreenDim)
    }

    NumberAnimation {
        id: fade
        target: current
        property: "opacity"
        to: 1
        duration: root.fadeDuration
        easing.type: Easing.InOutQuad
        onFinished: previous.path = ""
    }

    // One picture, blurred. Gets everything it needs as properties: inline
    // components don't reliably see the ids around them.
    component BlurredPicture: Item {
        id: picture

        property string path: ""
        property alias asynchronous: image.asynchronous
        readonly property alias status: image.status
        property size decodeSize
        // In px on screen.
        property real sigma

        // The decoded size, in pixels.
        readonly property real pw: image.implicitWidth
        readonly property real ph: image.implicitHeight
        // How much it's scaled up to cover the screen.
        readonly property real cover: Math.max(width / Math.max(1, pw), height / Math.max(1, ph))
        readonly property real decodedSigma: sigma / Math.max(0.001, cover)

        anchors.fill: parent

        Image {
            id: image
            visible: false
            fillMode: Image.PreserveAspectCrop
            sourceSize: picture.decodeSize
            source: picture.path ? "file://" + picture.path : ""
        }

        ShaderEffect {
            id: across
            visible: false
            width: picture.pw
            height: picture.ph
            property var source: image
            property vector2d texel: Qt.vector2d(1 / Math.max(1, picture.pw), 0)
            property real sigma: picture.decodedSigma
            property real dim: 1
            fragmentShader: Qt.resolvedUrl("../Shaders/gaussian.frag.qsb")
        }

        ShaderEffectSource {
            id: acrossTexture
            visible: false
            width: picture.pw
            height: picture.ph
            sourceItem: across
            textureSize: Qt.size(picture.pw, picture.ph)
        }

        ShaderEffect {
            id: down
            visible: false
            width: picture.pw
            height: picture.ph
            property var source: acrossTexture
            property vector2d texel: Qt.vector2d(0, 1 / Math.max(1, picture.ph))
            property real sigma: picture.decodedSigma
            property real dim: 1
            fragmentShader: Qt.resolvedUrl("../Shaders/gaussian.frag.qsb")
        }

        // What's drawn: the blurred picture, scaled up to cover the screen
        // and centred, as Image.PreserveAspectCrop would.
        ShaderEffectSource {
            visible: image.status === Image.Ready
            sourceItem: down
            textureSize: Qt.size(picture.pw, picture.ph)
            smooth: true
            width: picture.pw * picture.cover
            height: picture.ph * picture.cover
            x: (picture.width - width) / 2
            y: (picture.height - height) / 2
        }
    }
}
