{ config, lib, pkgs, ... }:

let
  cfg = config.myOptions.amdUndervolt;

  # Negative offsets are sent as 0x100000 - magnitude. Zero is sent too,
  # rather than skipped, so going back to no undervolt takes effect on the
  # rebuild instead of the next boot.
  coall = if cfg.coMagnitude == 0 then 0 else 1048576 - cfg.coMagnitude;

  ryzenadjBin = "${pkgs.ryzenadj}/bin/ryzenadj";

  limitArgs = l:
    "--stapm-limit=${toString l.stapm} --fast-limit=${toString l.fast}"
    + " --slow-limit=${toString l.slow} --tctl-temp=${toString cfg.tctlTemp}";

  applyLimits = ''
    # Read the profile from the firmware, not power-profiles-daemon, so
    # this works at boot before the daemon is up. Names differ by vendor
    # (ASUS: quiet, HP: low-power).
    case "$(cat /sys/firmware/acpi/platform_profile 2>/dev/null)" in
      low-power|quiet|cool) profile=power-saver ;;
      balanced) profile=balanced ;;
      balanced-performance|performance) profile=performance ;;
      *) profile= ;;
    esac

    case "$profile" in
    ${lib.concatStrings (lib.mapAttrsToList (name: l: ''
      ${name}) ${ryzenadjBin} ${limitArgs l} ;;
    '') cfg.limits)}
      *) echo "Unknown platform profile, leaving power limits alone." ;;
    esac
  '';

  apply = pkgs.writeShellScript "ryzenadj-apply" ''
    # The firmware applies a new profile's limits about 0.7 s after the
    # switch, stapm last; anything set before then is overwritten.
    sleep 2

    ${lib.optionalString (cfg.limits != null) applyLimits}
    # All-core undervolt (myOptions.amdUndervolt.coMagnitude). On Strix Halo
    # it has no effect in power-saver (FlyGoat/RyzenAdj#398).
    ${ryzenadjBin} --set-coall=${toString coall}
  '';
in
{
  options.myOptions.amdUndervolt = {
    coMagnitude = lib.mkOption {
      type = lib.types.ints.between 0 50;
      default = 0;
      example = 10;
      description = ''
        All-core Curve Optimizer undervolt, as a positive number: 25 means
        an offset of -25. 0 is stock voltage. What is stable differs from
        chip to chip, so every machine needs its own testing.
      '';
    };

    # Switching profile makes the firmware load its own limits, overwriting
    # whatever ryzenadj set, so these are set again after every switch (see
    # ryzenadj-reapply below).
    limits = lib.mkOption {
      type = lib.types.nullOr (lib.types.attrsOf (lib.types.submodule {
        options = lib.genAttrs [ "stapm" "fast" "slow" ] (name: lib.mkOption {
          type = lib.types.ints.positive;
          description = "The ${name} limit, in mW.";
        });
      }));
      default = null;
      description = ''
        Power limits per power profile (power-saver, balanced, performance).
        Lower stapm / slow for cooler running and longer battery, raise them
        for more sustained power. null leaves the firmware's own in place.
      '';
    };

    tctlTemp = lib.mkOption {
      type = lib.types.ints.positive;
      default = 95;
      description = "Temperature limit in C. Only set along with limits.";
    };
  };

  config = {
    hardware.cpu.amd.ryzen-smu.enable = true;

    environment.systemPackages = with pkgs; [
      #mprime
      ryzenadj
    ];

    systemd.services.ryzenadj = {
      description = "ryzenadj power limits + Curve Optimizer undervolt";
      # Not multi-user.target: power-profiles-daemon starts after that, so
      # being part of it and after the daemon is a loop, which systemd broke
      # at every boot by not starting this or ryzenadj-reapply.
      wantedBy = [ "graphical.target" ];
      # power-profiles-daemon restores the saved profile when it starts,
      # which resets the limits, so apply after it.
      after = [ "power-profiles-daemon.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = apply;
      };
    };

    # Re-apply after every profile change: the battery/AC autoswitch, the
    # shell's toggle, the keyboard's profile key (power-profiles-daemon sees
    # all of them).
    systemd.services.ryzenadj-reapply = {
      description = "Re-apply ryzenadj after power profile changes";
      wantedBy = [ "graphical.target" ];
      wants = [ "power-profiles-daemon.service" ];
      after = [ "power-profiles-daemon.service" ];
      path = [ pkgs.systemd ];
      script = ''
        ${pkgs.glib.bin}/bin/gdbus monitor --system \
          --dest org.freedesktop.UPower.PowerProfiles \
          --object-path /org/freedesktop/UPower/PowerProfiles |
        while IFS= read -r line; do
          case "$line" in
            *"'ActiveProfile'"*) systemctl restart --no-block ryzenadj.service ;;
          esac
        done
      '';
      serviceConfig = {
        Restart = "always";
        RestartSec = 5;
      };
    };

    # Reapply on resume
    powerManagement.resumeCommands = "${pkgs.systemd}/bin/systemctl restart ryzenadj.service";
  };
}
