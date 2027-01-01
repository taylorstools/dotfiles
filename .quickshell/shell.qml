//@ pragma UseQApplication
//@ pragma Env QT_WAYLAND_DISABLE_WINDOWDECORATION=1
//@ pragma Env QSG_USE_SIMPLE_ANIMATION_DRIVER=1

// Taylor's desktop shell. It runs as quickshell.service; ./run.sh runs it by
// hand with errors in the terminal. Quickshell reloads when you save a file.
//
// The animation driver: Qt's default steps animations by one screen refresh
// per tick, and with several windows up its ticks don't line up with the
// frames, so a 50 ms slide wasted its first frame and drew some twice. The
// simple one goes by the clock. Read at startup: it needs a restart.

import QtQuick
import Quickshell
import qs.Bar
import qs.Battery
import qs.Clipboard
import qs.Clock
import qs.ControlCenter
import qs.Dock
import qs.EmojiPicker
import qs.Launcher
import qs.Lock
import qs.NightLight
import qs.Notepad
import qs.Notifications
import qs.Osd
import qs.Polkit
import qs.PowerMenu
import qs.Runner
import qs.Services
import qs.Settings
import qs.SnippingTool
import qs.Switcher
import qs.Wallpaper
import qs.KeyPressMenu
import qs.Whisrs

ShellRoot {
    // Blur strength reaches niri through a file, and clipboard history has to
    // be watching from the start; touching both singletons starts them.
    Component.onCompleted: {
        NiriBlur.ensureWritten();
        void ClipboardHistory.loaded;
        void NightLight.enabled;
    }

    Variants {
        model: Quickshell.screens

        Background {}
    }

    // The blurred wallpaper behind niri's overview.
    Variants {
        model: Quickshell.screens

        Backdrop {}
    }

    // Tells the login splash the desktop is drawn.
    LoginReady {}

    Variants {
        model: Quickshell.screens

        Bar {}
    }

    Variants {
        model: Quickshell.screens

        Dock {}
    }

    Launcher {}
    OverviewSearch {}
    Runner {}
    WindowSwitcher {}
    ClipboardPanel {}
    EmojiPicker {}
    PowerMenu {}
    KeyPressMenu {}
    SnippingTool {}
    NightLightPanel {}
    Lock {}
    Notepad {}
    ControlCenter {}
    ClockFlyout {}
    BatteryFlyout {}
    TrayFlyout {}
    ContextMenu {}
    Popups {}
    Osd {
        id: osd
    }
    PolkitDialog {}
    WhisrsPill {
        osdShown: osd.shown
    }
    SettingsWindow {}
}
