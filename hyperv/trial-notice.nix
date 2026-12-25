{
  environment.variables.NIXOS_HYPERV_TRIAL = "1";
  environment.etc."hyperv-trial".text = ''
    Disposable NixOS guest. Work locally. No publishing, pushing, host deployment,
    full flake checks (KVM), Lucy, GPU or Ollama. Use targeted non-VM tests.
    Start a separate agent-run COMMAND in each Zellij pane.
  '';
  users.motd = "Disposable Hyper-V guest. Read /etc/hyperv-trial. Use zellij attach -c agents.";
}
