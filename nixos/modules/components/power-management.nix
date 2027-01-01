{ pkgs, ... }:

{
  imports = [
    ./power-profile-autoswitch.nix
  ];

  services.power-profiles-daemon.enable = true;

  # Locks when idle and before sleep (dot_config/hypr/hypridle.conf.tmpl). Its
  # user unit comes with the package. Dimming and Keep Awake are the shell's
  # (.quickshell/Services/Idle.qml).
  environment.systemPackages = [ pkgs.hypridle ];

  systemd.user.services.hypridle = {
    overrideStrategy = "asDropin";
    # NixOS ignores a packaged unit's [Install] section, so its
    # WantedBy=graphical-session.target does nothing without this.
    wantedBy = [ "graphical-session.target" ];
    # hypridle's lock and keyboard scripts call qs, brightnessctl and friends.
    serviceConfig.Environment = [
      "PATH=/run/wrappers/bin:/run/current-system/sw/bin"
    ];
  };

  systemd.services.powertop-autotune = {
    description = "powertop --auto-tune (boot + resume)";
    wantedBy = [
      "multi-user.target"
      "suspend.target"
      "hibernate.target"
      "hybrid-sleep.target"
      "suspend-then-hibernate.target"
    ];
    after = [
      "suspend.target"
      "hibernate.target"
      "hybrid-sleep.target"
      "suspend-then-hibernate.target"
    ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.powertop}/bin/powertop --auto-tune";
      # It also sets every core's energy preference to balance_performance.
      # On resume that undoes power-profiles-daemon's "power" until the next
      # profile switch, so keep it out of the CPU settings. It skips files it
      # can't write.
      ReadOnlyPaths = [ "/sys/devices/system/cpu" ];
    };
  };
}