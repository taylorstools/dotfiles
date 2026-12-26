{ config, pkgs, ... }:

let
  # cargo 1.100 changed its build directory layout, so magpie's build.rs no
  # longer finds the nvtop source nixpkgs puts in place for it, tries to
  # download it, and fails in the sandbox. Same path change as
  # https://github.com/NixOS/nixpkgs/pull/607267. Once that reaches
  # nixos-unstable this replaces nothing and gives the stock (cached) package;
  # drop it then.
  mission-center = pkgs.mission-center.overrideAttrs (old: {
    postPatch = builtins.replaceStrings
      [ "/debug/build/native/nvtop-src" ]
      [ "/debug/build/magpie-platform-linux/native/nvtop-src" ]
      old.postPatch;
  });
in
{
  environment.systemPackages = [
    mission-center
    pkgs.lm_sensors
  ];

  security.wrappers.nethogs = {
    owner = "root";
    group = "root";
    capabilities = "cap_net_admin,cap_net_raw,cap_dac_read_search,cap_sys_ptrace+pe";
    source = "${pkgs.nethogs}/bin/nethogs";
  };

  services.udev.extraRules = ''
    SUBSYSTEM=="powercap", KERNEL=="intel-rapl*", RUN+="${pkgs.coreutils}/bin/chmod a+r /sys/%p/energy_uj"
  '';

  boot.kernelModules = [ "coretemp" "nct6775" ];
}