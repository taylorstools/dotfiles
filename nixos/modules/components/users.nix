{ config, lib, ... }:

let
  cfg = config.myOptions.user;
in
{
  options.myOptions.user = {
    name = lib.mkOption {
      type = lib.types.str;
      default = "taylor";
      description = "Login name of the primary user account.";
    };

    description = lib.mkOption {
      type = lib.types.str;
      default = "Taylor";
      description = "Display name for the primary user account.";
    };

    # A file in the wallpapers repo (cloned to ~/Wallpapers by postinstall),
    # read when the system runs rather than built into it: the flake can't
    # read files outside itself.
    avatar = lib.mkOption {
      type = lib.types.str;
      default = "/home/${cfg.name}/Wallpapers/pfp/pfp.png";
      description = "Profile picture for the primary user account.";
    };
  };

  config = {
    users.users.${cfg.name} = {
      isNormalUser = true;
      inherit (cfg) description;
      extraGroups = [ "networkmanager" "wheel" "input" ];
      hashedPasswordFile = "/etc/users/${cfg.name}.hash";
      # Public keys allowed to SSH in as this user on every host. Only the
      # public half goes here; the private key never leaves its machine.
      openssh.authorizedKeys.keys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBPUrDRGqGk2RHyGJ8s8R3zxe+gmbCMIDOsrlxT/JtwS taylorpc"
      ];
    };

    security.sudo.wheelNeedsPassword = false;
    users.users.root.hashedPassword = "!";

    systemd.tmpfiles.rules = [
      "d /var/lib/AccountsService/icons 0755 root root -"
      "f+ /var/lib/AccountsService/users/${cfg.name} 0600 root root - [User]\\nIcon=/var/lib/AccountsService/icons/${cfg.name}\\n"
    ];

    # Copied, not linked: the home folder is private, so the login screen
    # and accounts-daemon couldn't follow a link into it. Runs at boot and
    # again whenever the picture changes. Without the picture (before the
    # wallpapers repo is cloned) it skips and the last copy stays.
    systemd.services.user-avatar = {
      description = "Copy ${cfg.name}'s profile picture for AccountsService";
      wantedBy = [ "multi-user.target" ];
      before = [ "display-manager.service" "accounts-daemon.service" ];
      unitConfig = {
        RequiresMountsFor = cfg.avatar;
        ConditionPathExists = cfg.avatar;
      };
      serviceConfig.Type = "oneshot";
      script = ''
        rm -f /var/lib/AccountsService/icons/${cfg.name}
        install -m 0644 ${lib.escapeShellArg cfg.avatar} /var/lib/AccountsService/icons/${cfg.name}
      '';
    };

    systemd.paths.user-avatar = {
      wantedBy = [ "multi-user.target" ];
      pathConfig.PathChanged = cfg.avatar;
    };
  };
}