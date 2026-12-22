{ lib, pkgs, ... }:

let
  coMagnitude = 25;
  coall = 1048576 - coMagnitude; # 0x100000 - coMagnitude

  # Power limits (mW) per power profile. Switching profile makes the
  # firmware load its own limits, overwriting whatever ryzenadj set, so
  # these are set again after every switch (see ryzenadj-reapply below).
  # The numbers are the PX13's own firmware values, read back from the PM
  # table after each switch: lower stapm / slow for cooler running and
  # longer battery, raise them for more sustained power.
  limits = {
    power-saver = { stapm = 45000; fast = 85000; slow = 50000; };
    balanced    = { stapm = 50000; fast = 85000; slow = 55000; };
    performance = { stapm = 56000; fast = 85000; slow = 65000; };
  };
  tctlTemp = 95; # C

  ryzenadjBin = "${pkgs.ryzenadj}/bin/ryzenadj";

  limitArgs = l:
    "--stapm-limit=${toString l.stapm} --fast-limit=${toString l.fast}"
    + " --slow-limit=${toString l.slow} --tctl-temp=${toString tctlTemp}";

  apply = pkgs.writeShellScript "ryzenadj-apply" ''
    # The firmware applies a new profile's limits about 0.7 s after the
    # switch, stapm last; anything set before then is overwritten.
    sleep 2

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
    '') limits)}
      *) echo "Unknown platform profile, leaving power limits alone." ;;
    esac

    # All-core undervolt (magnitude from coMagnitude above). On Strix Halo
    # it has no effect in power-saver (FlyGoat/RyzenAdj#398).
    ${ryzenadjBin} --set-coall=${toString coall}
  '';
in
{
  hardware.cpu.amd.ryzen-smu.enable = true;

  environment.systemPackages = with pkgs; [
    #mprime
    ryzenadj
  ];

  systemd.services.ryzenadj = {
    description = "ryzenadj power limits + Curve Optimizer undervolt";
    wantedBy = [ "multi-user.target" ];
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
    wantedBy = [ "multi-user.target" ];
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
}
