# The native account's programs, from the native evaluation. One added there
# reaches the guest in the same generation. Their settings are already in the
# shared home. Lucy stays native: its commands, backup and desktop launcher.
{ native }:
{ lib, pkgs, ... }:
let
  inherit (native.home-manager.users.dhilipsiva) home;
  isLucy = package: lib.hasInfix "lucy" (lib.getName package);
in
{
  imports = [ ../modules/nixos/packages.nix ];
  environment.systemPackages = [ pkgs.btop ]; # as in hosts/desktop/performance.nix
  users.users.dhilipsiva.packages = lib.filter (package: !isLucy package) home.packages;
}
