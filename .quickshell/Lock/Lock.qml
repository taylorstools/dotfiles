import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam
import Quickshell.Wayland
import qs.Common
import qs.Services

// The session lock that replaced hyprlock; LockSurface.qml is what it shows.
// It behaves like hyprlock: authentication starts the moment it locks; Enter
// or the arrow sends the password (an empty one is ignored); a wrong one says
// so and starts over.
//   qs ipc call lock lock         lock now
//   qs ipc call lock isLocked     "true" while locked
//   qs ipc call lock isSecure     "true" once niri has confirmed the lock
//   qs ipc call lock preview      the lock screen in a normal overlay that
//                                 locks nothing: a password or finger that
//                                 would unlock closes it (Esc also does), so
//                                 PAM can be tried without risk
// scripts/hypridle/lock-session.sh is what everything else calls.
//
// Where the system has a fingerprint reader set up (nixos: services.fprintd),
// it listens the whole time next to the password, in a PAM conversation of
// its own.
//
// While locked, a marker file stays in $XDG_RUNTIME_DIR. niri keeps the
// session locked if the shell dies, so a restarted shell (or a config
// reload) sees the marker and locks again instead of leaving a blank screen.
Scope {
    id: root

    // Starts locked when a marker was left: a config reload or a restarted
    // shell must not drop the lock even for a moment, and reading the marker
    // any later would (the lock would come up unlocked, then lock again).
    property bool locked: startupMarker.text() !== ""
    readonly property bool secure: sessionLock.secure
    property bool previewing: false
    onPreviewingChanged: {
        if (!previewing && !locked) {
            pam.abort();
            stopFingerprint();
        }
    }

    // The lock screen dims and turns off sooner (Services/Idle.qml).
    Binding {
        target: Idle
        property: "locked"
        value: root.locked
    }

    // What the screens share: the typed password, and "" / "checking" / "failed".
    property string password: ""
    property string authState: ""
    // The last failure was PAM's own, not a wrong password.
    property bool authBroken: false
    readonly property string message: fingerMessage !== "" ? fingerMessage : authState !== "failed" ? "" : (authBroken ? "Authentication failed. Try again." : "Wrong password. Try again.")

    // What the reader has to say, shown in the same place.
    property string fingerMessage: ""
    // The reader takes a finger: set at startup if any are enrolled
    // (fingerProbe), then by PAM. Kept from one lock to the next, so the
    // field's hint doesn't change each time the lock appears.
    property bool fingerReady: false
    property int fingerErrors: 0

    // Sent once PAM asks: Enter can come before PAM is ready for it.
    property string pendingPassword: ""

    readonly property string userName: {
        const user = Quickshell.env("USER") || "";
        return user.charAt(0).toUpperCase() + user.slice(1);
    }
    readonly property string marker: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/qstest-locked." + (Quickshell.env("WAYLAND_DISPLAY") || "wayland")
    readonly property bool showing: locked || locking || previewing

    // The lock screen's colours. They follow Theme, except while the wallpaper
    // changes under the lock (the auto-change keeps running): the picture
    // (Widgets/BlurredWallpaper.qml) and Theme's colours (matugen,
    // Wallpaper.colorsCurrent) are each ready at their own moment. So the
    // colours stay as they were, the new picture waits once loaded
    // (holdBackground) until the colours are ready too, and both fade over
    // together (backgroundFading).
    readonly property var themeColors: ({
            "primary": Theme.primary,
            "onPrimary": Theme.onPrimary,
            "text": Theme.surfaceText,
            "avatar": Theme.surfaceContainerHighest,
            "hover": Theme.widgetHover,
            "error": Theme.error
        })
    property var heldColors: themeColors
    // 0 = the held colours, 1 = Theme's.
    property real colorMix: 1
    readonly property int backgroundFadeDuration: Math.max(0, Number(Settings.wallpaperFadeDuration) || 0)
    readonly property bool holdBackground: colorMix < 1 && !colorFade.running && !Wallpaper.colorsCurrent

    function mixColor(a, b, t) {
        return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, a.a + (b.a - a.a) * t);
    }
    readonly property var colors: {
        if (colorMix >= 1)
            return themeColors;
        const mixed = {};
        for (const name in themeColors)
            mixed[name] = mixColor(heldColors[name], themeColors[name], colorMix);
        return mixed;
    }

    function holdColors() {
        colorFade.stop();
        heldColors = colors;
        colorMix = 0;
        colorHoldTimeout.restart();
    }

    function releaseColors() {
        colorHoldTimeout.stop();
        if (colorMix < 1 && !colorFade.running)
            colorFade.restart();
    }

    // A surface's new picture has started fading in.
    function backgroundFading() {
        releaseColors();
    }

    // The wallpaper before the one Wallpaper has just changed to.
    property string lastPath: Wallpaper.path

    Connections {
        target: Wallpaper
        function onPathChanged() {
            const oldPath = root.lastPath;
            root.lastPath = Wallpaper.path;
            // At login there's nothing on screen yet to fade from.
            if (root.showing && oldPath !== "" && !Wallpaper.startupPending)
                root.holdColors();
        }
    }

    NumberAnimation {
        id: colorFade
        target: root
        property: "colorMix"
        to: 1
        duration: root.backgroundFadeDuration
        easing.type: Easing.InOutQuad
    }

    // matugen failed or the picture never loaded: don't keep the old colours
    // (or the old picture) for good.
    Timer {
        id: colorHoldTimeout
        interval: 15000
        onTriggered: root.releaseColors()
    }

    function lock() {
        if (unlocking) {
            // Still locked, waiting for the fade window: stay locked and start
            // over. Left on "checking", the field would stay read-only and
            // Enter ignored, with no way left to type a password.
            if (locked) {
                unlocking = false;
                password = "";
                pendingPassword = "";
                authState = "";
                startAuth();
                startFingerprint();
                return;
            }
            // Already unlocked and fading out: drop the fade, lock as usual.
            fadeOut.stop();
            unlocking = false;
            fade = 1;
        }
        if (locked || locking)
            return;
        colorFade.stop();
        colorHoldTimeout.stop();
        colorMix = 1;
        password = "";
        pendingPassword = "";
        authState = "";
        previewing = false;
        // hyprlock fades in over the desktop; niri can't show the desktop
        // under a lock, so a copy fades in first (fadeWindows) and the real
        // lock takes over once it's opaque.
        locking = true;
        fade = 0;
        fadeFallback.restart();
    }

    // The fade waits for the copy's first frame, which may never come (no
    // screens mid-hotplug, say). Lock anyway rather than leave the session
    // open: lock-session.sh would end the session after 5 s.
    Timer {
        id: fadeFallback
        interval: 1500
        onTriggered: {
            if (!root.locking || root.locked || fadeIn.running || fadeInDelay.running)
                return;
            root.fade = 1;
            root.engage();
        }
    }

    // The fade starts once the copy is on screen. Its window's first drawn
    // frame takes up to 37 ms to reach the screen (measured with grim), so
    // this waits about twice that; starting on the first frame could lose the
    // start of the fade.
    function startFadeIn() {
        if (!locking || locked || fadeIn.running || fadeInDelay.running)
            return;
        fadeInDelay.restart();
    }

    function runFadeIn() {
        if (!locking || locked || fadeIn.running)
            return;
        fadeInDelay.stop();
        fadeIn.restart();
    }

    function engage() {
        fadeFallback.stop();
        markerFile.setText("locked\n");
        locked = true;
        startAuth();
        startFingerprint();
        lockTimeout.restart();
    }

    property bool locking: false
    // The copy goes once niri confirms the lock and draws it on top.
    onSecureChanged: {
        if (secure && locking) {
            locking = false;
            lockTimeout.stop();
        }
    }

    // hyprlock's fade-in, measured from a recording: about 0.3 s, starting
    // gently.
    NumberAnimation {
        id: fadeIn
        target: root
        property: "fade"
        to: 1
        duration: 300
        easing.type: Easing.InOutQuad
        onFinished: root.engage()
    }

    Timer {
        id: fadeInDelay
        interval: 80
        onTriggered: root.runFadeIn()
    }

    // A lock niri never confirms: don't leave the copy over the screen.
    Timer {
        id: lockTimeout
        interval: 3000
        onTriggered: root.locking = false
    }

    // Like hyprlock, the lock fades away over the desktop. niri draws its own
    // red backdrop, not the session, behind a see-through lock, and has no
    // unlock animation, so the fade happens after unlocking: a copy of the
    // lock screen goes up on the overlay layer (fadeWindows), the session is
    // unlocked once that copy has been drawn, then the copy fades out.
    function unlock() {
        pam.abort();
        stopFingerprint();
        pendingPassword = "";
        unlocking = true;
        fade = 1;
        unlockDelay.restart();
    }

    // The copy has drawn its first frame, which reaches the screen shortly
    // after (as for the fade-in); letting go of the lock before then showed
    // the bare desktop for a frame.
    function copyDrawn() {
        if (unlocking && locked && !releaseDelay.running)
            releaseDelay.restart();
    }

    // The copy is on screen (or it's taking too long): let go of the lock.
    function releaseLock() {
        if (!unlocking || !locked)
            return;
        unlockDelay.stop();
        releaseDelay.stop();
        locked = false;
        Quickshell.execDetached(["rm", "-f", marker]);
        fadeOut.restart();
    }

    // Leaves `fade` at 0: the copy's window outlives `unlocking` by a frame,
    // and putting it back to 1 here flashed the whole lock screen once.
    function finishUnlock() {
        unlocking = false;
        password = "";
        authState = "";
    }

    property bool unlocking: false
    property real fade: 1

    Timer {
        id: releaseDelay
        interval: 80
        onTriggered: root.releaseLock()
    }

    // A fallback in case the copy never reports a drawn frame.
    Timer {
        id: unlockDelay
        interval: 600
        onTriggered: root.releaseLock()
    }

    // hyprlock's fade-out, measured from a recording: about 0.4 s, half gone
    // in the first 50 ms.
    NumberAnimation {
        id: fadeOut
        target: root
        property: "fade"
        to: 0
        duration: 400
        easing.type: Easing.OutQuart
        onFinished: finishDelay.restart()
    }

    // The copy stays, invisible, for another frame or two before it goes:
    // niri may not draw again once it's gone, and its last drawn frame
    // would keep a trace of the lock.
    Timer {
        id: finishDelay
        interval: 50
        onTriggered: root.finishUnlock()
    }

    function startAuth() {
        if (!(locked || previewing) || pam.active)
            return;
        // A PAM service that won't start would leave no way in: say so and
        // keep trying.
        if (!pam.start()) {
            authBroken = true;
            authState = "failed";
            restartAuth.interval = 2000;
            restartAuth.restart();
        }
    }

    function submit() {
        if (password === "" || authState === "checking" || unlocking)
            return;
        authState = "checking";
        fingerMessage = "";
        if (pam.responseRequired)
            pam.respond(password);
        else
            pendingPassword = password;
    }

    function failed() {
        restartAuth.interval = 100;
        authBroken = authState !== "checking";
        if (authState === "checking") {
            authState = "failed";
            password = "";
            pendingPassword = "";
        } else {
            // Failing with no password sent means PAM itself is broken:
            // retry slowly, and keep what's being typed.
            restartAuth.interval = 2000;
            if (password === "")
                authState = "failed";
        }
        restartAuth.restart();
    }

    // Start PAM again after a failure: a short pause so the old
    // conversation has fully ended.
    Timer {
        id: restartAuth
        interval: 100
        onTriggered: {
            interval = 100;
            root.startAuth();
        }
    }

    function startFingerprint() {
        fingerMessage = "";
        fingerErrors = 0;
        tryFingerprint();
    }

    function tryFingerprint() {
        if (fingerPam.text() === "" || !(locked || previewing) || unlocking || finger.active)
            return;
        finger.start();
    }

    function stopFingerprint() {
        fingerRetry.stop();
        fingerMessageTimeout.stop();
        fingerMessage = "";
        finger.abort();
    }

    // The reader went away (suspend), or has no finger enrolled: PAM reports
    // both the same way. Try again for a while, then leave it to the password.
    Timer {
        id: fingerRetry
        interval: 2000
        onTriggered: root.tryFingerprint()
    }

    Timer {
        id: fingerMessageTimeout
        interval: 4000
        onTriggered: root.fingerMessage = ""
    }

    // Only the reader, never a password. It allows five tries (max-tries in
    // quickshell.nix), then stays off until the next lock.
    PamContext {
        id: finger

        config: "quickshell-fingerprint"

        onPamMessage: {
            if (!messageIsError) {
                // "Place your finger on the fingerprint reader"
                root.fingerReady = true;
                root.fingerErrors = 0;
            } else if (message !== "An unknown error occurred") {
                // The others are hints, such as an off-centre finger.
                root.fingerMessage = message === "Failed to match fingerprint" ? "Fingerprint not recognized. Try again." : message;
                fingerMessageTimeout.restart();
            }
        }
        // Also called after an error.
        onCompleted: result => {
            if (result === PamResult.Success) {
                if (!root.locked) {
                    root.previewing = false;
                    return;
                }
                root.unlock();
                // The reader isn't input to niri, so a dimmed or turned-off
                // screen would stay that way.
                Idle.wake();
            } else if (result === PamResult.MaxTries) {
                root.fingerReady = false;
                fingerMessageTimeout.stop();
                root.fingerMessage = "Too many tries. Use your password.";
            } else if (++root.fingerErrors < 10) {
                fingerRetry.restart();
            } else {
                root.fingerReady = false;
            }
        }
    }

    FileView {
        id: fingerPam
        path: "/etc/pam.d/quickshell-fingerprint"
        blockLoading: true
        printErrors: false
    }

    // PAM only says the reader is ready some time after locking (longest on
    // the first lock since boot, when fprintd has to start), so ask ahead of
    // the first lock whether any fingers are enrolled.
    Process {
        id: fingerProbe
        command: ["fprintd-list", Quickshell.env("USER") || ""]
        stdout: StdioCollector {
            // One " - #0: right-thumb" line per finger.
            onStreamFinished: {
                if (/^ - #\d+:/m.test(text))
                    root.fingerReady = true;
            }
        }
    }

    PamContext {
        id: pam

        // Its own PAM service (nixos: security.pam.services.quickshell), or
        // hyprlock's on a system not yet rebuilt since that was added (the
        // same rebuild removes hyprlock), or login's if neither is there.
        // Read up front (blockLoading): a shell restarted while locked starts
        // PAM at once, and its service can't change once started.
        config: quickshellPam.text() !== "" ? "quickshell" : (hyprlockPam.text() !== "" ? "hyprlock" : "login")

        onPamMessage: {
            if (responseRequired && root.pendingPassword !== "") {
                respond(root.pendingPassword);
                root.pendingPassword = "";
            }
        }
        onCompleted: result => {
            if (result !== PamResult.Success)
                root.failed();
            else if (root.locked)
                root.unlock();
            else
                root.previewing = false;
        }
        onError: error => root.failed()
    }

    FileView {
        id: quickshellPam
        path: "/etc/pam.d/quickshell"
        blockLoading: true
        printErrors: false
    }

    FileView {
        id: hyprlockPam
        path: "/etc/pam.d/hyprlock"
        blockLoading: true
        printErrors: false
    }

    FileView {
        id: markerFile
        path: root.marker
        printErrors: false
        blockWrites: true
    }

    // Read before anything else exists (blockLoading), for `locked` above.
    FileView {
        id: startupMarker
        path: root.marker
        blockLoading: true
        printErrors: false
    }

    Component.onCompleted: {
        if (fingerPam.text() !== "")
            fingerProbe.running = true;
        // Locked from the start: set up what lock() would have.
        if (locked) {
            startAuth();
            startFingerprint();
        }
    }

    IpcHandler {
        target: "lock"

        function lock(): void {
            root.lock();
        }
        function isLocked(): bool {
            return root.locked;
        }
        function isSecure(): bool {
            return root.locked && root.secure;
        }
        function preview(): void {
            if (root.locked)
                return;
            root.password = "";
            root.pendingPassword = "";
            root.authState = "";
            root.previewing = !root.previewing;
            root.startAuth();
            root.startFingerprint();
        }
    }

    WlSessionLock {
        id: sessionLock

        locked: root.locked

        WlSessionLockSurface {
            id: lockSurface

            color: "black"

            LockSurface {
                id: surface
                anchors.fill: parent
                lock: root
                Component.onCompleted: focusInput()
            }
        }
    }

    // The copy of the lock screen that fades in before locking and out after
    // unlocking, one per screen, above everything.
    Variants {
        model: root.unlocking || root.locking ? Quickshell.screens : []

        PanelWindow {
            id: fadeWindow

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
            // Fading in it holds the mouse and keyboard back from the
            // desktop; fading out it lets them through.
            mask: root.unlocking ? clickThrough : null
            Region {
                id: clickThrough
            }

            WlrLayershell.namespace: "qstest:lockfade"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: root.locking ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

            // One flattened layer: faded piece by piece, its black backdrop
            // showed through its own wallpaper and darkened the middle of
            // the fade.
            LockSurface {
                anchors.fill: parent
                opacity: root.fade
                layer.enabled: true
                animated: false
                lock: root
            }

            Connections {
                target: fadeWindow.contentItem.Window.window
                function onFrameSwapped() {
                    root.startFadeIn();
                    root.copyDrawn();
                }
            }
        }
    }

    // The same screen in an ordinary overlay, for checking the look: it
    // locks nothing and checks no password.
    PanelWindow {
        id: previewWindow

        visible: root.previewing
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        exclusionMode: ExclusionMode.Ignore
        color: "black"

        WlrLayershell.namespace: "qstest:lockpreview"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: root.previewing ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        LockSurface {
            id: previewSurface
            anchors.fill: parent
            lock: root
            showBackground: root.previewing
        }

        onVisibleChanged: {
            if (visible)
                previewSurface.focusInput();
        }
    }
}
