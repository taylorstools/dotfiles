{ pkgs, ... }:

{
  # HP ZBook Ultra G1a. Same as taylorpc, minus
  # modules/components/asus-laptop.nix: asusd, supergfxd, the asus keyboard
  # tool and the kbd-backlight shim are all PX13 hardware.
  imports = [
    ../../modules/components/amd-undervolt.nix
    ../../modules/laptop.nix
    ./disko.nix
    ./hostid.nix
  ];

  networking.hostName = "taylorzbook";

  environment.etc."vulkan/icd.d/radeon_icd.x86_64.json".source =
  "/run/opengl-driver/share/vulkan/icd.d/radeon_icd.x86_64.json";

  # The fingerprint reader (Synaptics 06cb:0106), for the lock screen only
  # (quickshell.nix). enablePam would add it to every PAM service, sudo and
  # polkit included. Enroll with `fprintd-enroll`.
  services.fprintd = {
    enable = true;
    enablePam = false;
  };

  # Ask for the TPM's PIN at boot rather than a LUKS passphrase. It only takes
  # effect once a TPM keyslot is enrolled with systemd-cryptenroll
  # --tpm2-with-pin=yes; until then, and if the TPM fails, the initrd asks for
  # a passphrase or recovery key. Here and not in disko.nix, which `update`
  # overwrites from /etc/nixos.
  boot.initrd.luks.devices.cryptroot.crypttabExtraOpts = [ "tpm2-device=auto" ];

  # Five wrong PINs, then the recovery key prompt. Through the libcryptsetup
  # token plugin, which systemd tries first, a wrong PIN is asked for again
  # forever and the recovery key never gets its turn.
  boot.initrd.systemd.services."systemd-cryptsetup@cryptroot" = {
    overrideStrategy = "asDropin";
    environment.SYSTEMD_CRYPTSETUP_USE_TOKEN_MODULE = "0";
  };

  # Power off at 5% rather than the default 2%: this model has been reported
  # to cut out abruptly at 2%. The action is the default HybridSleep, which
  # falls back to a power off because ZFS rules out hibernating.
  services.upower = {
    percentageCritical = 8;
    percentageAction = 5;
  };

  # The firmware has Thunderbolt docks wait for approval, which boltd gives.
  services.hardware.bolt.enable = true;

  myOptions = {
    nvidia.mode = "disabled";

    amd = {
      mode = "amdgpu";
      rocm.enable = true;
    };

    # An offset of -20. Core 1 is the weak one: in mprime (AVX-512, that core
    # alone) -23 passed 3 hours, -24 failed after 42 min and -28 after 3 min.
    # -20 passed the same test and leaves some margin. Power limits are left
    # to HP's firmware.
    amdUndervolt.coMagnitude = 20;

    davinci.enable = true;

    llmChat.enable = true;

    roland.enable = true;
  };
}
