# On demand. Real SSH login, Zellij server, cgroups and rootless Docker,
# without Windows, network access or a private key from any installed machine.
{
  pkgs,
  trialModules,
  shared ? false,
}:
pkgs.testers.runNixOSTest {
  name = if shared then "hyperv-shared-session" else "hyperv-trial";
  node.pkgsReadOnly = false;
  nodes.machine = { pkgs, ... }: {
    imports = trialModules;
    virtualisation = {
      cores = 8;
      memorySize = 4096;
    };
    environment.etc."test-container/busybox".source = "${pkgs.pkgsStatic.busybox}/bin/busybox";
    environment.etc."test-worker".source = pkgs.writeShellScript "test-worker" ''
      cut -d: -f3 /proc/self/cgroup > "$HOME/$1.scope"
      exec sleep 900
    '';
    system.stateVersion = "26.11";
  };
  testScript = ''
    from datetime import timedelta
    import shlex

    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("sshd.service")
    machine.succeed("ssh-keygen -q -t ecdsa -b 256 -f /tmp/client -N \"\"")
    machine.succeed("install -D -m600 -o dhilipsiva -g users /tmp/client.pub /home/dhilipsiva/.ssh/authorized_keys; chown dhilipsiva:users /home/dhilipsiva/.ssh")
    machine.succeed("awk '{print \"127.0.0.1 \" $1 \" \" $2}' /etc/ssh/ssh_host_ed25519_key.pub > /tmp/hosts")
    ssh = "timeout 45 ssh -n -i /tmp/client -o UserKnownHostsFile=/tmp/hosts -o StrictHostKeyChecking=yes -o BatchMode=yes "
    machine.fail(ssh + "root@127.0.0.1 true")
    shared = ${if shared then "True" else "False"}
    if shared:
        machine.succeed("mkdir -p /home/dhilipsiva/.config/systemd/user /home/dhilipsiva/.local/libexec")
        machine.succeed("chown dhilipsiva:users /home/dhilipsiva/.local /home/dhilipsiva/.config")
        machine.succeed("echo native > /home/dhilipsiva/.config/systemd/user/lucy-backup.timer")
        machine.succeed("echo 'exit 1' > /home/dhilipsiva/.local/libexec/nibli-lucy && chmod +x /home/dhilipsiva/.local/libexec/nibli-lucy")
        machine.fail(ssh + "dhilipsiva@127.0.0.1 true")
        machine.succeed("install -m600 -o dhilipsiva -g users /tmp/client.pub /home/dhilipsiva/.ssh/nixos-hyperv.pub")

    def guest(cmd: str) -> str:
        return machine.succeed(ssh + "dhilipsiva@127.0.0.1 " + shlex.quote(cmd))

    if shared:
        guest("test -n \"$FISH_VERSION\"")
        guest("test \"$NIXOS_HYPERV_SHARED\" = 1 && test ! -e ~/.config/systemd/user/lucy-backup.timer && ~/.local/libexec/nibli-lucy")
        guest("systemd-run --user --wait --pipe /home/dhilipsiva/.local/libexec/nibli-lucy")
        guest("systemctl --user show lucy-backup.timer -p LoadState --value | grep -x not-found")
        machine.succeed("grep 'exit 1' /home/dhilipsiva/.local/libexec/nibli-lucy")
        machine.succeed("grep native /home/dhilipsiva/.config/systemd/user/lucy-backup.timer")
    else:
        guest("test \"$NIXOS_HYPERV_TRIAL\" = 1")
    guest("codex --version && claude --version")
    for session in ["agents", "builds"]:
        guest(f"TERM=xterm-256color zellij attach -b {session} -- agent-run /etc/test-worker {session} </dev/null >{session}.log 2>&1")
        machine.wait_for_file(f"/home/dhilipsiva/{session}.scope", timeout=timedelta(seconds=20))
    machine.wait_until_succeeds("! pgrep -u 1000 -x sshd-session", timeout=timedelta(seconds=20))
    # Wait past logind's usual 10s stop delay with no SSH sessions.
    machine.succeed("sleep 13")
    machine.succeed("systemctl is-active user@1000.service")
    guest("zellij list-sessions --short | grep -x agents")
    scopes = []
    for session in ["agents", "builds"]:
        path = machine.succeed(f"cat /home/dhilipsiva/{session}.scope").strip()
        assert path.endswith(".scope") and "user@1000.service" in path, path
        scopes.append(path)
        machine.succeed(f"grep -q '^populated 1' /sys/fs/cgroup{path}/cgroup.events")
        values = machine.succeed(f"cd /sys/fs/cgroup{path} && cat memory.max memory.high memory.oom.group").split()
        assert values == [str(12 * 1024**3), "max", "0"], values
        machine.succeed(f"grep -E '^Cpus_allowed_list:[[:space:]]+0-3$' /proc/$(head -1 /sys/fs/cgroup{path}/cgroup.procs)/status")
        assert guest("systemctl --user show -p OOMPolicy --value " + path.split("/")[-1]).strip() == "continue"
    assert scopes[0] != scopes[1]
    guest("docker info --format '{{json .SecurityOptions}}' | grep rootless")
    guest("tar -C /etc/test-container -chf - busybox | docker import - local-test && docker run --rm local-test /busybox true")
    guest("nix --version && nix store info")
    machine.succeed("grep -x 4-5 /sys/fs/cgroup/system.slice/nix-daemon.service/cpuset.cpus.effective")
    machine.fail(ssh + "dhilipsiva@127.0.0.1 'sudo -n true'")
    guest("trial-cpu quota")
    machine.succeed("grep -x 0-7 /sys/fs/cgroup/user.slice/cpuset.cpus.effective && grep '^400000 ' /sys/fs/cgroup/user.slice/cpu.max")
    guest("agent-run stress-ng --cpu 8 --timeout 2s")
    guest("trial-cpu split")
    machine.succeed("grep -x 0-3 /sys/fs/cgroup/user.slice/cpuset.cpus.effective && grep '^max ' /sys/fs/cgroup/user.slice/cpu.max")
    machine.succeed("systemctl show user@1000.service -p TimeoutStopUSec --value | grep -x 45s")
    guest("systemctl --user show docker.service -p TimeoutStopUSec --value | grep -x 30s")
    machine.fail("systemctl is-active ollama-proxy.socket lucy-backup.timer nixos-update.timer display-manager.service")
    machine.fail("ss -lnt | grep :11434")
    machine.shutdown()
  '';
}
