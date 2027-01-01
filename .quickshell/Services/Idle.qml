pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Common

// What happens while nobody touches the PC, short of locking it: dims the
// screen, dims and turns it off sooner on the lock screen, and turns off the
// keyboard backlight where that's the OS's job. Times are in Config.qml.
//
// hypridle still does the 7-minute lock (with the screen turned off right
// after it) and the lock before sleep, so neither depends on this shell
// being alive: see dot_config/hypr/hypridle.conf.tmpl.
//
// Keep awake stops all of this, and hypridle's lock through a logind idle
// inhibitor, which it respects. hypridle itself keeps running, so the PC
// still locks before sleep. Not Quickshell's IdleInhibitor: niri only counts
// that one while its window can be seen, so not on the lock screen.
//   qs ipc call awake toggle | enable | disable | status
Singleton {
    id: root

    // Set by Lock.qml.
    property bool locked: false

    // For the rest of the niri session: the marker outlives a shell restart
    // or config reload, and its name (niri's socket, which has its pid) is
    // new at the next login.
    property bool keepAwake: awakeMarker.text().trim() === "on"

    // After each switch, for the OSD toast.
    signal keepAwakeSwitched(bool on)

    function setKeepAwake(on) {
        keepAwake = on;
        awakeMarker.setText(on ? "on\n" : "off\n");
        if (on)
            wake();
        keepAwakeSwitched(on);
    }

    // Fades down to Config.idleDimTo. The level to go back to is kept in
    // state.json, so a shell that dies while dimmed can still restore it.
    function dim() {
        const percent = Math.round(Brightness.value * 100);
        if (!Brightness.available || Settings.dimmedFrom > 0 || percent <= Config.idleDimTo)
            return;
        Settings.dimmedFrom = percent;
        fade.percent = percent;
        fade.restart();
    }

    // Brightness back, screen on. Also called by the lock screen: a finger on
    // the reader isn't input to niri.
    function wake() {
        fade.stop();
        if (Settings.dimmedFrom > 0) {
            Brightness.set(Settings.dimmedFrom / 100, false);
            Settings.dimmedFrom = 0;
        }
        Niri.action("PowerOnMonitors");
    }

    // The last shell went away while dimmed.
    readonly property bool canRecover: Settings.ready && Brightness.available
    onCanRecoverChanged: {
        if (canRecover && Settings.dimmedFrom > 0)
            wake();
    }

    Timer {
        id: fade
        property int percent: 0
        interval: 60
        repeat: true
        onTriggered: {
            percent = Math.max(Config.idleDimTo, percent - 3);
            Brightness.set(percent / 100, false);
            if (percent <= Config.idleDimTo)
                stop();
        }
    }

    // Notices someone coming back. Separate from the monitors below: those
    // switch over when the screen locks, which also ends their idle state.
    IdleMonitor {
        timeout: Math.min(30, Config.idleDimLockedAfter / 2)
        onIsIdleChanged: {
            if (!isIdle)
                root.wake();
        }
    }

    IdleMonitor {
        enabled: !root.keepAwake && !root.locked
        timeout: Config.idleDimAfter
        onIsIdleChanged: {
            if (isIdle)
                root.dim();
        }
    }

    // These two count from the lock or the last input, whichever is later.
    IdleMonitor {
        enabled: !root.keepAwake && root.locked
        timeout: Config.idleDimLockedAfter
        onIsIdleChanged: {
            if (isIdle)
                root.dim();
        }
    }

    IdleMonitor {
        enabled: !root.keepAwake && root.locked
        timeout: Config.idleScreenOffLockedAfter
        onIsIdleChanged: {
            if (isIdle)
                Niri.action("PowerOffMonitors");
        }
    }

    // The keyboard's scripts are only deployed where the OS has to dim it
    // (.chezmoiignore); the lid binds in px13.kdl use them too.
    readonly property string scripts: Quickshell.env("HOME") + "/scripts/hypridle/"

    IdleMonitor {
        enabled: !root.keepAwake && keyboardScript.text() !== ""
        timeout: Config.idleKeyboardOffAfter
        onIsIdleChanged: Quickshell.execDetached([root.scripts + (isIdle ? "save-kbd-brightness-and-dim.sh" : "restore-kbd-brightness.sh")])
    }

    FileView {
        id: keyboardScript
        path: root.scripts + "save-kbd-brightness-and-dim.sh"
        blockLoading: true
        printErrors: false
    }

    // cat ends when the shell does, however it does, since its stdin closes.
    // `sleep infinity` outlived a crashed shell, and its inhibitor with it.
    Process {
        running: root.keepAwake
        stdinEnabled: true
        command: ["systemd-inhibit", "--what=idle", "--mode=block", "--who=Keep Awake", "--why=Turned on in the shell", "cat"]
    }

    FileView {
        id: awakeMarker
        path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/qstest-keep-awake." + (Quickshell.env("NIRI_SOCKET") || "none").split("/").pop()
        blockLoading: true
        blockWrites: true
        printErrors: false
    }

    IpcHandler {
        target: "awake"

        function toggle(): void {
            root.setKeepAwake(!root.keepAwake);
        }
        function enable(): void {
            root.setKeepAwake(true);
        }
        function disable(): void {
            root.setKeepAwake(false);
        }
        function status(): string {
            return root.keepAwake ? "enabled" : "disabled";
        }
    }
}
