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

  myOptions = {
    nvidia.mode = "disabled";

    amd = {
      mode = "amdgpu";
      rocm.enable = true;
    };

    # Stock voltage until tested: raise a few at a time (10 is an offset of
    # -10). Power limits are left to HP's firmware.
    amdUndervolt.coMagnitude = 0;

    davinci.enable = true;

    llmChat.enable = true;

    roland.enable = true;
  };
}
