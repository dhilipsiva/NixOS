#Requires -Version 5.1
#Requires -RunAsAdministrator
# One PC, one specific GPT installation, one registered VM. No drive-number input.
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position=0)]
    [ValidateSet('Check','Setup','Start','Address','Stop')]
    [string]$Action
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$name = 'NixOS-Shared'
$dir = Join-Path $env:ProgramData 'Microsoft\Windows\Hyper-V\NixOS-Shared'
$receipt = Join-Path $dir 'vm.id'

# Fingerprints of the Phase A NVMe namespace, disk GUID and partition GUIDs.
# Disk numbers and controller serial strings are not stable identifiers.
$linuxId = 'd44a2749aceb4325bc234c9b388c364cb1696ae2a36278a7f0d3de72247d862b'
$linuxGpt = 'd991f38c219b04e4e2aed9da0f0ad3dd9e5aa3f311d89cf8bfb5f622e52fd879'
$linuxParts = '6a0680b5e5d68a4c38ad9b30e2298d0d2263e5746bb89e8568913105c36cb6b5'
$windowsId = '74aa1b7bf986e093f543282121d902c66a35d78bd9b8a9dc771b0c0e34eb63a8'
$windowsGpt = '2e4ec0eaff7c45843b0e778a15c043e955c9d0410959f7b629f6a3530995a8f9'

function Get-Fingerprint([string]$Value) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($Value.Trim().ToLowerInvariant())
        return [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','').ToLowerInvariant()
    } finally { $sha.Dispose() }
}

function Assert-Partitions($Disk) {
    $parts = @(Get-Partition -DiskNumber $Disk.Number | Sort-Object PartitionNumber)
    if ($parts.Count -ne 2 -or $parts[0].PartitionNumber -ne 1 -or $parts[1].PartitionNumber -ne 2 -or
        $parts[0].Offset -ne 2097152 -or $parts[0].Size -ne 1073741824 -or
        $parts[1].Offset -ne 1075838976 -or $parts[1].Size -ne 4095729785856 -or
        [guid]$parts[0].GptType -ne [guid]'c12a7328-f81f-11d2-ba4b-00a0c93ec93b' -or
        [guid]$parts[1].GptType -ne [guid]'0fc63daf-8483-4772-8e79-3d69d8477de4') {
        throw 'Unexpected Linux partition layout.'
    }
    foreach ($p in $parts) {
        if ($p.IsBoot -ne $false -or $p.IsSystem -ne $false -or $p.DriveLetter -or
            @($p.AccessPaths | Where-Object { $_ -and $_ -notlike '\\?\Volume{*' }).Count) {
            throw 'A Linux partition is mounted or in use by Windows.'
        }
    }
    $ids = ($parts | ForEach-Object { ([guid]$_.Guid).ToString() }) -join ','
    if ((Get-Fingerprint $ids) -ne $linuxParts) { throw 'Partition GUIDs changed.' }
}

function Get-LinuxDisk {
    $all = @(Get-Disk)
    $target = @($all | Where-Object { (Get-Fingerprint $_.UniqueId) -eq $linuxId })
    $windows = @($all | Where-Object { (Get-Fingerprint $_.UniqueId) -eq $windowsId })
    if ($target.Count -ne 1 -or $windows.Count -ne 1) { throw 'Missing or ambiguous SSD identity.' }
    $d = $target[0]
    $os = $windows[0]
    if ((Get-Fingerprint ([guid]$os.Guid).ToString()) -ne $windowsGpt -or
        !$os.IsBoot -or !$os.IsSystem -or $os.IsOffline -or $d.Number -eq $os.Number) {
        throw 'Cannot verify the separate Windows boot disk.'
    }
    if ((Get-Fingerprint ([guid]$d.Guid).ToString()) -ne $linuxGpt -or
        $d.BusType -ne 'NVMe' -or $d.PartitionStyle -ne 'GPT' -or $d.Size -ne 4096805658624 -or
        $d.FriendlyName.Trim() -ne 'XPG MARS 980 BLADE' -or $null -eq $d.Number -or
        $d.IsBoot -ne $false -or $d.IsSystem -ne $false -or $d.IsReadOnly -ne $false -or
        $null -eq $d.IsOffline -or $d.HealthStatus -ne 'Healthy' -or $d.IsClustered) {
        throw 'Unsafe or changed Linux SSD. Never substitute a drive number.'
    }
    # Offline drives can hide their partitions. Only Setup with the full online
    # layout may create the receipt. Always re-check both SSD identities.
    if (!$d.IsOffline) { Assert-Partitions $d }
    return $d
}

