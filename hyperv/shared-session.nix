# Share the installed home and its agent logins without activating a second
# Home Manager configuration. These read-only views expire with the VM.
{ lib, pkgs, ... }:
let
  home = "/home/dhilipsiva";
  empty = pkgs.runCommand "empty-user-units" { } "mkdir $out";
  noop = pkgs.writeShellScript "skip-lucy-in-guest" "exit 0";
  helpers = pkgs.runCommand "hyperv-lucy-hooks-off" { } ''
    mkdir "$out"
    ln -s ${noop} "$out/nibli-lucy"
    ln -s ${noop} "$out/nibli-lucy-native"
  '';
  view = [
    "${empty}:${home}/.config/systemd/user"
    "${helpers}:${home}/.local/libexec"
  ];
in
{
  # The native account's authorized_keys and LAN recovery credentials do
  # not grant entry here. This single public key is provisioned outside Git.
  services.openssh.authorizedKeysFiles = lib.mkForce [ "%h/.ssh/nixos-hyperv.pub" ];
  # Home Manager left persistent user units (including the Lucy timer) and
  # both agents have hooks that invoke ~/.local/libexec/nibli-lucy.
  systemd.services."user@".serviceConfig.BindReadOnlyPaths = view;
  systemd.services.sshd.serviceConfig.BindReadOnlyPaths = view;
  # The native login shell. Its settings are already in the shared home, and
  # they make Zellij open every pane with it.
  programs.fish = {
    enable = true;
    generateCompletions = false; # as in modules/nixos/users.nix
  };
  users.users.dhilipsiva.shell = pkgs.fish;
  environment.variables.NIXOS_HYPERV_SHARED = "1";
  users.motd = "Hyper-V on the live NixOS SSD. Work locally. Run zellij attach -c agents.";
  environment.etc."hyperv-shared".text = ''
    This is the native home and worktree. Use agent-run per pane. No Git pushes,
    deployment, full flake checks (KVM), Lucy, GPU or Ollama in this session.
    sudo changes the real installation. Leave system updates to native NixOS.
  '';
}
