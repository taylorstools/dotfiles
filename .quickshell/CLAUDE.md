# Quickshell config: handoff notes

Taylor's own desktop shell for niri on taylorpc. It started as an experiment
in `.quickshell-test` and replaced the shell he used before; nothing of that
shell is left in the system or the dotfiles.

## How it's deployed

- This folder is `~/.dotfiles/.quickshell`. The leading `.` keeps chezmoi from
  deploying it; `dot_config/symlink_quickshell.tmpl` links
  `~/.config/quickshell` to it, so edits and settings-window changes land in
  git directly. (Moving to chezmoi-managed files is planned for later.)
- It runs as the user unit `dot_config/systemd/user/quickshell.service`
  (`qs -p ~/.config/quickshell`, part of graphical-session.target, restarts on
  failure), enabled by the chezmoi symlink in `graphical-session.target.wants`.
  The unit sets `QT_QPA_PLATFORMTHEME=gtk3` like niri's `environment {}`:
  systemd's environment has NixOS's `qt.platformTheme = "gnome"`, under which
  Qt misses icons in `~/.local/share/icons`, and launched apps inherit it.
  Plain `qs ipc call <target> <fn>` reaches it.
- NixOS: `nixos/modules/components/quickshell.nix` installs `qs`
  (`myOptions.quickshell.source`, "stable" on the laptop = nixpkgs' v0.3.2 release; "git" = master,
  wrapped to append gtk3's GSettings schemas to `XDG_DATA_DIRS`: GTK's file
  chooser aborts the whole shell without them) and
  what the shell runs (wtype, wl-gammarelay-rs, matugen, fd, fzf, wl-clipboard,
  brightnessctl, libnotify, grim, slurp, python3, xdg-utils, adw-gtk3), the Material Symbols
  font, accounts-daemon (the avatar) and polkit (the shell is the agent),
  unicode-emoji (linked into `/run/current-system/sw/share/unicode`), and the
  udev rule + tmpfiles line that let wheel switch webcams (`Services/Camera.qml`).
  The PX13's emoji and camera keys are ignored by hid-asus; `asus-keyboard.nix`
  remaps them with asus-px-keyboard-tool's BPF (patched there): emoji to
  PROG2 (`XF86Launch2`), camera to PROG3 and PROG1 in turn (`XF86Launch3`,
  `XF86Launch1`), because the camera key never sends a release. niri binds
  all three with `repeat=false`.
  power-profiles-daemon, hypridle and its PATH drop-in are in
  `power-management.nix`. The niri login
  splash (`laptop.nix`) waits for `qstest:bar` and `qstest:ready`, the
  1x1 invisible marker `Wallpaper/LoginReady.qml` shows once the wallpaper
  picture has loaded (`Wallpaper.shown`), about 1.5 s after the bar.
- niri binds (`dot_config/niri/custom/binds.kdl`), the scripts in `scripts/`,
  whisrs and roland call `qs ipc`. niri's `config.kdl` includes
  `colors.kdl` (written by `Theming/`) and the shell's `niri-blur.kdl`, then
  `custom/*.kdl` (layout, rules, cursor...). The repo tag `pre-quickshell` is
  the last state before the switch.

## Rules

- Commit or push only when Taylor asks. Don't run `nixos-rebuild` or a full
  `chezmoi apply` unless he asks.

## Running and iterating

```sh
./run.sh            # stop the service, run here with errors in the terminal, restart it after
./run.sh restart    # systemctl --user restart quickshell
./run.sh logs       # journalctl --user -fu quickshell
./run.sh launcher   # qs ipc call launcher toggle (also runner, clipboard, notepad, settings)
./run.sh stop       # qs kill
```

- Quickshell hot-reloads on save. QML errors print to the terminal running
  `run.sh`, with file and line. A hot reload doesn't pick up a *new* type
  (a new inline `component`, or a new file in a module folder): it fails
  with "X is not a type" until `./run.sh restart`.
- A hot reload doesn't pick up a *recompiled* shader either: Qt keeps the old
  `.qsb` for that file name, with no error, until `./run.sh restart`.
- `FileView` has a `loaded` property as well as a `loaded` signal, so
  `view.loaded.connect()` fails from JS; put `onLoaded` on the FileView.