function Get-PowerValues([string]$Subgroup, [string]$Setting) {
    $lines = @(powercfg.exe /qh SCHEME_CURRENT $Subgroup)
    if ($LASTEXITCODE -ne 0) { throw 'Could not query the active power plan.' }
    $values = @()
    $found = $false
    foreach ($line in $lines) {
        if ($line -match [regex]::Escape($Setting)) { $found = $true; continue }
        if (!$found) { continue }
        if ($line -match '[0-9a-f]{8}-[0-9a-f]{4}-') { break }
        if ($line -match '0x([0-9a-f]+)\s*$') { $values += [Convert]::ToUInt32($Matches[1],16) }
    }
    if ($values.Count -lt 2) { throw "Cannot read AC/DC values of $Setting." }
    return $values[-2],$values[-1]
}

function Assert-HostReady {
    if ((Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V).State -ne 'Enabled' -or
        !(Get-CimInstance Win32_ComputerSystem).HypervisorPresent -or
        (Get-VMSwitch -Name 'Default Switch').SwitchType -ne 'Internal') {
        throw 'Require Hyper-V running and an internal Default Switch.'
    }
    if ((Get-ItemPropertyValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled) -ne 0 -or
        (Test-Path -LiteralPath "$env:SystemDrive\hiberfil.sys")) {
        throw 'Disable Windows hibernation and Fast Startup first.'
    }
    $standby = Get-PowerValues SUB_SLEEP '29f6c1db-86da-48c5-9fdb-f2b67b1f44da'
    if ($standby[0] -ne 0 -or $standby[1] -ne 0) {
        throw 'Disable automatic sleep on AC and battery first.'
    }
    if ((Get-PowerValues SUB_BATTERY '637ea02f-bbcb-4015-8e2c-a1c7b9c0b546')[1] -ne 3) {
        throw 'Set critical battery action on DC to Shut down first.'
    }
}

function Get-RegisteredVM {
    $id = [guid](Get-Content -Raw -LiteralPath $receipt).Trim()
    $v = Get-VM -Id $id
    if ($v.Id -ne $id -or $v.Name -ne $name) { throw 'Unexpected VM identity.' }
    return $v
}

function Assert-VMConfig($VM) {
    $nic = @(Get-VMNetworkAdapter -VM $VM)
    if ($VM.Generation -ne 2 -or $VM.ProcessorCount -ne 8 -or $VM.DynamicMemoryEnabled -or
        $VM.MemoryStartup -ne 32GB -or $VM.AutomaticStartAction -ne 'Nothing' -or
        $VM.AutomaticStopAction -ne 'ShutDown' -or $VM.CheckpointType -ne 'Disabled' -or
        $VM.AutomaticCheckpointsEnabled -or @(Get-VMSnapshot -VM $VM).Count -or
        @(Get-VMDvdDrive -VM $VM).Count -or (Get-VMProcessor -VM $VM).ExposeVirtualizationExtensions -or
        (Get-VMFirmware -VM $VM).SecureBoot -ne 'Off' -or $nic.Count -ne 1 -or
        $nic[0].SwitchName -ne 'Default Switch' -or $VM.State -notin 'Off','Running') {
        throw 'VM drift, media, checkpoint, saved state or transition. Do not start or resume.'
    }
}

function Get-Attachment($VM, $Disk) {
    $drives = @(Get-VMHardDiskDrive -VM $VM)
    if (!$drives.Count) { return }
    $drive = $drives[0]
    # Hyper-V fills Path for a physical disk too ("Disk 0 3815.45 GB Bus 0 Lun 0
    # Target 0"). Only a virtual disk file has no DiskNumber.
    if ($drives.Count -ne 1 -or !$Disk.IsOffline -or
        $null -eq $drive.DiskNumber -or $drive.DiskNumber -ne $Disk.Number -or
        $drive.ControllerType -ne 'SCSI' -or $drive.ControllerNumber -ne 0 -or
        $drive.ControllerLocation -ne 0) { throw 'Unexpected attachment. Inspect manually.' }
    return $drive
}

function Assert-Exclusive($Disk, $OwnerId) {
    foreach ($other in @(Get-VM)) {
        if ($other.Id -eq $OwnerId) { continue }
        foreach ($drive in @(Get-VMHardDiskDrive -VM $other)) {
            if ($null -ne $drive.DiskNumber -and $drive.DiskNumber -eq $Disk.Number) {
                throw 'Another VM has the enrolled disk attached.'
            }
        }
    }
}

