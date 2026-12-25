# Phase A · Check Windows gaming with Hyper-V

**Ready for the trial?** Continue to the [Phase B Windows handoff](hyperv/README.md)
after the owner accepts the game results. The trial uses a new VHDX only.

After a successful trial and a separate decision to share the installed SSD,
use the [Phase C Windows handoff](hyperv/SHARED.md).

Find out whether your games still work well with Hyper-V enabled
and **no VM running**. This is the Windows Pro side of the Ryzen 9 9950X3D
desktop. Allow time for a Windows restart and at least five benchmark runs
per game on each side of the restart.

The eventual guest will run your existing agents inside NixOS. Windows
Terminal will connect over SSH to Zellij. There is no Windows agent to
install. Treat [Windows administrators as trusted](https://learn.microsoft.com/en-us/system-center/vmm/deploy-guarded-host-fabric?view=sc-vmm-2025)
because they can inspect the VM and its storage.

**Leave both SSDs alone.** Cancel any prompt to initialize, repair or format a
disk. Do not mount Linux in WSL, take a disk offline, attach a disk to Hyper-V
or create a VM during this check. Leave Secure Boot, Windows security features,
anti-cheat, sleep, hibernation and UPS settings unchanged.

## 1. Save the starting state

Boot Windows from the firmware menu. Finish pending updates before taking
measurements. If BitLocker or device encryption is on,
make sure you can [recover the Windows drive](https://support.microsoft.com/en-us/windows/security/encryption/find-your-bitlocker-recovery-key)
before changing Windows features. Keep the recovery key private.

Open **Windows PowerShell** as administrator. Run this block now and enter
`before`. After the restart in step 3, run the same block and enter `after`.
It reads the Windows configuration and writes a dated JSON report under
`%LOCALAPPDATA%\NixOS-HyperV`. It makes no disk configuration changes.

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $phase = (Read-Host 'Enter before or after').Trim().ToLowerInvariant()
    if ($phase -notin 'before','after') { throw 'Use before or after.' }
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $pc = Get-CimInstance -ClassName Win32_ComputerSystem
    $feature = Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V
    $disks = foreach ($disk in (Get-Disk | Sort-Object Number)) {
        $parts = @()
        $status = 'OK'
        try {
            $parts = @(Get-Partition -DiskNumber $disk.Number |
                Sort-Object PartitionNumber |
                Select-Object PartitionNumber,Guid,GptType,Offset,Size,IsBoot,IsSystem)
        } catch {
            $status = 'Unavailable. Leave this disk as found.'
        }
        [pscustomobject]@{
            Number = $disk.Number
            Model = $disk.FriendlyName
            Bus = [string]$disk.BusType
            Bytes = $disk.Size
            Style = [string]$disk.PartitionStyle
            Guid = $disk.Guid
            UniqueId = $disk.UniqueId
            SerialNumber = $disk.SerialNumber
            AdapterSerialNumber = $disk.AdapterSerialNumber
            IsBoot = $disk.IsBoot
            IsSystem = $disk.IsSystem
            IsOffline = $disk.IsOffline
            IsReadOnly = $disk.IsReadOnly
            PartitionQuery = $status
            Partitions = $parts
        }
    }
    $versions = @()
    $running = $null
    $management = 'Not checked'
    if ($feature.State -eq 'Enabled') {
        try {
            $versions = @(Get-VMHostSupportedVersion | ForEach-Object { [string]$_.Version })
            $running = @(Get-VM | Where-Object { $_.State -eq 'Running' }).Count
            $management = 'OK'
        } catch {
            $management = 'Unavailable. Check the Hyper-V management tools and restart status.'
        }
    }
    $power = @(powercfg.exe /a)
    if ($LASTEXITCODE -ne 0) { throw 'powercfg /a failed.' }
    $report = [pscustomobject]@{
        Phase = $phase
        Windows = $os.Caption
        Version = $os.Version
        Build = $os.BuildNumber
        HyperVFeature = [string]$feature.State
        HypervisorPresent = $pc.HypervisorPresent
        Management = $management
        SupportedVMVersions = $versions
        RunningVMs = $running
        PowerStates = $power
        Disks = @($disks)
        PhysicalDisks = @(Get-PhysicalDisk |
            Select-Object FriendlyName,Size,SerialNumber,AdapterSerialNumber,UniqueId)
    }
    $dir = Join-Path $env:LOCALAPPDATA 'NixOS-HyperV'
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $file = Join-Path $dir "$phase-$(Get-Date -Format yyyyMMdd-HHmmss).json"
    $report | ConvertTo-Json -Depth 6 | Out-File -LiteralPath $file -Encoding utf8 -NoClobber
    $report | Format-List -Property Phase,Windows,Version,Build,HyperVFeature,HypervisorPresent,Management,SupportedVMVersions,RunningVMs
    $disks | Format-Table -Property Number,Guid,IsBoot,IsSystem,IsOffline,PartitionQuery -AutoSize
    $power
    Write-Host "Local report saved to $file"
}
```

Both drives are the same model and size. The NixOS disk has a 1 GiB EFI
partition and one large Linux partition. The Windows disk has a 200 MiB EFI
partition, a Microsoft reserved partition, Windows and recovery. Windows
[disk numbers can change](https://learn.microsoft.com/en-us/windows-hardware/drivers/storage/msft-disk)
and [NVMe serials can differ from the printed serial](https://www.dell.com/support/kbdoc/en-us/000218659/windows-reported-serial-number-does-not-match-serial-number-printed-on-nvme-drive).
Keep the full reports locally for later verification. Flag missing identifiers,
unexpected partitions or conflicting boot flags. Never guess the disk identity.
[`powercfg /a`](https://learn.microsoft.com/en-us/windows-hardware/design/device-experiences/powercfg-command-line-options)
reports available sleep states. This inventory alone cannot confirm that
Fast Startup is disabled or that attaching a physical disk is safe.

Check `HyperVFeature` and `HypervisorPresent` separately. Windows security
features can already use the hypervisor. If it is present, label the baseline
**hypervisor already active**. Do not disable security features to obtain an
off result. If the feature is already enabled, skip the enable command and
report that the comparison is between two runs of the existing configuration.
If a feature change is pending, restart into Windows and repeat this step
before benchmarking.

## 2. Benchmark your usual games

- [ ] Close any existing VMs, WSL workloads and
      background builds normally. Keep the same driver, display settings,
      frame cap, power plan and capture tool for the entire comparison.
- [ ] Check each game's launcher, anti-cheat and entry into a normal match.
      Use a built-in benchmark or the same 90-second route in a repeatable
      scene. Warm up once, then record **five** runs per game.
- [ ] Record average FPS and 1% low FPS for each run. Note stutter, input lag,
      disconnects and any error codes. If a metric is unavailable, mark it
      unavailable. Use only tools allowed by the game.

Run this optional calculator separately for each metric in each phase.
Enter five values separated by spaces, using a decimal point if needed.

```powershell
& {
    $samples = (Read-Host 'FPS values').Trim() -split '\s+'
    if ($samples.Count -notin 5,10) { throw 'Enter five or ten values.' }
    $v = @($samples | ForEach-Object {
        if ($_ -notmatch '^[0-9]+(\.[0-9]+)?$' -or [double]$_ -le 0) {
            throw 'Use positive FPS values separated by spaces.'
        }
        [double]$_
    } | Sort-Object)
    $mid = [int][math]::Floor($v.Count / 2)
    $median = if ($v.Count -eq 5) { $v[$mid] } else { ($v[$mid-1] + $v[$mid]) / 2 }
    $spread = 100 * ($v[-1] - $v[0]) / $median
    [pscustomobject]@{
        Runs = $v.Count
        MedianFPS = $median
        SpreadPercent = [math]::Round($spread, 2)
        Noisy = $spread -gt 5
        MinimumFor95Percent = $median * 0.95
    }
}
```

If either baseline metric is noisy, take five more runs **before enabling
Hyper-V** and enter all ten values. Use the same run count after enabling it.
If the second set alone is noisy, extend it to ten too. Persistent spread
above 5% makes that comparison inconclusive.

## 3. Enable Hyper-V and repeat

If the feature was disabled, save your work and run this in **administrator
Windows PowerShell**. This changes the [Windows Hyper-V feature](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/get-started/install-hyper-v?pivots=windows).
The command leaves the restart to you.

```powershell
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V -All -NoRestart
```

1. Choose **Restart** in Windows. Select Windows again from the firmware menu
   if necessary, including during any further restarts.
2. Repeat step 1 with `after`. Expect `HyperVFeature = Enabled`,
   `HypervisorPresent = True`, `Management = OK`, a list of supported VM
   versions and `RunningVMs = 0`. If management tools are missing, open
   **Turn Windows features on or off → Hyper-V → Hyper-V Management Tools**,
   enable the PowerShell module, restart if requested and check again.
3. If the hypervisor is inactive or the checks still fail, record the error
   and stop. Otherwise repeat step 2 with no VM running.

**Pass** when every game launches and plays normally, anti-cheat works,
and the median 1% low reaches at least 95% of its baseline with repeatable
measurements. Compare the `after` median 1% low to `MinimumFor95Percent`
from the `before` 1% lows. For example, a baseline of 120 FPS requires
at least 114 FPS. Compare median average FPS as well. Record any missing or
noisy results for review instead of declaring a measured pass.

**If a game breaks**, stop here. Record its error. If you enabled Hyper-V in
this checklist and want to revert, deselect only the newly enabled Hyper-V
components in **Turn Windows features on or off** and restart. Leave existing
virtualization and security settings intact.

## 4. Prepare the Windows SSH client

After the games pass, use a **regular Windows PowerShell** window under the
account you will game from. If `ssh-keygen.exe` is missing, install
[OpenSSH Client](https://learn.microsoft.com/en-us/windows-server/administration/openssh/openssh_install_firstuse)
in Windows Optional Features, then reopen PowerShell. No SSH server is needed.

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $key = Join-Path $HOME '.ssh\nixos-hyperv'
    New-Item -ItemType Directory -Path (Split-Path $key) -Force | Out-Null
    if (!(Test-Path -LiteralPath $key) -and !(Test-Path -LiteralPath "$key.pub")) {
        ssh-keygen.exe -t ed25519 -f $key -C nixos-hyperv
        if ($LASTEXITCODE -ne 0) { throw 'Key creation failed.' }
    }
    if (!(Test-Path -LiteralPath $key) -or !(Test-Path -LiteralPath "$key.pub")) {
        throw 'Incomplete key pair. Leave the existing file untouched.'
    }
    ssh-keygen.exe -lf "$key.pub"
    if ($LASTEXITCODE -ne 0) { throw 'Cannot read the public key.' }
    Get-Content -LiteralPath "$key.pub"
}
```

Use a passphrase. The block reuses an existing pair and displays only its
public fingerprint and public key. Keep the file without `.pub` on Windows.

## 5. Bring back the results

Copy this summary into the **private planning conversation**. Keep both JSON
reports outside Git. Share the two desktop disk records privately for fixture
testing, omitting unrelated devices. Never share a private key, passphrase,
BitLocker recovery key or access token.

```text
Windows edition, version and build
Hyper-V feature and hypervisor present, before → after
Management result, supported VM versions, running VM count
Available states from powercfg /a, including hibernation and Fast Startup
Disk or partition discrepancies and any missing identifiers
Windows SSH public key (one ssh-ed25519 line) and SHA256 fingerprint, if ready

For each game
  Game, mode, settings, scene and number of runs
  Before → after median average FPS and spread
  Before → after median 1% low FPS and spread
  Anti-cheat, match entry, stutter, input lag, error codes
  Pass / fail / inconclusive
```

**Stop here.** A pass allows a disposable trial on a new 128 GiB VHDX using
the official NixOS ISO on this PC. That trial will use eight vCPUs, 32 GiB
of fixed memory and no GPU passthrough. Those limits apply only to the VM.
Native NixOS keeps its full CPU, RAM and GPU access. A separate decision
follows the trial before the existing NixOS SSD can be attached.
