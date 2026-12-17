{ pkgs, ... }:

let
  # One set of numbers for both the Plymouth theme and the niri splash: the
  # logo sits in the same place in each, so the handoff between them does
  # not move it. Change them in the shared file, not in either package --
  # htpc.nix draws the same mark from it.
  splashLogo = import ./components/assets/splash-logo.nix;
in
{
  imports = [
    ./components/claude-desktop.nix
    ./components/davinci-resolve.nix
    ./components/greetd.nix
    ./components/llm-chat.nix
    ./components/niri.nix
    ./components/niri-splash
    ./components/quickshell.nix
    ./components/power-management.nix
    ./components/roland.nix
    ./components/thunar.nix
    ./components/whisrs.nix
  ];

  programs = {
    direnv.enable = true;
    localsend = {
      enable = true;
      # nixpkgs' localsend 1.18.0 links libz.so.1 but leaves zlib off the
      # binary's RPATH, so it fails to start. Put zlib on its library path
      # with a wrapper instead of rebuilding the Flutter app. Drop this
      # once `ldd .../app/localsend/localsend_app` finds libz by itself.
      package = pkgs.symlinkJoin {
        name = "localsend-${pkgs.localsend.version}";
        paths = [ pkgs.localsend ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/localsend_app \
            --prefix LD_LIBRARY_PATH : ${pkgs.lib.makeLibraryPath [ pkgs.zlib ]}
        '';
        inherit (pkgs.localsend) meta;
      };
    };
    nix-ld.enable = true;
    obs-studio.enable = true;
  };

  myOptions = {
    claude-desktop = {
      enable = true;
      passwordStore = "gnome-libsecret";
      closeToTray = false;
    };

    # nixpkgs' release (v0.3.2), not Quickshell master.
    quickshell.source = "stable";

    whisrs = {
      enable = true;

      # Must match model_path in dot_config/whisrs/config.toml. The hash is
      # the ggml file's own: `nix hash file --sri` on the copy setup fetched.
      models."small.en" = "sha256-xhONbVjsyDIgl+D5h8MvG+i7ChhTKj+I9zTRu/nEHl0=";
    };

    # Nothing unlocks a laptop but a person, so a prompt nobody is answering
    # means it was left on - often in a bag after a lid-open or a stray
    # power-button press. Turn it off instead of cooking the battery.
    luksIdlePoweroff.enable = true;

    # Holds the desktop until the shell is drawn. Plymouth's boot spinner is
    # separate and unaffected.
    niri-splash = {
      enable = true;
      # The bar, and the shell's "ready" marker, which appears once the
      # wallpaper picture has loaded (about 1.5 s after the bar). Not the
      # dock: auto-hidden it isn't visible at login, and with it turned off
      # the splash would wait its full 20 s.
      namespaces = [ "qstest:bar" "qstest:ready" ];
    } // splashLogo;
    
    # The theme's defaults are the laptop case: black until the passphrase
    # field, which comes up the moment it is asked for (no clevis or TPM
    # here), then logo and spinner once the disk opens.
    plymouth = {
      enable = true;
      theme = "minimal";
      themePackages = [
        (pkgs.callPackage ../pkgs/plymouth-theme-minimal/package.nix splashLogo)
      ];
    };
  };

  environment.systemPackages = with pkgs; [
    moonlight-qt
    obsidian
    remmina
    vscodium
  ];
}
