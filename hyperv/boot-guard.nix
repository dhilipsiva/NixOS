# An assertion fails the required mount dependency. A Condition alone
# would skip the service and still allow the wrong system to mount root.
{ guest }:
{ pkgs, ... }:
{
  boot.initrd.systemd.services.check-hyperv-platform = {
    description = "Check the selected boot entry against the actual platform";
    before = [ "sysroot.mount" ];
    requiredBy = [ "sysroot.mount" ];
    unitConfig = {
      DefaultDependencies = false;
      AssertVirtualization = if guest then "microsoft" else "!microsoft";
    };
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.coreutils}/bin/true";
    };
  };
}
