# Both nodes run under KVM. The guest-only entry must fail in the initrd.
{ pkgs }:
pkgs.testers.runNixOSTest {
  name = "hyperv-early-guard";
  nodes.native = {
    imports = [ (import ../hyperv/boot-guard.nix { guest = false; }) ];
    system.stateVersion = "25.11";
  };
  nodes.wrong = {
    imports = [ (import ../hyperv/boot-guard.nix { guest = true; }) ];
    system.stateVersion = "25.11";
  };
  testScript = ''
    from datetime import timedelta
    native.start()
    native.wait_for_unit("multi-user.target")
    native.shutdown()
    wrong.start()
    wrong.wait_for_console_text("Assertion failed for Check the selected boot entry", timeout=timedelta(seconds=40))
    wrong.wait_for_console_text("Dependency failed for /sysroot[.]", timeout=timedelta(seconds=40))
    wrong.crash()
  '';
}
