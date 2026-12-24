# Only for a fresh Generation 2 VM. No native filesystems or secrets.
{
  networking.hostName = "nixos-trial";
  virtualisation.hypervGuest.enable = true;
  boot = {
    loader.systemd-boot.enable = true;
    loader.efi.canTouchEfiVariables = false;
    loader.timeout = 2;
  };
  fileSystems = {
    "/" = {
      device = "/dev/disk/by-label/HVTRIAL";
      fsType = "ext4";
    };
    "/boot" = {
      device = "/dev/disk/by-label/HVESP";
      fsType = "vfat";
      options = [ "umask=0077" ];
    };
  };
  networking.useDHCP = true;
  networking.enableIPv6 = false;
  system.stateVersion = "26.11";
}
