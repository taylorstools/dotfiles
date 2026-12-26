# Hourly mirror of the Ventoy USB drive to the NAS, whenever it's plugged in.
#
# Goes over SSH with the key syncoid already has there (zfs-backup.nix), so
# there is no password to store. After a reinstall it fails until
# scripts/reconnect-backup.sh has been run, the same as the /home backup.
#
# Dry run:
#   sudo ventoy-backup --dry-run

{ config, pkgs, ... }:

let
  nas = config.myOptions.zfsBackup.replication;

  ventoy-backup = pkgs.writeShellApplication {
    name = "ventoy-backup";
    runtimeInputs = with pkgs; [ util-linux rsync coreutils findutils openssh bash ];
    text = ''
      # Config
      SrcUuid="4E21-0000"                       # PC Toolkit (exFAT) volume serial
      NasHost="${nas.host}"
      NasUser="${nas.user}"
      DstDir="/mnt/user/TaylorNAS/Ventoy Backup"  # in the TaylorNAS share
      SshKey="/var/lib/syncoid/id_ed25519"      # see zfs-backup.nix
      WorkDir="/run/ventoy-backup"
      SrcMnt="$WorkDir/src"

      SshOpts=(-i "$SshKey" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10)

      # rsync options: mirror an exFAT source onto the NAS.
      # exFAT has no owners or modes, and this logs in as root, so set the ones
      # files get when written through the share; anything else and the share
      # couldn't edit them. The wider mtime window is so FAT-style timestamp
      # rounding doesn't re-copy everything.
      # shellcheck disable=SC2016  # $RECYCLE.BIN must stay literal, not expand
      RsyncArgs=(
        -rtpogs --modify-window=1
        --chown=taylor:users '--chmod=D777,F766'
        --delete
        --exclude='System Volume Information'
        --exclude='$RECYCLE.BIN'
        --info=stats2
        -e "ssh ''${SshOpts[*]}"
      )

      if [[ "''${1:-}" == "--dry-run" ]]; then
        RsyncArgs+=( -n )
        echo "DRY-RUN: no changes will be written to the NAS."
      fi

      # Resolve the USB source: reuse an existing mount if one exists, otherwise
      # mount it ourselves read-only by UUID.
      MountedSrc=""
      WeMountedSrc=0

      ExistingMnt="$(findmnt -nr -S "UUID=$SrcUuid" -o TARGET 2>/dev/null | head -n1 || true)"
      if [[ -n "$ExistingMnt" ]]; then
        echo "USB already mounted at: $ExistingMnt"
        MountedSrc="$ExistingMnt"
      else
        DevPath="/dev/disk/by-uuid/$SrcUuid"
        if [[ ! -e "$DevPath" ]]; then
          echo "USB (UUID=$SrcUuid) not present. Nothing to back up; exiting cleanly."
          exit 0
        fi
        mkdir -p "$SrcMnt"
        echo "Mounting USB read-only: $DevPath -> $SrcMnt"
        mount -t exfat -o ro "$DevPath" "$SrcMnt"
        MountedSrc="$SrcMnt"
        WeMountedSrc=1
      fi

      # Always tear down anything we mounted, even on error.
      cleanup() {
        if [[ "$WeMountedSrc" -eq 1 ]] && mountpoint -q "$SrcMnt"; then
          umount "$SrcMnt" || true
        fi
      }
      trap cleanup EXIT

      # Safety guard: an empty or unmounted source with --delete would wipe the
      # NAS copy. Refuse to proceed in that case.
      if ! mountpoint -q "$MountedSrc"; then
        echo "ERROR: source $MountedSrc is not a mountpoint. Aborting before any deletion." >&2
        exit 1
      fi
      if [[ -z "$(find "$MountedSrc" -mindepth 1 -print -quit 2>/dev/null)" ]]; then
        echo "ERROR: source $MountedSrc is empty. Refusing --delete (would wipe the NAS copy)." >&2
        exit 1
      fi

      # Skip cleanly if the NAS isn't reachable, e.g. while it reboots.
      if ! timeout 5 bash -c "echo > /dev/tcp/$NasHost/22" 2>/dev/null; then
        echo "NAS $NasHost:22 not reachable; skipping this run."
        exit 0
      fi

      # rsync would create a missing destination and copy everything into it.
      if ! ssh -n "''${SshOpts[@]}" "$NasUser@$NasHost" "test -d '$DstDir'"; then
        echo "ERROR: can't open $DstDir on $NasHost. If the login was refused, run reconnect-backup.sh." >&2
        exit 1
      fi

      echo "Backup: $MountedSrc/  ->  $NasHost:$DstDir/"
      rsync "''${RsyncArgs[@]}" "$MountedSrc/" "$NasUser@$NasHost:$DstDir/"
      echo "Backup complete."
    '';
  };
in
{
  # Kernel support for the drive's filesystem, mounted at run time.
  boot.supportedFilesystems = [ "exfat" ];

  # Make `sudo ventoy-backup --dry-run` available from a shell.
  environment.systemPackages = [ ventoy-backup ];

  systemd.services.ventoy-backup = {
    description = "Mirror Ventoy PC Toolkit partition to NAS";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${ventoy-backup}/bin/ventoy-backup";
      TimeoutStartSec = "3h";
    };
  };

  systemd.timers.ventoy-backup = {
    description = "Hourly Ventoy PC Toolkit backup";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "hourly";
      Persistent = true;
    };
  };
}
