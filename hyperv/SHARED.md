# Phase C · Boot the installed NixOS SSD under Windows

Use this on the enrolled desktop after the [VHDX trial](README.md) has
passed. **This boots the real installation read/write.** A stale VM, power
loss or disk mistake can destroy native data, including uncommitted work.
A separate, verified restore is strongly recommended. The trial VM and
the protected boot entry cannot recover lost data. Keep the trial VM off.

Windows runs Hyper-V and your SSH client. The agent processes, logins and
checkouts live in Linux. Windows administrators can inspect or change this
unencrypted installation. The helper has no agent management or telemetry.

**Never run the trial installer, format or initialize a disk, attach the
SSD in Hyper-V Manager, mount it in WSL, or save, checkpoint or resume
this VM.** Only the helper manages the attachment. The checks cover its
own operations. An administrator can bypass them.

## 1. Before leaving native NixOS

In the desktop checkout, verify the revision and the two public fingerprints.
Keep the SHA and fingerprints handy in Windows.

```bash
cd /home/dhilipsiva/projects/dhilipsiva/NixOS
git rev-parse HEAD
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
ssh-keygen -lf ~/.ssh/nixos-hyperv.pub
```

The first fingerprint authenticates the real desktop. The second must match
the Windows client (`ssh-keygen.exe -lf "$HOME\.ssh\id_ecdsa.pub"`).
The guest accepts only the public key in `~/.ssh/nixos-hyperv.pub`. Keep the
private key on Windows. This file adds no native SSH access.

If the published revision has not been staged yet, run the first command
below and authenticate locally. Always verify the result with the second.

```bash
scripts/nixosctl stage --host desktop
sudo bootctl --no-pager list
```

Stop on any error. Confirm the ordinary generation is the default and you
see the matching `Generation N-hyperv` entry and protected recovery. Record
the generation number. Leave physical Secure Boot and boot order alone.
Save your work, stop active containers, and use `reboot-to-windows` when
ready. It reboots immediately. Linux processes do not survive this reboot.

## 2. Correct Windows time and power before starting

Every boot, verify time zone, date and wall clock against a phone. Use
**Settings → Time & language → Date & time → Sync now** if needed. Resolve
any 5 h 30 min offset before starting. The helper cannot verify wall time
or UPS runtime. Finish updates and check for pending restarts.

