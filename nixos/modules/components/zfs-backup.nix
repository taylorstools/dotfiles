# Scheduled ZFS snapshots (sanoid), replicated to Tower (syncoid).
#
# Snapshots are local and cheap: browse them under
#   /home/.zfs/snapshot/<name>/
# and copy a file back, or `zfs rollback` a whole dataset.
#
# Replication sends zroot/home to Tower over SSH as Tower's root, block by
# block, only what changed since the last run. It skips itself (no failure)
# until syncoid's key exists and while Tower isn't reachable, so a laptop
# away from home just catches up the next time it is.
#
# After reinstalling a host, run scripts/reconnect-backup.sh: it authorizes the
# new key, restores saved logins and moves the old backup out of syncoid's way.
#
# One-time setup, per host:
#   1. Rebuild. syncoid-ssh-key.service creates /var/lib/syncoid/id_ed25519.
#   2. Add the public key to Tower's root (Users > root > SSH authorized
#      keys in the Unraid UI, so it survives a reboot). Tower takes keys
#      only, no passwords (/boot/config/ssh/sshd_config).
#        sudo cat /var/lib/syncoid/id_ed25519.pub
#   3. On Tower, once, create the parent datasets (see targetParent).
#      Not while disk1 is being zero-filled: a sync would race it for space.
#   4. Test: sudo systemctl start syncoid-zroot-home; journalctl -u syncoid-zroot-home

{ config, lib, pkgs, ... }:

let
  cfg = config.myOptions.zfsBackup;
  rep = cfg.replication;
  hostName = config.networking.hostName;

  stateDir = "/var/lib/syncoid";
  sshKey = "${stateDir}/id_ed25519";

  # ExecCondition: exit 1 skips the run without marking the unit failed.
  canReachTarget = pkgs.writeShellScript "syncoid-can-reach-target" ''
    if [[ ! -r ${sshKey} ]]; then
      echo "No SSH key at ${sshKey} yet; skipping."
      exit 1
    fi
    if ! ${pkgs.coreutils}/bin/timeout 5 \
        ${pkgs.bash}/bin/bash -c 'echo > /dev/tcp/${rep.host}/22' 2>/dev/null; then
      echo "${rep.host}:22 not reachable; skipping this run."
      exit 1
    fi
  '';

  makeKey = pkgs.writeShellScript "syncoid-make-ssh-key" ''
    ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" \
      -C "syncoid@${hostName}" -f ${sshKey}
  '';
in
{
  options.myOptions.zfsBackup = {
    enable = lib.mkEnableOption "scheduled ZFS snapshots of zroot/home and zroot/root";

    replication = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Send zroot/home's snapshots to the backup host.";
      };

      host = lib.mkOption {
        type = lib.types.str;
        default = "tower.lan";
        description = "Backup host, reached over SSH.";
      };

      user = lib.mkOption {
        type = lib.types.str;
        default = "root";
        description = ''
          User on the backup host. Root, because Unraid has no ZFS permission
          delegation set up for anyone else.
        '';
      };

      hostKey = lib.mkOption {
        type = lib.types.str;
        default = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKUJ7zIhon7S1l4WCEysMwBJAcEH0TrrDQwpYXhN86LL";
        description = ''
          The backup host's SSH host key, pinned so syncoid never has to
          accept it interactively. Unraid keeps its host keys on the flash
          drive, so this survives reboots and upgrades.
        '';
      };

      targetParent = lib.mkOption {
        type = lib.types.str;
        default = "disk1/pcbackups";
        description = ''
          Dataset on the backup host that each machine's backups go under, as
          <targetParent>/<hostName>/home. syncoid creates the last level but
          not its parents, so on Tower, once:

            zfs create disk1/pcbackups
            for h in taylorpc taylorzbook bedroompc livingroompc; do
              zfs create disk1/pcbackups/$h
            done

          These stay writable: a read-only parent can't get the mountpoint
          directories its children need. Each received home is made
          read-only instead (recvOptions below).

          No ZFS encryption on top: LUKS sits below ZFS here, so `zfs send`
          sends the data decrypted, but Tower's array disks are LUKS too
          (Unraid's encrypted ZFS, unlocked via Tang at boot), so it lands
          encrypted at rest without a key to load after every reboot.
          readonly only stops writes through the mount; receives still work.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      services.sanoid = {
        enable = true;
        # sanoid's own defaults fill in anything a template leaves out, so
        # every count is spelled out.
        templates = {
          home = {
            frequently = 0;
            hourly = 24;
            daily = 30;
            weekly = 0;
            monthly = 6;
            yearly = 0;
            autosnap = true;
            autoprune = true;
          };
          # /var, /root, /opt and /srv. The system itself is rebuilt from
          # this repo, so a week of dailies is enough to undo a bad change
          # to state under /var/lib; more would mostly pin old flatpaks.
          root = {
            frequently = 0;
            hourly = 0;
            daily = 7;
            weekly = 0;
            monthly = 0;
            yearly = 0;
            autosnap = true;
            autoprune = true;
          };
        };
        datasets = {
          "zroot/home".use_template = [ "home" ];
          "zroot/root".use_template = [ "root" ];
          # zroot/nix is left out: everything in it is rebuilt from the repo.
        };
      };
    }

    (lib.mkIf rep.enable {
      programs.ssh.knownHosts.${rep.host}.publicKey = rep.hostKey;

      services.syncoid = {
        enable = true;
        # A quarter past, after sanoid's hourly snapshot.
        interval = "*:15";
        sshKey = sshKey;
        commonArgs = [
          # Send sanoid's snapshots instead of making syncoid_* ones.
          "--no-sync-snap"
          # Keep a bookmark of the last snapshot sent, so a host that was off
          # longer than its oldest snapshot can still send incrementally.
          "--create-bookmark"
          # Prune Tower to match this host: its retention is sanoid's above.
          "--delete-target-snapshots"
          # LAN, and Unraid doesn't ship lzop.
          "--compress=none"
        ];
        # "+" runs it outside the unit's sandbox, like the module's own pre and
        # post steps. Inside, it dies at CHDIR (status 200) before the script
        # starts, and systemd takes that for "skip", so no backup ever runs.
        service.serviceConfig.ExecCondition = "+${canReachTarget}";
        commands."zroot/home" = {
          target = "${rep.user}@${rep.host}:${rep.targetParent}/${hostName}/home";
          # Browsable on Tower, but nothing there can change it by accident.
          recvOptions = "o readonly=on";
        };
      };

      # The module points syncoid's home at /var/lib/syncoid but doesn't
      # create it until a sync runs, and a sync won't run without the key.
      systemd.services.syncoid-ssh-key = {
        description = "Create syncoid's SSH key for replication to ${rep.host}";
        wantedBy = [ "multi-user.target" ];
        unitConfig.ConditionPathExists = "!${sshKey}";
        serviceConfig = {
          Type = "oneshot";
          User = "syncoid";
          Group = "syncoid";
          StateDirectory = "syncoid";
          StateDirectoryMode = "700";
          ExecStart = "${makeKey}";
        };
      };
    })
  ]);
}
