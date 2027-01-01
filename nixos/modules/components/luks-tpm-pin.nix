{ config, lib, pkgs, ... }:

let
  cfg = config.myOptions.luksTpmPin;
  device = config.boot.initrd.luks.devices.cryptroot.device;
  # The option only exists on hosts that import clevis-tang.nix.
  clevisUnlock = config.myOptions.clevisTang.enable or false;
  clevis = config.boot.initrd.clevisLuksAskpass.package;
  reply = "${pkgs.systemd}/lib/systemd/systemd-reply-password";
in
{
  options.myOptions.luksTpmPin.enable = lib.mkEnableOption ''
    asking for the TPM's PIN at boot rather than a LUKS passphrase. It only
    takes effect once scripts/luks-tpm-pin.sh has enrolled a TPM keyslot;
    until then, and if the TPM fails, the initrd asks for a passphrase or
    recovery key. On a host that also unlocks with Clevis, the PIN is what is
    asked for while Clevis can't unlock
  '';

  config = lib.mkIf cfg.enable {
    # Here and not in the host's disko.nix, which `update` overwrites from
    # /etc/nixos.
    boot.initrd.luks.devices.cryptroot.crypttabExtraOpts = [ "tpm2-device=auto" ];

    # Five wrong PINs, then the recovery key prompt. Through the libcryptsetup
    # token plugin, which systemd tries first, a wrong PIN is asked for again
    # forever and the recovery key never gets its turn.
    boot.initrd.systemd.services."systemd-cryptsetup@cryptroot" = {
      overrideStrategy = "asDropin";
      environment.SYSTEMD_CRYPTSETUP_USE_TOKEN_MODULE = "0";
    };

    #region clevis
    # clevis-luks-askpass only answers requests that carry the disk's id, and
    # systemd's PIN request has none, so an open PIN prompt would stop Clevis
    # unlocking at all. This keeps trying Clevis behind the PIN prompt, for as
    # long as it is up, so a Tang server that comes back late still unlocks.
    # Once it has the key it cancels the prompt, which doesn't count as a wrong
    # PIN, and answers the passphrase request systemd falls back to.
    boot.initrd.systemd.services.clevis-over-tpm-pin = lib.mkIf clevisUnlock {
      description = "Unlock with Clevis while the TPM PIN prompt is open";
      wantedBy = [ "cryptsetup.target" ];
      # As clevis-luks-askpass has it.
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];

      # Default dependencies would order this after sysinit.target, which
      # waits for cryptsetup.target. Stopped at switch-root so nothing
      # outlives stage 1.
      unitConfig.DefaultDependencies = false;
      conflicts = [ "initrd-switch-root.target" "shutdown.target" ];
      before = [ "initrd-switch-root.target" "shutdown.target" ];

      # The binaries on PATH below and systemd-reply-password are in the initrd
      # already, from clevis-tang.nix and the nixpkgs module; sleep and the
      # like are from its default initrdBin.
      script = ''
        Device=${lib.escapeShellArg device}

        disk_open() { [ -e /dev/mapper/cryptroot ]; }

        # The reply socket of an open request with a line matching $1. In bash
        # alone: sed and grep are not on PATH in the initrd.
        request_socket() {
          local Ask Line Match Socket
          for Ask in /run/systemd/ask-password/ask.*; do
            Match="" Socket=""
            # It can be answered, and so removed, at any point.
            { while read -r Line; do
                case "$Line" in
                  $1) Match=1 ;;
                  Socket=*) Socket="''${Line#Socket=}" ;;
                esac
              done < "$Ask"; } 2>/dev/null || continue
            if [ -n "$Match" ] && [ -S "$Socket" ]; then
              printf '%s' "$Socket"
              return 0
            fi
          done
          return 1
        }
        PinRequest='Message=*TPM2 PIN*'
        DiskRequest='Id=cryptsetup:*'

        # What clevis-luks-askpass gets the key with, in a subshell to keep
        # clevis's functions and settings out of this script.
        clevis_key() (
          export PATH=${lib.makeBinPath (with pkgs; [
            clevis jose luksmeta curl cryptsetup gnused gnugrep gawk
          ])}:$PATH
          . ${clevis}/bin/clevis-luks-common-functions
          clevis_luks_unlock_device "$Device"
        )

        while ! disk_open; do
          # No PIN prompt means no PIN is enrolled, or systemd has given up on
          # the TPM. clevis-luks-askpass handles both.
          if ! request_socket "$PinRequest" >/dev/null || ! Key="$(clevis_key)" || [ -z "$Key" ]; then
            sleep 1
            continue
          fi

          echo "Clevis has the key; cancelling the PIN prompt."
          for _ in $(seq 100); do
            disk_open && break
            if Socket="$(request_socket "$PinRequest")"; then
              ${reply} 0 "$Socket" || true
            elif Socket="$(request_socket "$DiskRequest")"; then
              printf '%s' "$Key" | ${reply} 1 "$Socket" || true
              sleep 1
            fi
            sleep 0.1
          done
          Key=""
        done
      '';
    };
    #endregion
  };
}
