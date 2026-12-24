#Requires -Version 5.1
#Requires -RunAsAdministrator
# Only the disposable VHDX. Never accept a disk number, host volume or arbitrary VM.
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position=0)]
    [ValidateSet('Check','Setup','BootISO','FinishInstall','Start','Address','Stop')]
    [string]$Action,
    [string]$Iso,
    [string]$Sha256
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$name = 'NixOS-Trial'
$dir = Join-Path $env:ProgramData 'Microsoft\Windows\Hyper-V\NixOS-Trial'
$path = Join-Path $dir 'Trial.vhdx'
$receipt = Join-Path $dir 'trial.json'

function Assert-HostReady {
    if ((Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V).State -ne 'Enabled' -or
        !(Get-CimInstance Win32_ComputerSystem).HypervisorPresent) {
        throw 'Hyper-V must be enabled and running.'
    }
    $power = Get-ItemPropertyValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled
    if ($power -ne 0 -or (Test-Path -LiteralPath "$env:SystemDrive\hiberfil.sys")) {
        throw 'Check hibernation and Fast Startup. Leave the VM off.'
    }
    if ((Get-VMSwitch -Name 'Default Switch').SwitchType -ne 'Internal') {
        throw 'The internal Hyper-V Default Switch is required.'
    }
    if (@(Get-VMHostSupportedVersion).Count -eq 0) { throw 'Missing Hyper-V management support.' }
}

