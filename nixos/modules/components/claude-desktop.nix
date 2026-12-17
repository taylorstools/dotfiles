{ config, lib, pkgs, inputs, ... }:

let
  cfg = config.myOptions.claude-desktop;
  system = pkgs.stdenv.hostPlatform.system;
  upstream = inputs.claude-desktop.packages.${system};

  # Only env vars and Chromium flags reach this build. CLAUDE_USE_WAYLAND and
  # CLAUDE_PASSWORD_STORE are read by upstream's scripts/launcher-common.sh,
  # which only the .deb and .rpm formats install: nix/claude-desktop.nix copies
  # usr/lib and usr/share out of the official .deb and makeWrappers the Electron
  # ELF itself, so no launcher script exists here to interpret them. Setting
  # them is a no-op; a raw --password-store is the knob.
  flags =
    lib.optionals (cfg.passwordStore != null)
      [ "--password-store=${cfg.passwordStore}" ];

  # The app keeps this preference in its own state file, next to trusted folders
  # and MCP servers, and rewrites that file as it runs. So only the one key is
  # set, before launch, and only when it differs. Never while the app is
  # running (SingletonLock), and a failure here never stops the launch.
  applyPreferences = pkgs.writeShellScript "claude-desktop-preferences" ''
    set -euo pipefail
    dir="''${XDG_CONFIG_HOME:-$HOME/.config}/Claude"
    conf="$dir/claude_desktop_config.json"
    [ ! -L "$dir/SingletonLock" ] || exit 0
    ${pkgs.coreutils}/bin/mkdir -p -m 700 "$dir"

    current='{}'
    [ ! -s "$conf" ] || current="$(${pkgs.coreutils}/bin/cat "$conf")"
    want=${lib.boolToString (cfg.closeToTray == true)}
    ${pkgs.jq}/bin/jq -e --argjson want "$want" \
      '.preferences.menuBarEnabled == $want' <<< "$current" > /dev/null && exit 0

    tmp="$(${pkgs.coreutils}/bin/mktemp "$conf.XXXXXX")"
    trap '${pkgs.coreutils}/bin/rm -f "$tmp"' EXIT
    ${pkgs.jq}/bin/jq --argjson want "$want" \
      '.preferences.menuBarEnabled = $want' <<< "$current" > "$tmp"
    ${pkgs.coreutils}/bin/mv "$tmp" "$conf"
  '';

  wrapped = pkgs.symlinkJoin {
    name = "claude-desktop-wrapped";
    paths = [ cfg.package ];

    # symlinkJoin constructs a bare stdenvNoCC derivation, so meta does not
    # come along with the paths: without this the result carries no license
    # or sourceProvenance and reports itself only as claude-desktop-wrapped.
    inherit (cfg.package) meta;

    # Not makeWrapper: it execs, and so does the FHS launcher, leaving bwrap
    # as the launched process itself. The FHS env runs bwrap --die-with-parent,
    # so whatever started it must outlive it. niri's spawn double-forks, and
    # since bubblewrap 0.13 (nixpkgs, Nov 2026) its short-lived middle process
    # exiting kills a cold start before Electron prints anything: the Copilot
    # key bind did nothing while the dock and launcher still worked. This shell
    # waits instead, so bwrap's parent lives as long as the app. The trailing
    # exit keeps bash from exec'ing the last command.
    postBuild = ''
      rm $out/bin/claude-desktop
      cat > $out/bin/claude-desktop <<'EOF'
      #!${pkgs.runtimeShell}
      ${lib.optionalString (cfg.closeToTray != null) "${applyPreferences} || true"}
      ${lib.escapeShellArgs ([ "${cfg.package}/bin/claude-desktop" ] ++ flags)} "$@"
      exit $?
      EOF
      chmod +x $out/bin/claude-desktop
    '';
  };
in
{
  options.myOptions.claude-desktop = {
    enable = lib.mkEnableOption "Claude Desktop";

    package = lib.mkOption {
      type = lib.types.package;
      default = upstream.claude-desktop-fhs;
      defaultText = lib.literalExpression
        "inputs.claude-desktop.packages.\${system}.claude-desktop-fhs";
      description = ''
        Which Claude Desktop build to install. The -fhs variant runs the app
        under bubblewrap inside an FHS environment, which is what lets MCP
        servers shell out to npx, uvx, or docker. It also supplies qemu_kvm,
        an OVMF compat shim and virtiofsd on the paths Cowork probes. The
        plain build does neither.
      '';
    };

    passwordStore = lib.mkOption {
      type = lib.types.nullOr (
        lib.types.enum [ "basic" "gnome-libsecret" "kwallet5" "kwallet6" ]
      );
      default = null;
      description = ''
        Credential backend passed to Electron as --password-store=.

        Left null, Chromium's own os_crypt autodetection owns the decision.
        That is what upstream settled on in #763 ("no default launcher flag
        may shadow an official code path"): the autodetect deliberately
        declines weak persistence on sessions that cannot do better, rather
        than storing tokens unsafely.

        The autodetect keys on XDG_CURRENT_DESKTOP, so it only resolves on a
        session it recognises. Under niri - or sway, Hyprland, any other
        wlroots compositor - it falls through to the plaintext "basic" store
        and the app warns that the sign-in will not be saved; name the backend
        here on those hosts. gnome-libsecret needs a secret service running and
        unlocked, which services.gnome.gnome-keyring.enable provides.
      '';
    };

    closeToTray = lib.mkOption {
      type = lib.types.nullOr lib.types.bool;
      default = null;
      description = ''
        Whether the app shows a tray icon and closing its window hides it there
        (true), or there is no tray icon and closing the window quits (false).
        Applied at each launch, so it overrides the app's own menu bar setting.
        Left null, the app's setting is not touched.
      '';
    };

    cowork = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Load vhost_vsock, which Cowork's KVM guest needs for host/guest
        transport; there is no /dev/vhost-vsock node until the module is in.

        This is the whole host-side gate on NixOS. Upstream also warns about
        kvm group membership, but that is a Debianism: nixpkgs leaves
        systemd's dev-kvm-mode at its 0666 default, and the udev rule for
        /dev/vhost-vsock uses the same mode.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ wrapped ];

    boot.kernelModules = lib.optionals cfg.cowork [ "vhost_vsock" ];
  };
}
