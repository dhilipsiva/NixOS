# A child boot specification only. The native parent signs both entries.
{ config, pkgs, ... }:
{
  imports = [ (import ./boot-guard.nix { guest = true; }) ];
  networking.hostName = "dhilipsiva-hyperv";
  networking.useDHCP = true;
  networking.enableIPv6 = false;
  virtualisation.hypervGuest.enable = true;
  boot.loader.grub.enable = false;
  boot.bootspec.extensions."org.nix-community.lanzaboote".sort_key = "zz-hyperv";
  boot.initrd.availableKernelModules = [ "sd_mod" ];
  # Keep the native system's boot files untouched from inside the guest.
  fileSystems."/boot" = {
    # The native boot owns FAT repairs as well as updates.
    noCheck = true;
    options = [
      "ro"
      "noatime"
    ];
  };
  services.fstrim.enable = false;
  users.mutableUsers = false;
  services.userborn.enable = true;
  sops.defaultSopsFile = ../secrets/desktop.yaml;
  # sudo asks for the native password, so an unattended agent cannot use it.
  # Root still has no login. Updates and boot files stay native.
  users.users.dhilipsiva = {
    extraGroups = [ "wheel" ];
    hashedPasswordFile = config.sops.secrets."dhilipsiva/hashedPassword".path;
  };
  system.stateVersion = "25.11";

  # The VM owns its own EFI NVRAM. Never write a shared loader.conf default.
  systemd.services.hyperv-boot-default = {
    description = "Select the newest Hyper-V specialisation on this VM only";
    wantedBy = [ "multi-user.target" ];
    after = [ "local-fs.target" ];
    unitConfig = {
      AssertVirtualization = "microsoft";
      AssertPathIsMountPoint = "/sys/firmware/efi/efivars";
    };
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.systemd}/bin/bootctl --esp-path=/boot set-default nixos-generation-*-specialisation-hyperv-*.efi";
    };
  };
}
