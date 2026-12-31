pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire

// The default speaker and microphone, plus the volume keys' IPC:
//   qs ipc -p <this folder> call audio increment 5 | decrement 5 | mute | micmute
// Also keeps the mic mute key's light on while the default mic is muted.
Singleton {
    id: root

    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource
    readonly property bool micMuted: source?.audio?.muted ?? false

    // Capped at 100% (no over-amplification).
    function changeVolume(delta) {
        const audio = sink?.audio;
        if (!audio)
            return;
        audio.muted = false;
        audio.volume = Math.max(0, Math.min(1, Math.round((audio.volume + delta) * 100) / 100));
    }

    function toggleMute() {
        if (sink?.audio)
            sink.audio.muted = !sink.audio.muted;
    }

    function toggleMicMute() {
        if (source?.audio)
            source.audio.muted = !source.audio.muted;
    }

    PwObjectTracker {
        objects: [root.sink, root.source]
    }

    onMicMutedChanged: micLight.update()
    Component.onCompleted: micLight.update()

    // The kernel's own trigger only follows sound cards with a hardware mute,
    // which digital mics don't have, so it's taken off the light first. Does
    // nothing without quickshell.nix's udev rule, which makes these writable.
    Process {
        id: micLight

        property bool lit: false

        function update() {
            // onExited catches up with a change made meanwhile.
            if (running)
                return;
            lit = root.micMuted;
            command = ["sh", "-c", 'for l in /sys/class/leds/*::micmute; do
    [ -w "$l/trigger" ] && [ -w "$l/brightness" ] || continue
    echo none > "$l/trigger"
    if [ "$1" = 1 ]; then cat "$l/max_brightness"; else echo 0; fi > "$l/brightness"
done', "sh", lit ? "1" : "0"];
            running = true;
        }

        onExited: {
            if (lit !== root.micMuted)
                update();
        }
    }

    IpcHandler {
        target: "audio"

        function increment(step: int): void {
            root.changeVolume((step > 0 ? step : 5) / 100);
        }
        function decrement(step: int): void {
            root.changeVolume(-(step > 0 ? step : 5) / 100);
        }
        function mute(): void {
            root.toggleMute();
        }
        function micmute(): void {
            root.toggleMicMute();
        }
    }
}