function Assert-IsoFile([string]$File, [string]$Digest) {
    if ($File -notmatch '^[A-Za-z]:\\.+\.iso$' -or $Digest -notmatch '^[a-fA-F0-9]{64}$' -or
        (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash -ne $Digest) {
        throw 'Supply the absolute ISO path and matching official SHA-256.'
    }
}

function Get-TrialDisk {
    $drives = @(Get-VMHardDiskDrive -VM $vm)
    if ($drives.Count -ne 1 -or $drives[0].Path -ne $path -or
        $drives[0].ControllerType -ne 'SCSI' -or $null -ne $drives[0].DiskNumber) {
        throw 'Expected only the original SCSI VHDX. Rejecting all other disk attachments.'
    }
    $vhd = Get-VHD -Path $path
    if ($vhd.VhdFormat -ne 'VHDX' -or $vhd.VhdType -ne 'Dynamic' -or
        $vhd.Size -ne 128GB -or $vhd.ParentPath -or !$vhd.DiskIdentifier -or
        $vhd.DiskIdentifier -eq [guid]::Empty) {
        throw 'Expected one standalone dynamic 128 GiB trial VHDX.'
    }
    return $vhd
}

if ($Action -in 'Check','Setup','BootISO','Start') { Assert-HostReady }
if ($Action -eq 'Setup' -or !(Test-Path -LiteralPath $receipt)) {
    if ((Test-Path -LiteralPath $dir) -or @(Get-VM | Where-Object Name -eq $name).Count) {
        throw 'VM name or folder already exists. Never adopt or overwrite an existing VM.'
    }
    if ($Action -eq 'Check') { Write-Output 'Host ready for Setup. No trial created.'; return }
    if ($Action -ne 'Setup') { throw 'Run Setup first.' }
    Assert-IsoFile $Iso $Sha256
    if ((Get-PSDrive -Name $dir.Substring(0,1)).Free -lt 140GB) {
        throw 'Reserve 140 GiB on the Windows volume for the trial and its growth.'
    }
    New-Item -ItemType Directory -Path $dir | Out-Null
    $vm = New-VM -Name $name -Generation 2 -MemoryStartupBytes 32GB -Path $dir `
        -NewVHDPath $path -NewVHDSizeBytes 128GB -SwitchName 'Default Switch'
    Set-VM -VM $vm -StaticMemory -ProcessorCount 8 -AutomaticStartAction Nothing `
        -AutomaticStopAction ShutDown -CheckpointType Disabled -AutomaticCheckpointsEnabled $false
    Set-VMProcessor -VM $vm -ExposeVirtualizationExtensions $false
    $dvd = Add-VMDvdDrive -VM $vm -Path $Iso -Passthru
    Set-VMFirmware -VM $vm -EnableSecureBoot Off -FirstBootDevice $dvd
    $disk = Get-TrialDisk
    [pscustomobject]@{
        Id = [string]$vm.Id
        DiskId = [string]$disk.DiskIdentifier
        Iso = $Iso
        Sha256 = $Sha256
    } | ConvertTo-Json | Out-File -LiteralPath $receipt -NoClobber -Encoding utf8
}

$record = Get-Content -LiteralPath $receipt -Raw | ConvertFrom-Json
$vm = Get-VM -Id ([guid]$record.Id)
if ($vm.Name -ne $name -or $vm.Id -ne [guid]$record.Id) { throw 'Unexpected VM identity.' }

# Never block a graceful shutdown on a failed preflight or changed host settings.
if ($Action -eq 'Stop') {
    if ($vm.State -eq 'Running') { Stop-VM -VM $vm }
    if ((Get-VM -Id $vm.Id).State -ne 'Off') { throw 'Guest did not shut down. Inspect VMConnect.' }
    Write-Output 'Trial is off.'
    return
}

if ($vm.Generation -ne 2 -or $vm.ProcessorCount -ne 8 -or $vm.DynamicMemoryEnabled -or
    $vm.MemoryStartup -ne 32GB -or $vm.AutomaticStartAction -ne 'Nothing' -or
    $vm.AutomaticStopAction -ne 'ShutDown' -or $vm.CheckpointType -ne 'Disabled' -or
    $vm.AutomaticCheckpointsEnabled -or @(Get-VMSnapshot -VM $vm).Count -or
    (Get-VMProcessor -VM $vm).ExposeVirtualizationExtensions -or
    (Get-VMFirmware -VM $vm).SecureBoot -ne 'Off') {
    throw 'Trial VM settings have changed. Check the handoff.'
}
$disk = Get-TrialDisk
if ([string]$disk.DiskIdentifier -ne $record.DiskId) { throw 'VHDX identity changed.' }
$adapters = @(Get-VMNetworkAdapter -VM $vm)
if ($adapters.Count -ne 1 -or $adapters[0].SwitchName -ne 'Default Switch') {
    throw 'Expected a single adapter on Default Switch.'
}
$dvds = @(Get-VMDvdDrive -VM $vm)
if ($dvds.Count -ne 1 -or ($dvds[0].Path -and $dvds[0].Path -ne $record.Iso)) {
    throw 'Unexpected DVD configuration.'
}
$mounted = [bool]$dvds[0].Path
if ($vm.State -notin 'Off','Running') { throw 'Refusing saved, paused or transitional state.' }
if ($Action -in 'Check','Setup') {
    Write-Output "Trial verified. State = $($vm.State), installer mounted = $mounted"
    return
}
if ($Action -eq 'Address') {
    if ($vm.State -ne 'Running' -or $mounted) { throw 'Start the installed trial first.' }
    $ips = @($adapters[0].IPAddresses | Where-Object { $_ -match '^\d+\.' -and $_ -notmatch '^(169\.254|127)\.' })
    if ($ips.Count -ne 1) { throw 'Check the IPv4 address in VMConnect. KVP may still be starting.' }
    Write-Output "ssh -o HostName=$($ips[0]) nixos-trial"
    return
}
if ($vm.State -ne 'Off' -or $disk.Attached) { throw 'Expected an off VM and an unattached VHDX.' }
switch ($Action) {
    'BootISO' {
        if (!$mounted) { throw 'Installation media already removed.' }
        Assert-IsoFile $record.Iso $record.Sha256
        Start-VM -VM $vm
    }
    'FinishInstall' {
        if (!$mounted) { throw 'DVD already empty.' }
        Set-VMFirmware -VM $vm -FirstBootDevice (Get-VMHardDiskDrive -VM $vm)
        Set-VMDvdDrive -VMDvdDrive $dvds[0] -Path $null
    }
    'Start' {
        if ($mounted) { throw 'Complete installation and FinishInstall first.' }
        Start-VM -VM $vm
    }
}