In **administrator Windows PowerShell**, record the current settings first.
These [power commands](https://learn.microsoft.com/en-us/windows-hardware/design/device-experiences/powercfg-command-line-options)
disable hibernation and Fast Startup, prevent automatic sleep and set the
[critical battery action](https://learn.microsoft.com/en-us/windows-hardware/customize/power-settings/battery-settings-critical-battery-action)
on battery to Shut down in the active plan. Check each command for errors.

```powershell
powercfg.exe /getactivescheme
powercfg.exe /qh SCHEME_CURRENT SUB_SLEEP
powercfg.exe /qh SCHEME_CURRENT SUB_BATTERY
powercfg.exe /hibernate off
powercfg.exe /change standby-timeout-ac 0
powercfg.exe /change standby-timeout-dc 0
powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_BATTERY 637ea02f-bbcb-4015-8e2c-a1c7b9c0b546 3
powercfg.exe /setactive SCHEME_CURRENT
powercfg.exe /a
```

Confirm hibernation and Fast Startup are unavailable. Keep them off.
Check the UPS vendor software too. Stay at the PC and stop the VM immediately
on loss of mains power, then shut Windows down. Before unattended use, test
timed UPS shutdown with the disposable guest under load. Aim to initiate
shutdown within 30 seconds on battery and measure the time to fully power off
against actual runtime. Never sleep, restart or power off Windows with the
SSD attached. Close games first if needed to reduce power draw.

## 3. Create the empty VM once

Use the exact **40-character Git revision** from step 1. In administrator
PowerShell, download the [helper](Shared.ps1) to a new directory and
inspect it. Keep this directory for subsequent runs.

```powershell
$rev = Read-Host 'Published NixOS revision'
if ($rev -notmatch '^[0-9a-f]{40}$') { throw 'Expected a full Git revision' }
$folder = Join-Path $env:LOCALAPPDATA "NixOS-Shared-$rev"
New-Item -ItemType Directory -Path $folder -ErrorAction Stop
Set-Location -LiteralPath $folder
Invoke-WebRequest -UseBasicParsing "https://raw.githubusercontent.com/dhilipsiva/NixOS/$rev/hyperv/Shared.ps1" -OutFile .\Shared.ps1
$expected = 'bcbd2223eff2a7fb851faea2e674142572314265ec0bcd210a90bca7775c697b'
if ((Get-FileHash .\Shared.ps1 -Algorithm SHA256).Hash -ne $expected) { throw 'Unexpected helper file' }
Get-Content .\Shared.ps1
```

After review, if needed use `Unblock-File -LiteralPath .\Shared.ps1` and
`Set-ExecutionPolicy -Scope Process RemoteSigned` in that window only.
Respect managed policy. Run commands one at a time and stop on errors.

```powershell
.\Shared.ps1 Check
.\Shared.ps1 Setup
.\Shared.ps1 Check
```

Neither action changes the SSD. Initial enrollment needs the original
online, unmounted Linux partition inventory. The helper checks both NVMe
namespace IDs and GPT disk GUIDs, the separate Windows boot disk and the
Linux partition layout and GUIDs. Disk numbers may change. Never edit the
expected identity to get past a failure. When offline, partition details
can be unavailable. The helper still requires both disk identities.

Expect **Off**, **attached = False**. `NixOS-Shared` has no VHDX or DVD,
8 vCPUs, 32 GiB fixed RAM, no GPU, no nested virtualization, an internal
Default Switch, guest shutdown, manual start and no checkpoints. Secure
Boot is off only in this Generation 2 VM. Keep the registered VM and its ID.

## 4. Start under supervision

In administrator PowerShell from that directory, start the VM, then open
its console straight away. **Don't open the console while the VM is off.**
Its own Start button skips the helper and runs the VM without the SSD.

```powershell
.\Shared.ps1 Check
.\Shared.ps1 Start
vmconnect.exe localhost NixOS-Shared
```

Only `Start` [takes the verified SSD offline in Windows](https://learn.microsoft.com/en-us/powershell/module/storage/set-disk),
rechecks it and [attaches it to virtual SCSI](https://learn.microsoft.com/en-us/powershell/module/hyper-v/add-vmharddiskdrive).
**Hold Space in VMConnect as soon as it opens** for the boot menu. Choose
the newest matching **Generation N-hyperv**. Never choose an old generation,
the ordinary desktop or recovery inside Hyper-V. The new boot entries check
the platform before mounting root. Older entries have no such guard.

The guest sets a [boot default](https://www.freedesktop.org/software/systemd/man/latest/bootctl.html)
in the VM's EFI variables for subsequent starts. Native NixOS stays first
on bare metal with full CPU, RAM and GPU. Watch the second cold start too.

```powershell
.\Shared.ps1 Address
```

Retry after 30 seconds if necessary. If KVP is unavailable, use the IPv4
on the VM console (press Enter to redraw). If there is no network, stop
the VM and check the Default Switch.

## 5. Connect from regular Windows Terminal

Add this block once before any general `Host *` settings in
`$HOME\.ssh\config` under your regular Windows account. Keep the separate
trial alias.

```sshconfig
Host nixos-shared
    User dhilipsiva
    IdentityFile ~/.ssh/id_ecdsa
    IdentitiesOnly yes
    HostKeyAlias nixos-shared
    HostKeyAlgorithms ssh-ed25519
    CheckHostIP no
    StrictHostKeyChecking ask
    ForwardAgent no
    ClearAllForwardings yes
```

Run the exact `ssh -o HostName=<current-ip> nixos-shared` printed by
`Address`. **Compare the ED25519 fingerprint with the native host from
step 1 before accepting.** Stop on mismatch. The alias keeps this identity
across IP changes. Provide the Windows key passphrase locally.

Check Linux before starting agents.

```bash
date -Is
hostname
systemd-detect-virt
echo "$NIXOS_HYPERV_SHARED"
nproc --all
findmnt -no SOURCE,FSTYPE,OPTIONS /
findmnt -no SOURCE,FSTYPE,OPTIONS /boot
systemctl is-active hyperv-boot-default.service
docker info --format '{{json .SecurityOptions}}'
cd ~/projects/dhilipsiva/NixOS
git status --short --branch
zellij attach -c agents
```

Expect `dhilipsiva-hyperv`, `microsoft`, `1`, eight CPUs, the installed
ext4 root, a read-only FAT ESP, `active` and rootless Docker. Check that the
worktree is yours. Start each workload in its own pane, for example
`agent-run codex` and `agent-run claude`. The home and local edits are
shared. SSH may leave desktop keyrings locked. If an agent needs a login,
use its Linux login flow. Leave private Git access, pushes, full flake
checks, staging and publishing to native NixOS.

`sudo` takes your native password. Run `sudo true` on its own to check it.
It changes the real installation, so keep it to logs, services and repairs
in the guest. **Never run `nixos-rebuild`, `nixosctl stage`, `nixosctl
cleanup` or `nix-collect-garbage` here, or remount `/boot` read/write.**
Agents cannot use `sudo` without the password. Never type it in their panes.

Close the terminal and reconnect with `Address`, SSH and
`zellij attach agents` to check continuity. Disconnecting leaves the VM
running. Every `agent-run` scope has a 12 GiB hard limit. Memory exhaustion
can still kill a process. The default split uses virtual CPUs 0–3 for user
work and 4–5 for the Nix daemon. `trial-cpu quota` and `trial-cpu split`
switch the tested modes until reboot. Neither reserves a physical Ryzen CCD.

This is a headless session with your native shell and programs. Both boot
entries belong to one generation, so a native update, or a program added to
`home/dhilipsiva/packages.nix`, reaches the guest at its next start.
Graphical programs have no display here. Native Home Manager
activation, desktop services, Lucy and its hourly backup, Ollama, GPU and
nightly machine updates stay out of the guest. SSH and the user manager
see temporary read-only views of `~/.config/systemd/user` and
`~/.local/libexec` to suppress existing timers and Lucy hooks. Their files
stay intact. Rootless Docker uses your live data too. Inspect `docker ps`
for containers with restart policies.

## 6. Shut down before changing operating systems

Save changes, finish jobs and stop containers. In administrator PowerShell
run these separately. Allow time for [guest shutdown](https://learn.microsoft.com/en-us/powershell/module/hyper-v/stop-vm).

```powershell
.\Shared.ps1 Stop
.\Shared.ps1 Check
```

Confirm **Off**, **attached = False**, **offline = True**. Leave the SSD
offline in Windows. Test a second `Start`, SSH and `Stop` cycle before
relying on it. After a clean stop, restart Windows to return to native
NixOS. Choose the ordinary generation on physical hardware. Verify GPU,
desktop login and your edits there. Zellij sessions end with the VM.

- **Wrong boot entry** — If still in the initrd with root unmounted,
  send Ctrl+Alt+Delete from VMConnect, hold Space and select the matching
  entry. If the guest reached Linux, request a clean `Stop`. Never force off.
- **Interrupted start or shutdown** — Inspect VMConnect. `Stop` remains
  available after a power-plan change. It detaches only from an off VM.
  After an orderly host shutdown with the exact disk still attached to the
  off VM, `Start` can detach it and revalidate before attaching. For a hang,
  saved state, unexpected attachment or identity mismatch, stop operations
  and diagnose. Never resume a saved VM after native writes.
- **Native boot issue** — With the VM fully off and detached, use the
  previous native generation or protected recovery on physical hardware.
  Neither restores lost files. Keep using the disposable VM while diagnosing.

### Repeatable tests on native NixOS

```bash
nix build --no-link .#checks.x86_64-linux.hyperv-shared .#hyperv-guard-test .#hyperv-shared-test
nix shell nixpkgs#powershell -c pwsh -NoProfile -File tests/hyperv-shared.ps1 -Inventory /path/to/private-phase-a.json
```

The QEMU tests cover the platform guard and shared-home sessions. The
PowerShell test mocks disk and Hyper-V commands using the local Phase A
report. Only Windows can verify real firmware, passthrough and shutdown.
Keep the report private.
