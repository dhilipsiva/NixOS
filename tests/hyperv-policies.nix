{ pkgs, config }:
let
  inherit (config)
    boot
    networking
    services
    systemd
    virtualisation
    ;
  user = config.users.users.dhilipsiva;
in
assert virtualisation.hypervGuest.enable && boot.loader.systemd-boot.enable;
assert config.fileSystems."/".device == "/dev/disk/by-label/HVTRIAL";
assert config.fileSystems."/boot".device == "/dev/disk/by-label/HVESP";
assert !(config.fileSystems ? "/mnt/windows") && config.swapDevices == [ ];
assert !(services.xserver.enable || services.ollama.enable || services.greetd.enable);
assert !(systemd.sockets ? ollama-proxy || systemd.services ? nixos-update);
assert !(systemd.user.services ? lucy || systemd.user.timers ? lucy-backup);
assert !(config.hardware.graphics.enable || virtualisation.docker.enable);
assert
  virtualisation.docker.rootless.enable && user.subUidRanges != [ ] && user.subGidRanges != [ ];
assert user.extraGroups == [ ];
assert services.openssh.enable && services.openssh.settings.AuthenticationMethods == "publickey";
assert
  services.openssh.settings.PermitRootLogin == "no" && services.openssh.settings.DisableForwarding;
assert networking.firewall.enable && networking.firewall.allowedTCPPorts == [ 22 ];
assert services.logind.settings.Login.UserStopDelaySec == "infinity";
assert systemd.services."user@".serviceConfig.TimeoutStopSec == "45s";
assert systemd.user.services.docker.serviceConfig.TimeoutStopSec == "30s";
assert systemd.slices.user.sliceConfig.AllowedCPUs == "0-3";
assert systemd.services.nix-daemon.serviceConfig.AllowedCPUs == "4-5";
pkgs.runCommand "hyperv-trial-policy"
  {
    nativeBuildInputs = [
      pkgs.shellcheck
      pkgs.util-linux
    ];
  }
  ''
    shellcheck ${../hyperv/install.sh} ${./hyperv-installer.sh}
    bash ${./hyperv-installer.sh} ${../hyperv/install.sh}
    touch "$out"
  ''