- Testing tips: `QSTEST_THEME_ROOT=/some/dir` sends the app themes there
  instead of `$HOME` (so a test run doesn't recolour his terminals);
  `QSTEST_COLORS_FILE` points the theme at another palette file.
- Machine: taylorpc (ASUS PX13, niri, one laptop screen at scale 1.875, bar at
  the bottom). `myOptions.quickshell.source = "stable"`, so `qs` is the v0.3.2
  release (moved off master on 2026-11-01). Some APIs used here
  (`BackgroundEffect`, `Region.radius`) are only in recent builds (0.3.2 has
  them), which is why they're set from JS behind feature checks.

## Layout

| Path | Role |
| --- | --- |
| `shell.qml` | `ShellRoot`: `Variants` of `Background`, `Backdrop`, `Bar` and `Dock` per screen, plus `Launcher`, `OverviewSearch`, `Runner`, `WindowSwitcher`, `ClipboardPanel`, `EmojiPicker`, `PowerMenu`, `Lock`, `Notepad`, `ControlCenter`, `ClockFlyout`, `BatteryFlyout`, `TrayFlyout`, `ContextMenu`, notification `Popups`, `Osd`, `PolkitDialog`, `WhisrsPill` and `SettingsWindow`; starts `NiriBlur`, `ClipboardHistory` and `NightLight` at startup |
| `Common/Theme.qml` | Singleton: palette, sizes, fonts, `barTextSize`/`barIconSize` |
| `Common/Settings.qml` | Singleton: settings edited from the settings window (power commands), a `FileView` + `JsonAdapter` on `settings.json` in this folder; runtime state that changes by itself (`wallpaperPath`, `doNotDisturb`, `nightLight`, `nightLightTemperature`, `dimmedFrom`) is in `~/.local/state/qstest/state.json` behind the same properties, so settings.json only changes in git when a setting does (migrated from settings.json the first time) |
| `Common/Popouts.qml` | Singleton: which popouts are open (`controlCenterScreen`, `clockScreen` + `clockTab`, `batteryScreen`, `trayScreen` + `trayX`, `settingsOpen`, the right-click menu's `contextMenu*`) so per-screen bars can open them; opening one flyout closes the others, `closeFlyouts()` closes all |
| `Common/Config.qml` | Singleton: fixed settings with no place in the settings window yet |
| `Services/Niri.qml` | Singleton: niri IPC. An event-stream socket keeps `workspaces`/`windows` maps; a request socket sends actions (`FocusWindow`, `CloseWindow`, `FocusWorkspace {reference:{Id}}`, `FocusWorkspaceUp/Down`). `spawn` starts programs through niri |
| `Services/Apps.qml` | Singleton: desktop-entry lookups (`iconFor`, `nameFor`) and launcher search/scoring |
| `Services/NotepadStore.qml` | Singleton: notepad tabs, `notepad-session.json` + `notepad-files/` under `~/.local/state/qstest/notepad`; closing a scratch tab moves its file to the trash (`Notepad/trash-helper.sh`), empty ones are deleted |
| `Services/Network.qml` | Singleton: `nmcli` polling, refreshed by `nmcli monitor`; while `listNetworks` is set it also lists Wi-Fi networks, and does connect/disconnect/radio. The list is read once at startup and `scan()` shows NetworkManager's cached results (`--rescan no`, ~50 ms) before the rescan (~5 s), so the control center never opens on "Scanning…". A saved network that fails sets `passwordNeeded`, and a new password goes in with `nmcli connection modify … wifi-sec.psk` so the profile keeps its settings. The control center keeps the typed password in `passwordDraft` because the list rebuilds on every NetworkManager change |
| `Services/Wallpaper.qml` | Singleton: wallpaper path (in `Settings`, stored in state.json), folder listing, matugen run on change (not before `Settings.ready` or while `startupPending`); IPC target `wallpaper` (`set`/`random`/`get`). `colorsCurrent` = generate.sh has finished for the current wallpaper. Random wallpaper at login (`wallpaperChangeAtStartup`) and every `wallpaperChangeInterval` minutes (`wallpaperAutoChange`). "Login" is a missing `$XDG_RUNTIME_DIR/qstest-wallpaper-session.<niri socket>` marker (read with blockLoading), so reloads and restarts don't count; while that's decided (`startupPending`, after `Settings.ready` and the folder listing, 3 s at most) the wallpaper windows draw nothing, so the login splash lifts onto the new one. `Settings.ready` is set once settings.json and state.json are read |
| `Wallpaper/Background.qml` | Per-screen PanelWindow on the Background layer (namespace `qstest:wallpaper`), crossfades on change; sets `Wallpaper.shown` once the first picture is drawn, which shows `LoginReady.qml` (`qstest:ready`) for the login splash. With `barZoomsWithOverview` off, it leaves the bottom `Theme.barThickness` transparent while `Niri.overviewZoomed`, so the space the fixed taskbar keeps shows the overview backdrop and not an empty strip under the windows; needs niri's transparent `layout.background-color` and `workspace-shadow` off |
| `Services/Notifications.qml` | Singleton: the `NotificationServer` (tracks everything until dismissed), `popups`, do not disturb (in `Settings`), arrival times; IPC target `notifications`. One daemon owns the D-Bus name |
| `Services/DockApps.qml` | Singleton: dock model (pins from `Settings.dockPins`, then running apps by niri layout order), keyed by desktop entry id; pin/unpin/move, activate (launch, focus, cycle windows); `launchRows` = the right-click menus' New window plus the desktop file's other actions (incognito etc.) |
| `Services/Brightness.qml` | Singleton: backlight via `brightnessctl`; sysfs sends no change events, so `brightness` is polled every 250 ms (ignored briefly after our own writes); IPC target `brightness` (`increment`/`decrement`) |
| `Services/Audio.qml` | Singleton: default sink/source; IPC target `audio` (`increment`/`decrement`/`mute`/`micmute`). Lights the mic mute key while the default mic is muted (`/sys/class/leds/*::micmute`, writable through a udev rule in `quickshell.nix`): the ZBook's kernel ties that LED to the analog mic, so it was always lit |
| `Services/Idle.qml` | Singleton: `IdleMonitor`s that dim the screen after 6 min, on the lock screen dim it after 1 and turn it off after 2, and turn off the keyboard backlight where its scripts are deployed (times in `Config.qml`, `idle*`). hypridle keeps the 7-minute lock + screen off and the lock before sleep, both ending the session if locking fails, so they don't depend on this shell being alive. The brightness to go back to is `Settings.dimmedFrom` (state.json), so a shell that dies while dimmed restores it at the next start. Keep Awake (Mod+K, IPC target `awake`: `toggle`/`enable`/`disable`/`status`) lasts for the niri session and holds `systemd-inhibit --what=idle`, which hypridle respects; its command is `cat` on the shell's pipe because `sleep infinity` outlived a crashed shell and kept the lock off. Quickshell's `IdleInhibitor` wouldn't do: niri only counts it while its window is visible. To test, shorten the times in a copy and run it in a nested niri with a stub `brightnessctl` on PATH (`vblank_mode=0`, or the nested niri freezes whenever its window is out of view); `wtype` counts as input |
| `Services/Power.qml` | Singleton: runs the lock/sleep/restart/shutdown commands from `Settings` with `sh -c`, no confirmation |
| `Widgets/` | `InputField` (the filled, bordered box around the launcher, runner, clipboard, emoji picker and switcher inputs, matching the Polkit and settings fields: primary border while it takes typing, faint outline otherwise; every text input has that border except the notepad's page; the lock screen draws the same box itself, a size up), `StyledText`, `MaterialIcon` (ligature glyphs), `BarPopup` (PopupWindow anchored above an item; only the fallback for tooltips in normal windows now), `Tooltip` (its own `qstest:tooltip` Overlay layer window placed over the target, so it gets niri's blur and `WallpaperBackdrop` like every panel; above, or left/right for the dock), `IconButton`, `StyledSlider`, `Toggle`, `SegmentButton` (tab bars), `WallpaperBackdrop` (x-ray, see blur below), `WindowsLogo` (the lock screen's and power menu's; Material Symbols has none) |
| `Bar/` | `Bar.qml` plus one file per widget. `TrayFlyout.qml` is the collapsed tray's icons above the chevron, a flyout like the others (Exclusive focus, closes on outside click, Esc, or another flyout); `TrayIcon.qml` is shared by it and the uncollapsed tray. `WindowPreview.qml` is the Windows-style preview over a hovered running app (instead of a tooltip): one card per window when grouped, sized by `Settings.windowPreviewSize` (picture width, 5/8 as tall at most); it only shows once the pictures are loaded (`pendingPill`, hidden cards; 1 s at most, then the app's icon), so about 350 ms after the pointer arrives, and the last app's preview stays until the next is ready; click goes to the window, middle click or the X closes it. Pictures are `grim -T <niri window id>` (niri uses its window id as the ext-foreign-toplevel identifier; grim 1.5+), full size as PPM (grim's own scaling is 2-3 times slower), retaken 1 s after the last while showing, in `$XDG_RUNTIME_DIR/qstest-previews-<output>`, deleted 1 s after closing. Not `ScreencopyView` (single windows only through a Hyprland protocol) nor niri's `screenshot-window` (overwrites the clipboard). Windows on a hidden workspace show what they last drew. A click anywhere else on the bar closes any flyout on release (a passive `PointHandler`, so cursors and clicks still reach widgets). `ContextMenu.qml` is the right-click menu for empty bar space (Task Manager = `missioncenter`, Shell Settings), running apps and the dock (`Popouts.openContextMenuAboveBar` / `openContextMenuBeside`), as wide as its longest row: a full-screen Overlay PanelWindow, because a `PopupWindow` gets neither niri's blur nor `WallpaperBackdrop`. Also draws tray apps' own menus (`Popouts.openTrayMenu`, a `QsMenuHandle`), which Qt drew unstyled before: ticks, app icons, disabled rows, separators; a submenu replaces the menu, with a back row. One `QsMenuOpener` per level, because letting go of a menu deletes its submenus; if an app sends nothing for 0.7 s it closes, so an empty overlay can't hold the clicks. Floats above the bar (centred on the click, or on the running app's pill) or beside the dock (centred on the icon), kept clear of the bar and screen edges; an outside click or Esc closes it |
| `Notepad/Notepad.qml` | Right-edge slide-in PanelWindow (Top layer, OnDemand focus, no exclusive zone) with tabs and autosave; Open/Save As go through `FilePicker/`. niri draws the notepad's layer above every window, so it slides away while one is open and comes back (with the keyboard) after. It hides while niri's overview is open too, and comes back without the keyboard (`quiet`), since you may have just picked a window; opening it in the overview closes that; `IpcHandler` target `notepad` |
| `ControlCenter/ControlCenter.qml` | Flyout from the status icons: full-screen-above-the-bar PanelWindow (Exclusive focus for Wi-Fi passwords), user + settings/lock/power (power opens the power menu via `Popouts.powerMenuRequested`; no dropdown), brightness, volume + output picker, Wi-Fi/Bluetooth list (connected rows: Disconnect text button; a network's right-click or the connected row's gear opens `netMenu` with Disconnect / Forget = `Network.forget`); IPC target `controlcenter` |
| `Settings/SettingsWindow.qml` | "Shell Settings": a `FloatingWindow` (a normal niri window) in a `LazyLoader`; own title bar (maximize = `niri msg action maximize-window-to-edges`, close); sidebar search over `searchIndex` (add new settings there); Power page edits the commands, Wallpaper page has the folder, matugen scheme and a thumbnail picker; every page sits above a "Saved to" footer, and content scrolling towards it blurs out in the `pageFade` strip (real pages clipped above it, a sharp copy fading out over a blurred one that fades in and back out, so the cut-off line never shows; scrolling pages pad their end by `pageFade` so the last row stays sharp); IPC target `settings`. Launcher entry: `dot_local/share/applications/org.quickshell.desktop` (named after Quickshell's app id so the taskbar/dock show it too), icon Tela's grey gear (`preferences`) |
| `Battery/BatteryFlyout.qml` + `Services/BatteryInfo.qml` | Flyout from the bar's battery: charge, state, time left and watts (UPower), power mode switcher (`PowerProfiles` = power-profiles-daemon, what powerprofilesctl sets; Performance hidden if unsupported), and a small "Battery health N%" line (UPower's health, else sysfs energy_full / energy_full_design). `BatteryInfo` also feeds `Bar/Battery.qml`. IPC target `battery` (`toggle`/`close`/`setMode`/`getMode`) |
| `Clock/ClockFlyout.qml` | Flyout from the clock, tabs at the bottom: Overview (time to the second, six-week calendar), Notifications (tray, DND bell, clear all), Wallpapers (`WallpaperPicker`); IPC target `clock` |
| `Notifications/` | `NotificationCard` (shared by tray and pop-ups; `notify-send -i name` arrives as `image://icon/name` and is treated as the app icon; the shell's own notifications name a Material Symbol instead with `--hint=string:x-material-symbol:<name>`, tinted red when critical or by `x-material-symbol-tone` (`error`/`warning`, `Theme.warning` is a fixed amber). Senders: the snipping tool, `scripts/ocr-snip.sh`, nixos `autoupgrade.nix`. `expireTimeout` arrives in ms) and `Popups` (Overlay layer, `ScriptModel` so timers survive new arrivals): bottom or top right (`Settings.notificationPosition`, Notifications page), 16px in so cards sit inside niri's 8px window gaps. Cards slide themselves in, and back out (`Notifications.closePopup`) before leaving the list, since the list's own add and remove animations don't run for the first and last card; dismissing or running an action waits for the slide, because it destroys the notification. The window spans the screen's height with an input mask over the cards, and unmaps when empty (mapped but empty, niri blurs all of it); mapping takes about as long as the slide, so a card that arrives with the window waits for its first frame (`frameSwapped`) before sliding in. The slide moves a `Translate`, not `x`: the list sets a new card's `x` to 0 when laying it out, which drew it in place for a frame |
| `Widgets/BlurredWallpaper.qml` + `Shaders/gaussian.frag` | The full-screen wallpaper background of the overview backdrop and lock screen, one look for both: the wallpaper with a blur of its own (`Settings.fullscreenBlur` * 0.4 px on a 1536x960 logical screen, the acrylic panels' scale, and the same share of any other; sharp at 0, and `blur`/`blurStrength` don't touch it), then `Settings.fullscreenDim` of black. The defaults (15, 0.7) are the look of the old effects wallpaper (`magick -fill black -colorize 70% -blur 0x15`) for a 4K picture. Not acrylic: Taylor tried it and found it too grey on a whole screen. Decoded at a third of the largest screen (one cache entry shared by every copy; full size with little or no blur), the whole picture blurred by a true Gaussian in two cached passes (`gaussian.frag.qsb`, compiled with `qsb`, command in the .frag), then cropped to cover. MultiEffect's blur was tried and rejected: at full strength it keeps about half the sharp picture, so detail showed through; Qt5Compat's GaussianBlur isn't installed. Crossfades on change like `Background.qml`; `hold` delays a loaded picture (the lock), `active: false` drops it (the lock preview) |
| `Wallpaper/Backdrop.qml` | Per-screen Background-layer window (`qstest:backdrop`) showing `BlurredWallpaper`; niri's `rules.kdl` places it within the overview backdrop, so it's only seen in the overview. Also keeps the picture decoded for the lock |
| `Wallpaper/WallpaperPicker.qml` | Thumbnail grid shared by the clock flyout and the settings page |
| `Runner/Runner.qml` | Port of the old `scripts/runner.sh` (deleted; in git history) (Win+R): overlay panel, same keys; ranking by `fzf --filter --scheme path --nth 2` (field 2 is the name with a leading `/`, so top-level names get the same bonus as deeper ones) over a per-reload list file in `$XDG_RUNTIME_DIR`; IPC target `runner` |
| `Switcher/WindowSwitcher.qml` | Mod+Tab window switcher, port of `~/scripts/niri_window-switcher.sh` (deleted; in git history): windows from `Niri.sortedWindows`, workspace gutter, a dot on the window you came from, one hint letter per window (app name first, then title, then any free key; kept per niri session in `$XDG_RUNTIME_DIR/qstest-switcher-letters.<socket>.json`), `/` for in-order fuzzy search, Delete closes, Esc quits. Closes when another real window gets focus (taking the keyboard reports focus on no window, which doesn't count). IPC target `switcher` |
| `Runner/runner-helper.sh` | The script's shell parts kept as-is: `list-dir`, `list-below` (fd), `dir`, `kind` (the xed/VSCodium text check), `run` (Alt+Enter rules) |
| `Osd/Osd.qml` | Bottom-center OSD for volume, brightness and mic mute; reacts to level changes from any source, quiet while the control center is open, and for 1 s after startup or a device switch; `Brightness.set(v, false)` changes the level without it (`Idle.qml`'s dimming). Also toasts: scripts' short messages in the same pill and spot, sized to the text (`Config.toastMaxWidth`), 3 s, never in the notification tray; IPC target `toast` (`info`/`warn`/`error <text>`, `icon <material icon> <text>`), used by the refresh-rate and scale scripts |
| `Dock/Dock.qml` | Per-screen vertical dock (left or right, 30px icons, 8px spacing, 1px border in the panel border colour, circle indicators, a dot per window, and one line along the whole icon instead for the focused app; attached to its screen edge: the panel reaches `overshoot` (`flyoutRadius` + 1) past it, so the corners and border on that side are off screen, like the attached flyouts, auto-hide via an input `mask` that shrinks to a 2px edge strip, also shown during niri overview); tooltips via `Widgets/Tooltip.qml`, right-click menu via `Bar/ContextMenu.qml`. Settings page: Dock |
| `Services/ClipboardHistory.qml` + `Clipboard/clip-helper.sh` | Clipboard history: `wl-paste --watch` runs the helper per copy (skips `CLIPBOARD_STATE=sensitive`), files + `index.json` in `~/.local/state/qstest/clipboard`, dedupe by sha1, 100 unpinned / 5 MB. Paste = copy, close, 200 ms, then Ctrl+V (Ctrl+Shift+V for terminals) via `wtype` only; without wtype it only copies. Clear-at-login uses a marker in `$XDG_RUNTIME_DIR` so config reloads don't clear |
| `Clipboard/ClipboardPanel.qml` | Launcher-style panel; IPC targets `clipboard` (panel) and `cliphistory` (`clear`) |
| `Services/Emoji.qml` + `EmojiPicker/EmojiPicker.qml` | Emoji picker (emoji key = `XF86Launch2`, Mod+.): every fully-qualified emoji in `emoji-test.txt`, found through `XDG_DATA_DIRS`, grouped as Unicode groups them ("Component" dropped). Single skin-tone variants hang off their base as `tones` (`Settings.emojiSkinTone`, the swatches at the bottom right); two-tone ones are dropped. Search: every word in the name, names starting with the query first. Enter types it with `wtype` after closing (200 ms, like the clipboard paste) without touching the clipboard; Shift+Enter or right-click copies with `wl-copy`. Recents (`Settings.emojiRecent`, 30) and skin tone are in state.json. Arrows always move the grid, Tab/Shift+Tab the category. IPC target `emoji` |
| `Services/Camera.qml` | Webcam privacy switch for the camera key (`XF86Launch3`/`XF86Launch1`): writes 0/1 to `authorized` on every USB video interface (class 0e) it may write, then on re-enable writes each to `/sys/bus/usb/drivers_probe`, since authorizing an interface doesn't rebind uvcvideo. Interfaces, not the device, so the webcam's HID sensors (light, presence) stay up. `status` = on/off/none. Toggling flips from where the camera is heading (a switch being written, or one queued behind it), not from `status`, so quick presses each count; `switched` comes from each write's own result and drives the OSD toast (`Osd.qml`). Always on after boot. IPC target `camera` (`toggle`/`on`/`off`/`status`) |
| `Services/NightLight.qml` | Singleton: night light through `wl-gammarelay-rs`, run while it's on; a new temperature goes to the running daemon with `busctl --user set-property rs.wl-gammarelay / rs.wl.gammarelay Temperature q <K>` (one call at a time, retried while it registers). wlsunset, before it, only took a temperature at start, so each change restarted it and flashed normal colours. The daemon is started again if it exits while on (on a reload the new one quits because the old one still holds the bus name). Screen recordings don't show gamma, so check changes by the daemon's PID and its `Temperature` property; `Settings.nightLight`/`nightLightTemperature`; IPC target `night` (`toggle`/`enable`/`disable`/`status`/`getTemp`/`setTemp`) |
| `Lock/Lock.qml` + `Lock/LockSurface.qml` | Session lock that replaces hyprlock. To a mockup Taylor chose (2026-12): no cards, everything straight on the blurred wallpaper: date and time (Inter Display DemiBold, no AM/PM) above, picture and name side by side over a round password field with an arrow button that does what Enter does, battery bottom left, power buttons bottom right. Before that it was three acrylic cards, and before those a copy of hyprlock (both in git history). It doesn't follow the panels' radius, border or attach settings. Everything is a share of the screen: sizes are the mockup's, in logical pixels of taylorpc's 1536x960 screen, and `px`/`fontPx` scale them by `unit`, the smaller of width/1536 and height/960 (like CSS's vmin), so it looks the same at any resolution or output scale; never use a bare pixel size there. `Settings.lockScale` (0.5 to 1.5, "Lock screen size") sizes the date/time group and the name/field group only (`sized`, `sizedFont`), each about its own centre (`at`), so they stay in place. To test the real lock, run a copy of the config whose `shell.qml` holds only `Lock` in a nested niri (`niri -c <config>` opens one as a window) with its own `XDG_CACHE_HOME`/`XDG_STATE_HOME`; never lock the real session. `WlSessionLock` + `PamContext`: PAM starts on lock, a password sent before PAM asks is held until it does, a failure shows "Wrong password. Try again." under the field ("Authentication failed" if PAM itself broke) until typing starts again, and starts over (every 2 s if PAM itself errors). PAM service `quickshell` (`quickshell.nix`), else `hyprlock`, else `login`, read at load (`blockLoading`) since a relock after a restart starts PAM at once and a PamContext can't change service while active. Fingerprint (ZBook): a second `PamContext`, `finger`, on PAM service `quickshell-fingerprint` (`pam_fprintd` alone, only where `services.fprintd` is on, so elsewhere its file is missing and nothing starts) runs beside the password one, never in the same stack, where each would wait for the other. It listens without a time limit; five failed tries (`max-tries`) turn it off until the next lock; any other failure (suspend, nothing enrolled: PAM doesn't tell them apart) is retried every 2 s, ten times. The field says "Password or fingerprint" if `fprintd-list` finds enrolled fingers when the shell starts (`fingerProbe`; waiting for PAM showed "Password" for a moment on the first lock after boot), or once the reader has asked for a finger. A finger isn't input to niri, so unlocking with one calls `Idle.wake()` to turn the screen back on. Locking fades in like hyprlock (0.3 s): a copy of the lock screen (`qstest:lockfade`, holding keyboard and mouse) fades in over the desktop first, starting 80 ms after its first frame because a first frame takes up to 37 ms to reach the screen (measured with grim, unlocked; both delays were 250 ms before), then the real lock takes over and the copy goes once niri confirms. The copy is `animated: false` (dots shown as they stand, not replayed) and `layer.enabled` (faded as one layer; faded piece by piece its black backdrop darkened the middle of the fade). Unlocking also waits 80 ms after the copy's first frame before letting go (too soon shows the bare desktop for a frame), and `fade` is never reset to 1 on finishing (the copy's window outlives `unlocking` by a frame). While a check runs the arrow dims and nothing turns red: red means wrong. The background is `Widgets/BlurredWallpaper.qml`, its first picture loaded synchronously (normally a cache hit on the backdrop's decode; decoding per surface once froze animations for 140 ms when the real lock and the unlock copy appeared). The auto-change keeps running under the lock, so a new wallpaper can arrive while locked: the lock's colours (`Lock.colors`, use these in `Lock/`, not `Theme`'s) are held from the change, the new picture waits once loaded (`holdBackground`) until `Wallpaper.colorsCurrent` (matugen done), and picture and colours crossfade together over `wallpaperFadeDuration` (15 s fallback). No spinner while a check runs: a right password unlocks too fast for one to mean anything (a ring like the boot splash's was there until 2026-11; in git history). Typing dots: newest fades in on Hyprland's default curve over 1.3 s and snaps to full on the next key; once the field is full the row glides left on the same curve over 1.2 s, by animating an offset set on each key (animating x itself glided the dots in from the left edge when a new lock surface got its width, e.g. typing during the fade-in); matched frame by frame to a recording of hyprlock. A PAM error that wasn't a password check keeps what's being typed. While locked a marker `$XDG_RUNTIME_DIR/qstest-locked.<display>` stays; `locked` is read from it before the lock exists, so a restarted shell locks again and a reload never drops the lock (niri keeps the session locked if the shell dies; a reload that changes the lock's code while locked kills the shell with a protocol error, and the restart relocks). Can't be tested from Claude's sandbox: its /etc lacks the PAM files and setuid helpers. `qs ipc call lock preview` shows it in an overlay with real authentication (success closes it), for trying PAM safely. IPC target `lock` (`lock`/`isLocked`/`isSecure`/`preview`); Like hyprlock, the lock screen dying while locked ends the session: `lock-session.sh` starts `scripts/hypridle/lock-guard.sh` (user unit `lock-guard.service`) once niri confirms the lock, and it quits niri if quickshell.service's main process dies or changes before the marker is gone (greetd's next session comes up locked). So a reload that crashes the shell while locked logs out. `scripts/hypridle/lock-session.sh` (Mod+L, hypridle, Settings' lock and sleep commands, lock-at-login) and `is-locked.sh` (hypridle's "if locked" rules) wrap it. On a successful unlock it fades out like hyprlock (0.4 s, OutQuart, measured from a recording): niri draws a red backdrop, never the session, behind a see-through lock and has no unlock animation, so a copy of the lock screen goes up on the overlay layer (`qstest:lockfade`), the session unlocks once the copy's first frame is drawn (300 ms fallback), and the copy fades. hyprlock and its config are gone; the PAM fallback to `/etc/pam.d/hyprlock` only matters on a system not yet rebuilt |
| `KeyPressMenu/KeyPressMenu.qml` | Key press menu that replaced wlr-which-key (Mod+X): centred panel, each row a small key box and its description, 32 px high (wlr-which-key's arrows and monospace keys went in 2026-12; no icons, since the entries are Taylor's to edit); keys shown as typed, a capital needs Shift; a key runs its entry's command with `sh -c`, any other key closes. Entries are `Settings.keyPressEntries` (list of `{key, desc, cmd}`), edited on the Key press menu settings page (rows keyed by index so editing one keeps the cursor). The Column's width is the widest row's implicitWidth: rows sized to the Column collapse it to 0. IPC target `keypress` |
| `FilePicker/FilePicker.qml` + `shell.qml` | GNOME's file dialog (Nautilus, through xdg-desktop-portal) for the notepad and the snipping tool: `openFiles()`/`saveFile()`, then `done(paths)`, empty when cancelled. Under the gtk3 platform theme Qt's `FileDialog` is GTK's file chooser instead, and `xdgdesktopportal`, the theme that asks the portal, loses the shell's icons, colours and font unless `XDG_CURRENT_DESKTOP` has GNOME in it (launched apps would inherit both). So `shell.qml` shows the dialog from its own `qs` process under that theme. It opens it with `Qt.callLater`: straight from `Component.onCompleted` nothing appears |
| `SnippingTool/SnippingTool.qml` + `snip-helper.sh` | Snipping tool that replaced `scripts/snipping-tool.sh` and its yad dialogs: centred panel for mode (Region/Window/Screen, keys R W S) and delay (0-5); Print opens it, Ctrl+Print goes straight to region (IPC target `snip`: `open`/`toggle`/`region`). The panel fades before the capture so it isn't in the shot. Region freezes the screens first: `grim -t ppm -o <output>` takes a still per screen, a `qstest:snip-freeze` Overlay window per screen shows it (mapped once grim is done, not on the image's status: mapping rebuilds the window, which reloads the image, and that looped), and slurp and grim run over those stills; one region select at a time (`selecting`). Not Quickshell's `ScreencopyView`: a capture with it left Qt holding a deleted screen, and the next layer window to hide (a closing flyout, the notification pop-ups) crashed the shell in `QWaylandSurface::oldestEnteredScreen`, about one region shot in three with a bar flyout open (Qt 6.12, Quickshell 0.3.2 and master); 0 in 28 with grim. `snip-helper.sh capture MODE FILE` does grim/slurp/niri screenshot-window (exit 2 = Esc in slurp). Each shot is its own object: wl-copy, then `notify-send --action=save --wait`; Save (or a click on the notification) opens `FilePicker/`'s "Save As", queued if one's already open, after closing any flyout. Files live in `$XDG_RUNTIME_DIR/snipping-tool` until the notification is answered |
| `NightLight/NightLightPanel.qml` | "Night Mode Strength" panel that replaced `scripts/night-light-temperature.sh` and its yad slider: turns night light on when opened, 6000K left to 2500K right in 100K steps (arrow keys too), sent to `NightLight.setTemperature` at most every 50 ms; Esc/Enter/Close/click outside closes. IPC target `nightpanel`; Key press menu N |
| `PowerMenu/PowerMenu.qml` | Power menu: a centred acrylic panel floating over the desktop like the launcher, always bordered, `flyoutRadius` corners, nothing dimmed behind it (Taylor's choice; until 2026-12 it was full-screen over the blurred wallpaper and copied wlogout, in git history). Each button is 112x119 with a Material icon (Windows: `WindowsLogo`) and its name (not its key: Taylor's choice), and the launcher's selected-row colour on hover. Keys L/E/Z/S/R/W, Esc or a click outside closes. Every button's command and whether it shows are settings (Power page: `lockCommand`, `logoutCommand`, `sleepCommand`, `shutdownCommand`, `restartCommand`, `windowsCommand`, `powerMenuShow*`), run through `Services/Power.qml`; hidden buttons are gone, the card shrinks and their keys stop working. Ctrl+Alt+Delete, the key press menu and the Lock/Sleep/Logout/Shutdown/Reboot launcher entries open it; IPC target `powermenu` |
| `Polkit/PolkitDialog.qml` | The polkit authentication agent (`Quickshell.Services.Polkit`); can't register while another agent runs ; same `WallpaperBackdrop` as the other panels and no dimming behind it (Taylor's choice) |
| `Whisrs/WhisrsPill.qml` | Port of Taylor's old WhisrsPill plugin, styled and placed like `Osd.qml`'s toasts and hidden while the OSD is up (`osdShown`, same spot); IPC target `whisrs` (`started`/`stopped`, called by whisrs's hooks) |
| `Theming/` | `generate.sh` (run by `Services/Wallpaper.qml`): the shell palette, a 16-colour terminal palette (`term16.py`, imported as `term16`), app templates adapted from DankMaterialShell's (MIT; `templates.toml` + `templates/`) written to `shell-*` names the app configs include, then Taylor's own `~/.config/matugen` templates, then kitty/Ghostty reload. The shell runs it on every reload, so it exits at once when `~/.cache/qstest/generated` holds the same wallpaper/scheme/seed and nothing in `Theming/`, the wallpaper or `~/.config/matugen/config.toml` is newer |
| `Launcher/Launcher.qml` | Full-screen transparent overlay PanelWindow with a centered panel; `IpcHandler` target `launcher` (`toggle`/`open`/`close`). Typing in niri's overview has its own search, below |
| `Launcher/OverviewSearch.qml` | App search in niri's overview (tapping Super opens that): a bar centred in the free space above the current workspace (a quarter of the screen at niri's default 0.5 zoom), with one row of five results under it while you search; sizes in `Common/Config.qml`. Hidden while a centred panel is open; opening the overview closes any centred panel, flyout or menu (`Popouts.closeAll()`). The bar is a full-screen Overlay window (`qstest:overview-search`) that only takes input on the bar, and no keyboard, until you search. Typing reaches it through a 1x1 window per screen (`qstest:overview-keys`, Top layer, OnDemand focus while the overview is open) that niri focuses, and sends the key to, when something is typed (`focus-on-type-in-overview` in niri's `rules.kdl`, 26.12+); until then the overview keeps the keyboard and its own keys. It drops its focus once the search has the keyboard, and after a key that doesn't start one (space, Ctrl+A), because niri doesn't take it back by itself. Its items get the focus in advance (`onReadyChanged`), or Qt drops the first letter; that does nothing while another shell window has the keyboard, so it waits for the search window's `Window.active` to go false, or the second search in one overview loses its first letter |

Imports use Quickshell's `qs.<Dir>` module system (`import qs.Common`, etc.).
Singletons are just files with `pragma Singleton`; there are no qmldir files.
Inline `component`s don't reliably see ids of the file around them, so menu
rows emit `clicked` and the code that uses them does the outer work.

## Decisions already made (and why)

- **Windows come from niri IPC, not `ToplevelManager`.** Running apps are
  ordered by layout: output, workspace idx,
  `layout.pos_in_scrolling_layout` column, then row. Activate and close also
  go through niri.
- **Apps start through niri** (`Apps.launch`, `Niri.spawn`), not
  `entry.execute()` or `execDetached`: those stay in quickshell.service's
  cgroup, and systemd kills them when the shell restarts or crashes. niri
  gives each its own scope. Short-lived helpers still use `execDetached`.
- **Repeaters are keyed by ids.** Their models are plain window ids (or app
  ids when grouped), and each delegate looks up `Niri.windows[id]`. niri sends
  new JSON objects on every change, so keying by object would rebuild every
  delegate (and lose hover state) whenever a title changes.
- **Better Running Apps started as a port of Taylor's old plugin of that
  name** (the original is in git history under `dot_config/dms/plugins/`). `Bar.qml` passes the bar's real free space in as
  `allottedPrimarySize`. Every pill is the same width, however short its title (Taylor's choice;
  widths that followed the title were tried in 2027-01): `runningAppsFullTitleWidth`
  plus 28 for the icon, shrinking together when space runs out, then icon-only. Only the horizontal layout was ported. Its plugin
  settings are `Settings.runningApps*`, on the settings window's Taskbar page.
- **The bar's buttons look like Windows 11's** (Taylor's choice from mockups,
  2027-01): rounded 6px highlights drawn inside each widget
  (`Theme.barHighlight*`) in neutral grey, not the panels' primary tint; the
  dock's round dot under each app's icon, a `primary` pill for the focused one; cut-off titles
  fade out (a `MultiEffect` mask, so the strip starts on a whole physical
  pixel to stay sharp). The dock keeps its own look.
- **Better Clock is ported from Taylor's old plugin of that name**
  (horizontal only). Its click emits
  `clockClicked`.
- **The palette is read live from `~/.cache/qstest/colors.json`**, which
  `Services/Wallpaper.qml` writes by running `matugen image <wallpaper> --json hex
  --dry-run --source-color-index 0` (the index flag skips matugen's interactive
  prompt). `QSTEST_COLORS_FILE` points `Theme.pick` at another matugen JSON.
  Taylor found a neutral palette bland, so the Wallpaper settings page has
  three colour knobs in `Settings`: `matugenScheme` (incl. vibrant),
  `colorfulSeed` (`--prefer saturation` instead of `--source-color-index 0`,
  more wallust-like). The surface tint lives on the Appearance page:
  `surfaceTint` (0..1) of `Theme.tintColor` (`surfaceTintColor`: matugen
  primary/secondary/tertiary, or `custom` = `surfaceTintCustom` hex, with a
  "Pick" button using `niri msg pick-color`) is blended into `surface*` in
  `Theme.tint()`; `pick()` returns strings, so it goes through `Qt.color()`
  first. The panel border (`Theme.blurBorder`, every panel and flyout and
  the dock, but not the taskbar) is set the same way: `borderColor` (+ outline/text),
  `borderColorCustom`, `borderOpacity`; attached, the control center,
  calendar and notepad only get it with `attachedPanelBorder`
  (`Theme.edgePanelBorder`). Both use `Theme.namedColor()` and
  the settings window's `ColorSetting` component.
- **Fonts are settings** (Appearance): `Settings.fontFamily` + `fontWeight`
  ("regular"/"medium") feed `Theme.fontFamily`/`fontWeight`, which
  `StyledText` and every TextInput/TextEdit use; `monoFontFamily` feeds
  `Theme.monoFamily` (settings-window command/colour fields). Default Inter + medium renders identically to the old
  "Inter Medium" family name (checked pixel for pixel on the bar). The runner uses the
  shell font, not monospace (Taylor's choice). Don't hard-code font names.
- **Animations follow one setting**, `Settings.animationDuration` (ms,
  110 by default, 0 = off) via `Theme.animDuration` / `animShort`. Panels use
  `Widgets/PanelMotion.qml`: bind `shown`, animate with `progress`, and use
  `mapped` as the window's `visible` so it stays up through the close. Centred
  panels fade and grow from 95%, bar flyouts rise 16px, the notepad slides,
  notification pop-ups slide in and out from the screen edge at twice the
  duration (`Notifications.popupSlideDuration`). The wallpaper crossfade has its own `wallpaperFadeDuration`.
  `QSG_USE_SIMPLE_ANIMATION_DRIVER=1` (`shell.qml`) makes them follow the
  clock; see the comment there. Opening a panel builds its window, about
  20-40 ms before its first frame on power-saver (the x-ray blur is hardly
  any of it), so at 50 ms a panel is nearly in place when it first shows.
  Keeping the notepad mapped avoids that but breaks it: niri only gives an
  on-demand layer surface the keyboard when it maps.
- **Opacity and blur are global settings** (Appearance page):
  `Settings.surfaceOpacity` feeds `Theme.barBackground`/`popupBackground`, which
  every panel uses; `Settings.blur` switches the `BackgroundEffect` region on
  every layer-shell window (each re-applies on `onBlurChanged`). Blur
  *strength* is niri's (one `blur {}` block), so `Services/NiriBlur.qml`
  writes `~/.local/state/qstest/niri-blur.kdl` (offset =
  strength / 14) and reports whether config.kdl includes it. niri ignores the
  blur protocol on normal windows: the settings window only blurs through a
  niri window-rule (app-id `org.quickshell`, title `Shell Settings`), which
  NiriBlur writes into the same file only while `Settings.blur` is on, along
  with a `^qstest:` layer rule that keeps niri's x-ray off. X-ray
  (`Settings.blurXray`: blur shows only the wallpaper) is the shell's own,
  `Widgets/WallpaperBackdrop.qml`, because niri's has jagged corners: the
  wallpaper blurred by a `MultiEffect` at quarter size (full size below
  strength 10; `blurMax` from the strength slider, 0 = no blur, while 0 for
  niri's own blur is its default strength), lined up with the screen, as a `z: -1` child under each
  panel's colour, so it shares the panel's shape, opacity, scale and slide
  and cancels them out to stay put. While active it also draws the panel's
  colour (`tint`), and the panel takes `color: backdrop.panelColor`
  (transparent then): wallpaper and tint are clipped and antialiased once,
  together. With the tint on the panel, an edge between physical pixels (at
  1.875, the battery flyout's left edge sat at x = 2167.5) let more
  wallpaper through than the inside, a bright 1px line. The fill also covers
  the ring under the panel's border, which Qt leaves unpainted. Where the window sits is worked out from
  its anchors and margins (the bar's is the only exclusive zone a window has
  to allow for). `Wallpaper.xrayBackdrop` says when it's on, and every
  surface drops niri's blur then. It covers every shell surface; the settings
  window is a normal window the shell can't place, so its window rule keeps
  niri's x-ray. It also keeps flyouts the bar's colour: maximized windows stop
  at the bar, so the bar only ever has the wallpaper behind it, and a flyout
  blurring a window turned grey next to it.
  **Acrylic** (`Settings.acrylic`, `acrylicOpacity`/`acrylicTint`/
  `acrylicLuminosity`/`acrylicGrain`) is a mode of that same backdrop, modelled on Windows 11:
  `Shaders/panel-acrylic.frag` gives the blurred wallpaper the brightness of
  `Theme.acrylicBase` (surface_container with the surface tint), pulls
  its hue towards it, lays that colour over it (`acrylicOpacity`, what
  darkens it when the luminosity is low), and adds grain. `surfaceOpacity`
  doesn't touch acrylic panels: at 80% it would bury the effect. Its blur is
  `gaussian.frag` (sigma = strength * 0.4 px), not the `MultiEffect`, whose
  leftover sharp detail came out as hard patches of colour. X-ray only:
  niri's blur has `noise` and `saturation` but no luminosity blend, so with
  x-ray off (and always in the settings window, which doesn't use
  `WallpaperBackdrop`) panels look as they do without it. Off, the
  launcher is pixel-identical to before acrylic existed.
  Notification pop-ups share one window, so each card adds a child `Region`
  to the window's blur region.
  Keys map matugen roles (e.g. `surfaceText` = `on_background`). Bar, dock and popups =
  `surface_container` @ the opacity setting (the bar used the darker `surface`
  until Taylor wanted them to match), launcher border = `primary` @ 0.8.
- **Edge panels attach or float** (`Settings.attachPanels`, default on):
  attached, the control center, clock flyout and notepad have no gap;
  floating keeps the gap. The control center and clock flyout use
  `Settings.flyoutRadius` either way: attached, they reach
  `Theme.flyoutOvershoot` (radius + 1) past the window's bottom and right,
  so those corners and borders are off screen and only the top-left corner
  is rounded; their content and menus keep clear of that strip, and the
  blur region is intersected with the window. The attached notepad is
  square with a left border only (`Widgets/PanelEdges.qml`). The tray flyout
  attaches to the taskbar only (still centred over the chevron), reaching
  `flyoutOvershoot` past its bottom, with `flyoutRadius` and
  `edgePanelBorder` like the others. Each panel re-applies its blur region
  when these change. `flyoutRadius` ("Panel corner radius" in settings) is
  every panel's: the centred ones, menus and dock too, not the lock screen.
  `Theme.cornerRadius` is fixed at 12, for the parts inside a panel.
- **The bar was matched pixel by pixel to Taylor's previous bar** on taylorpc
  (scale 1.875), by capturing both with grim and comparing column extents.
  Sizes snap to physical pixels: widget 26.67 / bar 37.33 (50 / 70 px), so
  text is 12px and control-center icons 16px; widget padding is 6 ×
  widgetThickness / 30 (5.33), or `Theme.barButtonPadding` (7) for the battery,
  status icons and clock; 4px end margins; Text.NativeRendering for text
  and icons. The right-side widgets and the running-app pills
  sit edge to edge (no gaps in what's clickable); two 1px
  offsets in `Bar.qml` are measured values (commented). The workspace pills: active
  1.05×, inactive 0.7×, height 0.5× widget thickness, spacing 8.
- **The tray is collapsed behind a chevron** (`Config.collapseTray`),
  Windows-style.
- **Icon names and thresholds** (battery ladder, `wifi` /
  `wifi_2_bar` / `wifi_1_bar` / `wifi_off`, the volume rules).

## Verification so far

Checked live on taylorpc with grim screenshots and `qs ipc`. Things that need
a pointer (hover, clicks, drags) are usually Taylor's to check.

## Likely next steps

1. After the switch: check the gaps above, then move `.quickshell` to
   chezmoi-managed files.
2. Launcher extras: usage-based ordering, a `>` command runner.
3. Maybe rename the `qstest` names (state dirs, namespaces, env vars) now
   that it isn't a test.

## Taylor's preferences

- Config files belong in the chezmoi tree, not generated from Nix. He doesn't
  use home-manager.
- Plain comments that explain why. No long `----` banner or divider lines.
- He wants changes he can follow. Explain what changed and why in a sentence
  or two; no long recaps.
