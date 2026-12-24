# A headless workload for the disposable Hyper-V trial and its QEMU test.
{ lib, pkgs, ... }:
let
  user = "dhilipsiva";
  scope = pkgs.writeShellApplication {
    name = "agent-run";
    text = ''
      if [ "$#" -eq 0 ]; then
        echo "Usage: agent-run COMMAND [ARG ...]" >&2
        exit 2
      fi
      exec ${pkgs.systemd}/bin/systemd-run --user --scope \
        -p MemoryMax=12G -p OOMPolicy=continue -- "$@"
    '';
  };
  # Two exact sudo commands, no user-controlled properties. Changes expire at boot.
  cpu = pkgs.writeShellApplication {
    name = "trial-cpu";
    text = ''
      case "$1" in
        split) users=0-3; daemon=4-5; user_cap=; daemon_cap= ;;
        quota) users=0-7; daemon=0-7; user_cap=400%; daemon_cap=200% ;;
        *) exit 2 ;;
      esac
      ${pkgs.systemd}/bin/systemctl set-property --runtime user.slice \
        AllowedCPUs="$users" CPUQuota="$user_cap"
      ${pkgs.systemd}/bin/systemctl set-property --runtime nix-daemon.service \
        AllowedCPUs="$daemon" CPUQuota="$daemon_cap"
    '';
  };
  cpuCommand = pkgs.writeShellScriptBin "trial-cpu" ''
    exec /run/wrappers/bin/sudo -n ${cpu}/bin/trial-cpu "$@"
  '';
in
{
  nixpkgs.hostPlatform = "x86_64-linux";
  nixpkgs.config.allowUnfree = true;
  # Keep man pages, omit separate HTML outputs (including the broken Python docs).
  documentation.doc.enable = false;
  time.timeZone = "Asia/Colombo";
  nix = {
    channel.enable = false;
    package = pkgs.nixVersions.latest;
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      max-jobs = 1;
      cores = 2;
    };
  };
  users.users.${user} = {
    isNormalUser = true;
    uid = 1000;
    group = "users";
    subUidRanges = [
      {
        startUid = 100000;
        count = 65536;
      }
    ];
    subGidRanges = [
      {
        startGid = 100000;
        count = 65536;
      }
    ];
  };
  security.sudo.extraRules = [
    {
      users = [ user ];
      commands =
        map
          (mode: {
            command = "${cpu}/bin/trial-cpu ${mode}";
            options = [ "NOPASSWD" ];
          })
          [
            "split"
            "quota"
          ];
    }
  ];
  # The ISO installer writes only the Windows public key into the new home.
  services.openssh = {
    enable = true;
    hostKeys = [
      {
        type = "ed25519";
        path = "/etc/ssh/ssh_host_ed25519_key";
      }
    ];
    settings = {
      AllowUsers = [ user ];
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      AuthenticationMethods = "publickey";
      DisableForwarding = true;
      X11Forwarding = false;
    };
  };
  networking.firewall.enable = true;
  services.logind.settings.Login = {
    KillUserProcesses = false;
    UserStopDelaySec = "infinity";
  };
  systemd.sleep.settings.Sleep = {
    AllowSuspend = false;
    AllowHibernation = false;
  };
  systemd.services."user@" = {
    overrideStrategy = "asDropin";
    serviceConfig.TimeoutStopSec = "45s";
  };
  systemd.slices.user.sliceConfig.AllowedCPUs = "0-3";
  systemd.services.nix-daemon.serviceConfig.AllowedCPUs = "4-5";
  virtualisation.docker.rootless = {
    enable = true;
    setSocketVariable = true;
  };
  systemd.user.services.docker = {
    unitConfig.ConditionUser = lib.mkForce user;
    serviceConfig.TimeoutStopSec = "30s";
  };
  programs.nix-ld.enable = true;
  environment.variables.NIXOS_HYPERV_TRIAL = "1";
  environment.etc."hyperv-trial".text = ''
    Disposable NixOS guest. Work locally. No publishing, pushing, host deployment,
    full flake checks (KVM), Lucy, GPU or Ollama. Use targeted non-VM tests.
    Start a separate agent-run COMMAND in each Zellij pane.
  '';
  users.motd = "Disposable Hyper-V guest. Read /etc/hyperv-trial. Use zellij attach -c agents.";
  services.getty.helpLine = "Trial IPv4: \\4";
  environment.systemPackages = with pkgs; [
    scope
    cpuCommand
    zellij
    gitMinimal
    curl
    jq
    ripgrep-latest
    htop
    stress-ng
    codex
    claude-code
    opencode
    antigravity-cli
    zcode-cli
    python-latest
    uv
    nodejs_latest
    gnumake
    gcc
    pkg-config
    just
    rust-toolchain
    cargo-nextest
    cargo-mutants
    cargo-fuzz
  ];
}
