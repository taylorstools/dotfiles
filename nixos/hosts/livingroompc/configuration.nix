{ ... }:

{
  imports = [
    ../../modules/components/clevis-tang.nix
    ../../modules/components/luks-tpm-pin.nix
    ../../modules/components/nightly-reboot.nix
    ../../modules/htpc.nix
    ./disko.nix
    ./hostid.nix
  ];

  networking.hostName = "livingroompc";

  myOptions.nvidia.mode = "open";

  # Sound only ever goes to the TV, over the RTX 3050's HDMI. The onboard
  # card (analog out, plus the unused iGPU HDMI) has a higher session
  # priority, so whenever the TV's HDMI sink was late to appear at boot,
  # WirePlumber made the onboard analog output the default. Hiding the
  # onboard card leaves the TV as the only sink there is to pick.
  services.pipewire.wireplumber.extraConfig."51-disable-onboard-audio" = {
    "monitor.alsa.rules" = [
      {
        matches = [ { "device.name" = "alsa_card.pci-0000_00_1f.3"; } ];
        actions.update-props."device.disabled" = true;
      }
    ];
  };

  # Clevis has to reach the Tang server from the initrd, so the NIC driver has
  # to be there too. The cable is in the ASIX USB adapter (enp0s20f0u7), not
  # the onboard eno1; e1000e is kept in case the cable ever moves. Set here
  # rather than in hardware-configuration.nix, which nixos-generate-config
  # overwrites.
  boot.initrd.availableKernelModules = [ "ax88179_178a" "e1000e" ];

  myOptions.clevisTang.enable = true;

  # What is asked for when Clevis can't unlock. Enrolled with
  # scripts/luks-tpm-pin.sh.
  myOptions.luksTpmPin.enable = true;
}