{
  description = "Taylor's NixOS flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    nix-flatpak.url = "github:gmodena/nix-flatpak";

    davinci-resolve = {
      url = "git+http://git.lan:3000/taylorstools/davinci-resolve-studio-nixos-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Pinned to a commit: asus-keyboard.nix applies a local patch to this
    # tool's BPF program, and an upstream change could stop it applying and
    # fail the nightly upgrade. The repo has no release tags. To update, check
    # the patch still applies against the new commit, then change the rev.
    asus-px-keyboard-tool = {
      url = "github:a-chaudhari/asus-px-keyboard-tool/73369ea136853aed95513886f130c4072bd94ca6";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.1.0";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rust-overlay.follows = "rust-overlay";
    };

    # Only here so lanzaboote can follow it. The rust-overlay pinned in
    # lanzaboote's own lock uses stdenv.isLinux/isDarwin, which current
    # nixpkgs flags as deprecated on every eval; a current rust-overlay doesn't.
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    quickshell = {
      url = "git+https://git.outfoxxed.me/quickshell/quickshell";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    whisrs = {
      url = "github:y0sif/whisrs";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    claude-desktop = {
      url = "github:aaddrick/claude-desktop-debian";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    orchis-src = {
      url = "github:vinceliuice/Orchis-theme";
      flake = false;
    };
  };

  outputs = inputs@{ self, nixpkgs, ... }:

  let
    system = "x86_64-linux";
    pkgs = import nixpkgs { inherit system; };

    mkHost = hostName: nixpkgs.lib.nixosSystem {
      inherit system;

      specialArgs = {
        inherit self inputs;
      };

      modules = [
        inputs.disko.nixosModules.disko
        ./modules/default.nix
        ./hosts/${hostName}/configuration.nix
        ./hosts/${hostName}/hardware-configuration.nix
      ];
    };

    # Automatically create hosts based on dirs in "hosts" folder
    hosts = builtins.attrNames (
      nixpkgs.lib.filterAttrs
        (_name: type: type == "directory")
        (builtins.readDir ./hosts)
    );
  in {
    nixosConfigurations = builtins.listToAttrs (
      map (hostName: {
        name = hostName;
        value = mkHost hostName;
      }) hosts
    );

    apps.${system} = {
      # # Create bootstrap script app
      # bootstrap = {
      #   type = "app";
      #   program = "${pkgs.writeShellApplication {
      #     name = "bootstrap";
      #     runtimeInputs = [ pkgs.chezmoi pkgs.git pkgs.gum pkgs.nix ];
      #     text = builtins.readFile ./bootstrap.sh;
      #   }}/bin/bootstrap";
      # };
      #
      # # Script to switch to unstable branch within live ISO after install
      # unstable-switch = {
      #   type = "app";
      #   program = "${pkgs.writeShellApplication {
      #     name = "unstable-switch";
      #     runtimeInputs = [ pkgs.gum pkgs.nix ];
      #     text = builtins.readFile ./unstable-switch.sh;
      #   }}/bin/unstable-switch";
      # };
      #
      # # Script to fix mismatched LUKS UUIDs within live ISO after install
      # # This still seems to be a bug: https://github.com/NixOS/nixpkgs/issues/62444
      # bootfix = {
      #   type = "app";
      #   program = "${pkgs.writeShellApplication {
      #     name = "bootfix";
      #     runtimeInputs = [ pkgs.gum pkgs.nix ];
      #     text = builtins.readFile ./bootfix.sh;
      #   }}/bin/bootfix";
      # };

      install = {
        type = "app";
        program = "${pkgs.writeShellApplication {
          name = "install";
          runtimeInputs = with pkgs; [
            coreutils cryptsetup curl gawk git gnused gptfdisk
            gum jq kmod mkpasswd nano nvme-cli parted util-linux zfs
          ];
          text = ''
            export DISKO_TEMPLATE="${./install/disko.nix}"
            export CONFIG_TEMPLATE="${./install/configuration.nix}"
            export FLAKE_TEMPLATE="${./install/flake.nix}"
            ${builtins.readFile ./install.sh}
          '';
        }}/bin/install";
      };

      postinstall = {
        type = "app";
        program = "${pkgs.writeShellApplication {
          name = "postinstall";
          runtimeInputs = with pkgs; [
            chezmoi git gum python3 unzip
            (callPackage ./pkgs/flake-update/package.nix { })
          ];
          text = builtins.readFile ./postinstall.sh;
        }}/bin/postinstall";
      };
    };
  };
}
