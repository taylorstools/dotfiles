{ config, pkgs, lib, ... }:

let
  # Qt 6 apps use GNOME's file dialog (through xdg-desktop-portal) only under
  # Qt's xdgdesktopportal theme; under niri's gtk3 (misc.kdl) they show GTK's.
  # That theme takes its icons, colours and font from the gtk3 one only if the
  # desktop's name has GNOME in it. Set per app, since other apps go by the
  # desktop's name too. hiPrio puts the wrapper ahead of the plain package,
  # which default.nix installs on every host.
  withGnomeFileDialog = bin: package: lib.hiPrio (pkgs.symlinkJoin {
    name = "${lib.getName package}-gnome-file-dialog";
    paths = [ package ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram "$out/bin/${bin}" \
        --set QT_QPA_PLATFORMTHEME xdgdesktopportal \
        --set XDG_CURRENT_DESKTOP niri:GNOME
    '';
  });
in
{
  imports = [
    ./keyd.nix
  ];

  programs.niri.enable = true;
  programs.dconf.enable = true;

  services.gnome.gnome-keyring.enable = true;

  systemd.packages = [ pkgs.libinput-gestures ];

  qt = {
    enable = true;
    platformTheme = "gnome";
    style = "adwaita-dark";
  };

  xdg.portal = {
    enable = true;
    extraPortals = with pkgs; [
      xdg-desktop-portal-gtk
      xdg-desktop-portal-gnome
    ];
    config.common.default = "gtk";
  };

  nixpkgs.overlays = [
    (final: prev: {
      # niri-session calls `systemctl --user import-environment` and
      # `dbus-update-activation-environment --all` with no variable list, which
      # systemd deprecated - it prints a warning at every login and logout.
      # Spell the names out at runtime: identical behaviour, no warning.
      # Drop once https://github.com/YaLTeR/niri/issues/254 lands upstream.
      #
      # Patched in a thin wrapper rather than with overrideAttrs on niri
      # itself: changing niri's own derivation means cache.nixos.org never
      # has it, so every nixpkgs bump that touches any of its dependencies
      # recompiled niri from source. Here the niri binary stays the cached
      # build and only the niri-session script is replaced.
      niri = final.symlinkJoin {
        inherit (prev.niri) name pname version meta passthru;
        paths = [ prev.niri ];
        postBuild = ''
          rm "$out/bin/niri-session"
          substitute ${prev.niri}/bin/niri-session "$out/bin/niri-session" \
            --replace-fail \
              'systemctl --user import-environment' \
              'systemctl --user import-environment $(env | sed -n "s/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p")' \
            --replace-fail \
              'dbus-update-activation-environment --all' \
              'dbus-update-activation-environment $(env | sed -n "s/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p")'
          chmod +x "$out/bin/niri-session"
        '';
      };

      # Nautilus is GNOME's file dialog. It crashes, and no dialog shows, when
      # the app gives an X11 parent window, which VLC (Qt 5) does even on
      # Wayland: it then uses Mutter's X11 protocol without checking that the
      # compositor has it, and niri doesn't. Builds from source, about half a
      # minute. Only a warning if the line is gone, so an upgrade still goes
      # through; drop this once `vlc`, Ctrl+O works without it.
      nautilus = prev.nautilus.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          substituteInPlace subprojects/libgxdp/src/gxdp-wayland.c --replace-warn \
            "  mutter_x11_interop_set_x11_parent (x11_interop, wl_surface, parent_xid);" \
            "  if (x11_interop) mutter_x11_interop_set_x11_parent (x11_interop, wl_surface, parent_xid);"
        '';
      });
    })
  ];

  # The lid-close bind in dot_config/niri/custom/misc.kdl locks the session and
  # then runs `sleep 1; systemctl suspend` itself. logind's own default,
  # HandleLidSwitch=suspend, acts on the same lid event and gets there first:
  # the machine is already asleep while the bind is still inside `sleep 1`.
  # CLOCK_MONOTONIC stands still through suspend, so that second runs out only
  # after the lid opens - and its `systemctl suspend` puts the laptop straight
  # back to sleep a moment after it woke. That second suspend is the screen
  # and keyboard going dark right after opening the lid.
  #
  # Hold logind's lid handling for as long as niri is up, so the bind is the
  # only thing acting on the lid (the same inhibitor GNOME and KDE take). At
  # the greeter or a TTY nothing holds it, and logind suspends on its own.
  # Check with: systemd-inhibit --list
  systemd.user.services.niri-lid-inhibit = {
    description = "Hold logind lid handling while niri handles the lid";
    wantedBy = [ "niri.service" ];
    bindsTo = [ "niri.service" ];
    after = [ "niri.service" ];
    serviceConfig = {
      ExecStart = lib.concatStringsSep " " [
        "${pkgs.systemd}/bin/systemd-inhibit"
        "--what=handle-lid-switch"
        "--who=niri"
        # Quoted for systemd's ExecStart parser, which splits on spaces.
        "\"--why=niri's lid-close bind locks and suspends\""
        "--mode=block"
        "${lib.getExe' pkgs.coreutils "sleep"} infinity"
      ];
      Restart = "on-failure";
    };
  };

  environment.systemPackages = with pkgs; [
    ghostty
    gnome-calculator
    gparted
    grim
    gsettings-desktop-schemas
    loupe
    nwg-look
    python3
    showtime
    slurp
    (tesseract.override { enableLanguages = [ "eng" ]; }) # ocr-snip.sh
    xed-editor
    xsettingsd
    xwayland-satellite
    (withGnomeFileDialog "qbittorrent" qbittorrent)
  ] ++ lib.optional config.programs.obs-studio.enable
    (withGnomeFileDialog "obs" config.programs.obs-studio.finalPackage);
}