{ ... }:

{
  imports = [
    ./amd-undervolt.nix
    ./asus-keyboard.nix
    ./asus-kbd-backlight-shim.nix
  ];

  myOptions.amdUndervolt = {
    coMagnitude = 25;
    # The PX13's own firmware values, read back from the PM table after each
    # switch.
    limits = {
      power-saver = { stapm = 45000; fast = 85000; slow = 50000; };
      balanced    = { stapm = 50000; fast = 85000; slow = 55000; };
      performance = { stapm = 56000; fast = 85000; slow = 65000; };
    };
  };

  boot.kernelParams = [ "asus_nb_wmi.tablet_mode_sw=2" ];

  systemd.tmpfiles.rules = [
    "d /etc/asusd 0755 root root -"
  ];

  services.asusd.enable = true;

  systemd.services.asus-shutdown.restartIfChanged = false;

  services.supergfxd = {
    enable = true;
    settings = {
      mode = "Integrated";
      vfio_enable = false;
      vfio_save = false;
      always_reboot = false;
      no_logind = false;
      logout_timeout_s = 180;
      hotplug_type = "None";
    };
  };
}