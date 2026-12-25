# Phase B · Disposable NixOS trial on Windows 11 Pro

**Use only the new 128 GiB VHDX. Leave both physical SSDs online as found.**
Cancel any prompt to initialize, repair or format a Windows disk. Never attach
a physical disk, share a drive, mount Linux in WSL or import a saved VM.

This tests the repo's pinned Linux agents under Hyper-V while you game.
It starts with an empty home, fresh agent logins and throwaway work. Your
native checkouts, keys and uncommitted files stay on the SSD. Windows runs
the VM and SSH client. Trust the Windows administrator with the VM's contents.

The owner accepted [Phase A](../WINDOWS-HYPERV.md) for a disposable trial.
The hypervisor was already active. The short second sample was noisy and
missed the 1% low target. Retest with a fresh baseline and include any
anti-cheat clients you rely on.

## 1. Prepare Windows

- Finish pending updates. Verify the time zone, date and wall clock against
  a phone. Watch for a UTC versus local time offset. Use **Settings → Time &
  language → Date & time → Sync now**. Check after every boot from Linux.
  Stop if wrong. This trial leaves both operating systems' hardware clock
  settings alone.
- Keep hibernation and Fast Startup off. Check `powercfg /a`. Record the
  current active power plan first. For the duration of the test, prevent AC
  sleep and replace the unusable Hibernate response with
  [Shut down at critical battery](https://learn.microsoft.com/en-us/windows-hardware/customize/power-settings/battery-settings-critical-battery-action)
  on battery power. The following [commands](https://learn.microsoft.com/en-us/windows-hardware/design/device-experiences/powercfg-command-line-options)
  change the active Windows plan. Run in **administrator Windows PowerShell**
  and verify the DC critical action is `0x00000003`. If the UPS is managed
  separately, configure its own shutdown action.

```powershell
powercfg.exe /getactivescheme
powercfg.exe /query SCHEME_CURRENT SUB_BATTERY
powercfg.exe /change standby-timeout-ac 0
powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_BATTERY 637ea02f-bbcb-4015-8e2c-a1c7b9c0b546 3
powercfg.exe /setactive SCHEME_CURRENT
powercfg.exe /query SCHEME_CURRENT SUB_BATTERY
```

- If the critical action is hidden, check `powercfg.exe /qh SCHEME_CURRENT SUB_BATTERY`
  for the same GUID. After the trial restore your preferred AC sleep
  timeout. Keep a working UPS shutdown policy.
- Stay at the PC. On loss of mains power, stop the trial immediately and
  shut down Windows. For unattended use later, arrange a tested UPS shutdown
  triggered within 30 seconds of switching to battery and measure the time
  to power off under load. A critical percentage alone may be too late.
  Check Windows Update restart times before starting a long run.
- Download the current stable **NixOS 26.11 minimal ISO for 64-bit Intel/AMD**
  from [NixOS](https://nixos.org/download/). Keep it on the Windows drive
  and get the matching SHA-256 from the same release. Reserve 140 GiB free
  on the Windows system volume. Do not lower host Secure Boot or enable
  nested virtualization to troubleshoot a network warning.

## 2. Create and boot a blank trial

Use the **40-character revision supplied with this handoff** from the
verified commit on GitHub. Keep both PowerShell windows open. Run this
first block in **each** window, once as administrator for Hyper-V and once
as your regular gaming account for SSH. Each gets its own working directory.
If the accounts share a profile, use the existing directory.

```powershell
$rev = (Read-Host 'Full verified commit').Trim()
if ($rev -cnotmatch '^[0-9a-f]{40}$') { throw 'Use the full Git commit.' }
$base = "https://raw.githubusercontent.com/dhilipsiva/NixOS/$rev/hyperv"
$work = Join-Path $env:LOCALAPPDATA "NixOS-Trial-$rev"
New-Item -ItemType Directory -Path $work -Force | Out-Null
Set-Location -LiteralPath $work
```

In the **administrator** window, download and inspect [Trial.ps1](Trial.ps1).
If Windows marks it as downloaded, use `Unblock-File -LiteralPath .\Trial.ps1`
only after reviewing it. For a personal PC that restricts local scripts,
`Set-ExecutionPolicy -Scope Process RemoteSigned` applies to this window
only. Respect any managed policy.

```powershell
Invoke-WebRequest -UseBasicParsing "$base/Trial.ps1" -OutFile .\Trial.ps1
Get-Content .\Trial.ps1
```

```powershell
.\Trial.ps1 Check
$iso = (Read-Host 'Full local ISO path without quotes').Trim()
$sha = (Read-Host 'Official SHA-256, 64 hex digits').Trim()
.\Trial.ps1 Setup -Iso $iso -Sha256 $sha
.\Trial.ps1 Check
.\Trial.ps1 BootISO
vmconnect.exe localhost NixOS-Trial
```

Run commands one at a time and stop at any error. Setup creates a Generation 2
VM on **Default Switch**, 8 vCPUs, fixed 32 GiB RAM, no GPU, no checkpoints,
manual start and graceful shutdown. Only this VM has Secure Boot off for
the unsigned ISO and trial bootloader. No VM starts until `BootISO`.
Use this helper for every start. Hyper-V Manager can bypass the checks.

If setup is interrupted, don't adopt or overwrite existing files. Check
the VM and the folder `%ProgramData%\Microsoft\Windows\Hyper-V\NixOS-Trial`.
Preserve the local `trial.json` receipt for VM and disk identity checks.

## 3. Install from the official ISO

In **VMConnect**, let the ISO boot to the `nixos` shell. Verify the clock,
one blank 128 GiB disk, a DHCP address and HTTPS. Confirm that
`/dev/sda` is the **only** disk and has no partitions. A DVD and loops are
normal. If networking fails, check the Default Switch and adapter first.
Neither this trial nor the Default Switch needs nested virtualization.

```bash
date -Is
lsblk -o NAME,TYPE,SIZE,MODEL,FSTYPE
ip -4 -brief address
curl -fsS https://cache.nixos.org/nix-cache-info
curl -fsS -o /dev/null https://github.com/dhilipsiva/NixOS
sudo ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
passwd
```

Give only the live ISO's `nixos` account a strong, unique temporary
password. It has passwordless sudo. Use an isolated trial with no untrusted
VMs. The installed system uses public keys only.

In **regular Windows PowerShell** use the IPv4 address shown in VMConnect.
Read [install.sh](install.sh) before running it. Confirm that the client
fingerprint is your existing ECDSA P-256 key from Phase A. Only the file
ending in `.pub` goes into the trial.

```powershell
Invoke-WebRequest -UseBasicParsing "$base/install.sh" -OutFile .\install.sh
Get-Content .\install.sh
$pub = Join-Path $HOME '.ssh\id_ecdsa.pub'
ssh-keygen.exe -lf $pub
$ip = (Read-Host 'IPv4 address of the live ISO').Trim()
if ($ip -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { throw 'Expected IPv4.' }
$opts = @('-o','HostKeyAlias=nixos-trial-iso','-o','HostKeyAlgorithms=ssh-ed25519',
          '-o','StrictHostKeyChecking=ask','-o','ForwardAgent=no',
          '-o','ClearAllForwardings=yes','-o','PubkeyAuthentication=no')
scp.exe @opts .\install.sh $pub "nixos@${ip}:/home/nixos/"
```

At the first prompt compare the **ISO's** ED25519 fingerprint with the one
in VMConnect before accepting. If the transfer fails, stop. After success
run the following in the same regular window.

```powershell
ssh.exe @opts -t "nixos@$ip" "sudo bash /home/nixos/install.sh $rev"
```

Check the displayed **Windows** public fingerprint again. Only then type
`INSTALL TRIAL`. The installer checks the live ISO, UEFI, Hyper-V, disk
count, vendor, model, size, signatures and mounts twice. It formats the
blank VHDX and builds the pinned flake directly on it. Leave the VM running
until the installer prints **Installation complete**. Record the new
**installed guest** ED25519 fingerprint. It differs from the ISO and desktop.

On failure keep the exact error. Never force a retry on a partially installed
disk. To finish successfully, run `sudo systemctl poweroff` in **VMConnect**
and wait for **Off**. In **administrator PowerShell** run these in order.

```powershell
.\Trial.ps1 FinishInstall
.\Trial.ps1 Start
.\Trial.ps1 Address
```

Wait for startup before `Address`. Retry after 30 seconds. If the Hyper-V
address service is unavailable, use the IPv4 shown on the VM console
(press Enter to redraw). If no address appears, inspect Default Switch and
the guest adapter. Stop if the VM has no network. Leave the physical
network adapters and anti-cheat settings alone.

## 4. Connect and run Linux agents

In your **regular** account, add this unique block once, before broad
`Host *` defaults, in `%USERPROFILE%\.ssh\config`. Preserve existing entries.

```sshconfig
Host nixos-trial
    User dhilipsiva
    IdentityFile ~/.ssh/id_ecdsa
    IdentitiesOnly yes
    HostKeyAlias nixos-trial
    HostKeyAlgorithms ssh-ed25519
    CheckHostIP no
    StrictHostKeyChecking ask
    ForwardAgent no
    ClearAllForwardings yes
```

Run the printed `ssh -o HostName=<current-ip> nixos-trial` command in
**Windows Terminal as your regular user**. Compare the first prompt with
the **installed guest** fingerprint recorded above. Stop on mismatch.
The alias stays fixed across IP changes. Keep the three host identities
separate. Never clear host key checks to suppress a warning.

Inside **NixOS** check these results before using credentials.

```bash
date -Is
systemd-detect-virt
nproc --all
free -h
systemctl --failed
systemctl --user --failed
systemctl is-active hv-kvp.service
cat /etc/hyperv-trial
docker info --format '{{json .SecurityOptions}}'
docker run --rm hello-world
codex --version
claude --version
mkdir -p ~/trial
cd ~/trial
git init
cargo new --vcs none smoke
agent-run cargo test --manifest-path smoke/Cargo.toml
```

Expect `microsoft`, eight online vCPUs, approximately 32 GiB, no unexplained
failed units, `rootless` and a passing build. Check that the clock agrees
with Windows. Use `codex login --device-auth` if enabled for your account
and `claude auth login` inside Linux. Follow each provider's sign-in
instructions. Never paste credentials into the repo or send them back.
The guest has no desktop keyring, Lucy or backup timer, CUDA, Ollama,
host secrets or nested KVM. Keep Git local. Avoid full `nix flake check`,
`nixosctl` and any operation on a native checkout.

```bash
zellij attach -c agents
```

Run `agent-run codex` and `agent-run claude` in separate panes. Give each
a different scratch file in `~/trial` to edit and a small test to run.
Use a third pane for `agent-run bash -c 'sleep 90 && date -Is > ~/trial/survived'`.
Close the SSH window, wait two minutes, reconnect and run
`zellij attach agents`. Verify both sessions and the timestamp file.
Each `agent-run` gets a separate 12 GiB cap with `OOMPolicy=continue`.
A memory failure can still kill a process. Zellij survives disconnects
while the VM runs. It cannot preserve active work through a VM shutdown.

## 5. Test gaming and shutdown

Repeat the [Phase A measurement method](../WINDOWS-HYPERV.md#2-benchmark-your-usual-games)
with updates quiet and the same settings. Record five measured runs after
warm-up for each condition. Use ten if spread exceeds 5%. Treat persistent
noise as inconclusive. Check actual play and any anti-cheat you rely on.

| Condition | What to run |
| --- | --- |
| Baseline | Hyper-V enabled, VM off |
| Idle | Installed guest running with no agent jobs |
| Split CPUs | `trial-cpu split` then `agent-run stress-ng --cpu 8 --timeout 30m` in a spare pane |
| Quota | Stop the previous load with Ctrl+C, run `trial-cpu quota` and repeat the same load |
| Real work | Use the smoother mode with the two cloud agents, a build and rootless Docker |

Repeat the timed load if it expires. The default split uses **virtual**
CPUs 0–3 for user work and 4–5 for Nix. Quota mode permits all eight and
caps each group at 400% and 200% respectively. Neither mode binds Windows
threads to a particular Ryzen CCD. Rebooting the VM restores the split.
Aim for median 1% lows within 5% of the fresh VM-off baseline, smooth input
and no new freezes. Record median average FPS and spread too.

Finish the jobs and stop containers. In **administrator PowerShell** run
`.\Trial.ps1 Stop`. Time it and confirm **Off** within 90 seconds. If it
hangs, inspect VMConnect and record the error. Never use Save, Turn Off
or force. Repeat `Start`, `Address`, SSH and `Stop` once. Verify the same
guest fingerprint and the saved test file after the cold start. The agent
processes themselves must be started again.

**Stop before any physical disk work.** Report the game comparisons, clock,
UPS status, Default Switch and SSH results, agent logins, logout survival,
Docker, builds, shutdown time and restart results privately. Omit credentials.
Keep the VHDX until you have logged out of cloud accounts or revoked trial
sessions and saved anything worth keeping. Only after a separate owner
decision, follow the [Phase C shared SSD guide](SHARED.md). A tested restore
is strongly recommended. The VHDX does not back up the installed system.

### Maintainer checks on native NixOS

Run `nix build --no-link .#hyperv-trial .#checks.x86_64-linux.hyperv-trial`
and the on-demand `nix build -L --no-link .#hyperv-trial-test`. For the
offline Windows mocks run `nix shell nixpkgs#powershell -c pwsh -NoProfile -File tests/hyperv-helper.ps1`
on Linux. The QEMU test exercises the common guest workload. Only this
Windows trial can verify actual Hyper-V firmware, networking and game behavior.