function Disconnect-WhenOff {
    $v = Get-RegisteredVM
    if ($v.State -ne 'Off') { throw 'Wait for Off. Never force, save or resume this VM.' }
    $drive = Get-Attachment $v (Get-LinuxDisk)
    if ($drive) {
        Remove-VMHardDiskDrive -VMHardDiskDrive $drive
        if (@(Get-VMHardDiskDrive -VM $v).Count) { throw 'Disk did not detach.' }
    }
}

function Invoke-SharedVM {
    if ($Action -eq 'Stop') {
        # A safe shutdown remains available even if Windows power settings drift.
        $v = Get-RegisteredVM
        if ($v.State -eq 'Running') { Stop-VM -VM $v }
        Disconnect-WhenOff
        Write-Output 'Off and detached. The Linux SSD stays offline in Windows.'
        return
    }
    if ($Action -eq 'Address') {
        $v = Get-RegisteredVM
        if ($v.State -ne 'Running') { throw 'Expected a running shared VM.' }
        $ip = @((Get-VMNetworkAdapter -VM $v).IPAddresses | Where-Object { $_ -match '^\d+\.' -and $_ -notmatch '^(169\.254|127)\.' })
        if ($ip.Count -ne 1) { throw 'Wait for KVP or use the IPv4 address on the VM console.' }
        Write-Output "ssh -o HostName=$($ip[0]) nixos-shared"
        return
    }

    Assert-HostReady
    $d = Get-LinuxDisk
    if ($Action -eq 'Setup' -or !(Test-Path -LiteralPath $receipt)) {
        if ((Test-Path -LiteralPath $dir) -or @(Get-VM | Where-Object Name -eq $name).Count) {
            throw 'VM or folder already exists. Never adopt an unknown VM.'
        }
        Assert-Exclusive $d $null
        if ($d.IsOffline) { throw 'Initial verification requires the full online partition inventory.' }
        if ($Action -eq 'Check') { Write-Output 'Host and identities verified. Setup is available.'; return }
        if ($Action -ne 'Setup') { throw 'Run Setup first.' }
        New-Item -ItemType Directory -Path $dir | Out-Null
        $v = New-VM -Name $name -NoVHD -Generation 2 -MemoryStartupBytes 32GB -Path $dir -SwitchName 'Default Switch'
        Set-VM -VM $v -StaticMemory -ProcessorCount 8 -AutomaticStartAction Nothing `
            -AutomaticStopAction ShutDown -CheckpointType Disabled -AutomaticCheckpointsEnabled $false
        Set-VMProcessor -VM $v -ExposeVirtualizationExtensions $false
        Set-VMFirmware -VM $v -EnableSecureBoot Off
        [string]$v.Id | Out-File -LiteralPath $receipt -Encoding ascii -NoClobber
    }
    $v = Get-RegisteredVM
    Assert-VMConfig $v
    Assert-Exclusive $d $v.Id
    $drive = Get-Attachment $v $d
    if ($v.State -eq 'Running' -and !$drive) { throw 'Running without the enrolled disk.' }
    if ($Action -ne 'Start') {
        Write-Output "Verified $name. State = $($v.State), attached = $([bool]$drive), offline = $($d.IsOffline)"
        return
    }
    if ($v.State -ne 'Off') { throw 'Manual start requires Off.' }
    # An orderly Windows shutdown can leave the drive registered on an off VM.
    if ($drive) { Disconnect-WhenOff }
    $d = Get-LinuxDisk
    if (!$d.IsOffline) { Set-Disk -InputObject $d -IsOffline $true }
    $offline = Get-LinuxDisk
    if (!$offline.IsOffline -or $offline.Number -ne $d.Number) { throw 'Taking SSD offline did not verify.' }
    Assert-Exclusive $offline $v.Id
    try {
        Add-VMHardDiskDrive -VM $v -ControllerType SCSI -ControllerNumber 0 -ControllerLocation 0 -DiskNumber $offline.Number
        $v = Get-RegisteredVM
        Assert-VMConfig $v
        $drive = Get-Attachment $v (Get-LinuxDisk)
        if ($v.State -ne 'Off' -or !$drive) { throw 'Attachment did not verify.' }
        Set-VMFirmware -VM $v -FirstBootDevice $drive
        Start-VM -VM $v
    } catch {
        if ((Get-RegisteredVM).State -eq 'Off') { Disconnect-WhenOff }
        throw
    }
}

# Serialize the host operations, including checking, attaching and starting.
$mutex = New-Object Threading.Mutex($false, 'Global\NixOSSharedSSD')
try {
    if (!$mutex.WaitOne(0)) { throw 'Another shared VM operation is in progress.' }
    try { Invoke-SharedVM } finally { $mutex.ReleaseMutex() }
} finally { $mutex.Dispose() }
