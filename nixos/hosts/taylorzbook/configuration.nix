{ pkgs, ... }:

{
  # Same as taylorpc, minus modules/components/asus-laptop.nix: asusd,
  # supergfxd, the asus keyboard tool, the kbd-backlight shim and the ryzenadj
  # undervolt (its power limits are the PX13's own) are all PX13 hardware.
  imports = [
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

    davinci.enable = true;

    llmChat.enable = true;

    roland.enable = true;
  };
}
