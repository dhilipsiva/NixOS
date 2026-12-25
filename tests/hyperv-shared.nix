{ pkgs, native }:
let
  entry = native.specialisation.hyperv;
  vm = entry.configuration;
  guard = cfg: cfg.boot.initrd.systemd.services.check-hyperv-platform;
  sortKey = cfg: cfg.boot.bootspec.extensions."org.nix-community.lanzaboote".sort_key;
in
assert !entry.inheritParentConfig && vm.isSpecialisation;
assert native.boot.lanzaboote.enable && sortKey native < sortKey vm;
assert (guard native).unitConfig.AssertVirtualization == "!microsoft";
assert (guard vm).unitConfig.AssertVirtualization == "microsoft";
assert builtins.elem "sysroot.mount" (guard vm).requiredBy;
assert vm.virtualisation.hypervGuest.enable && !native.virtualisation.hypervGuest.enable;
assert vm.system.stateVersion == native.system.stateVersion;
assert vm.fileSystems."/".device == native.fileSystems."/".device;
assert vm.fileSystems."/boot".device == native.fileSystems."/boot".device;
assert builtins.elem "ro" vm.fileSystems."/boot".options && !(vm.fileSystems ? "/mnt/windows");
assert vm.fileSystems."/boot".noCheck && !native.fileSystems."/boot".noCheck;
assert vm.swapDevices == [ ] && !vm.power.ups.enable && !vm.services.fstrim.enable;
assert native.power.ups.enable && native.repo.lucy.backup.enable && native.services.greetd.enable;
assert !vm.services.greetd.enable && !vm.hardware.graphics.enable && !vm.services.ollama.enable;
assert !(vm.systemd.sockets ? ollama-proxy || vm.systemd.services ? nixos-update);
assert !(vm.systemd.user.timers ? lucy-backup || vm.systemd.user.services ? lucy);
assert vm.users.users.dhilipsiva.uid == native.users.users.dhilipsiva.uid;
assert vm.services.openssh.authorizedKeysFiles == [ "%h/.ssh/nixos-hyperv.pub" ];
assert vm.services.openssh.settings.PermitRootLogin == "no";
assert vm.services.openssh.settings.AuthenticationMethods == "publickey";
assert vm.networking.firewall.allowedTCPPorts == [ 22 ];
assert vm.virtualisation.docker.rootless.enable && !vm.virtualisation.docker.enable;
assert vm.services.logind.settings.Login.UserStopDelaySec == "infinity";
assert vm.nix.settings.max-jobs == 1 && vm.nix.settings.cores == 2;
assert vm.systemd.slices.user.sliceConfig.AllowedCPUs == "0-3";
assert !(native.systemd.slices.user.sliceConfig ? AllowedCPUs);
pkgs.runCommand "hyperv-shared-policy" { } "touch $out"
