# Run on NixOS with the local, private Phase A JSON. Never upload the report.
# No real Hyper-V/Storage cmdlets are available. Only the mock changes state.
param([Parameter(Mandatory)][string]$Inventory)
$ErrorActionPreference = 'Stop'
if (!$IsLinux) { throw 'Run only under Linux pwsh.' }
$env:ProgramData = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$env:SystemDrive = $env:ProgramData
$src = Get-Content -Raw -LiteralPath "$PSScriptRoot/../hyperv/Shared.ps1"
$run = [scriptblock]::Create($src.Replace('#Requires -RunAsAdministrator',''))
$testData = (Get-Content -LiteralPath $Inventory -Raw | ConvertFrom-Json).Disks
$script:disks = @($testData | ForEach-Object {
    [pscustomobject]@{
        Number=$_.Number; FriendlyName=$_.Model; BusType=$_.Bus; Size=$_.Bytes
        PartitionStyle=$_.Style; Guid=$_.Guid; UniqueId=$_.UniqueId
        IsBoot=$_.IsBoot; IsSystem=$_.IsSystem; IsOffline=$_.IsOffline; IsReadOnly=$_.IsReadOnly
        HealthStatus='Healthy'; IsClustered=$false; Parts=$_.Partitions
    }
})
$script:osDisk = $script:disks | Where-Object IsBoot
$script:linux = $script:disks | Where-Object { !$_.IsBoot -and $_.Parts.Count -eq 2 }
foreach ($p in $script:linux.Parts) {
    $p | Add-Member DriveLetter ([char]0)
    $p | Add-Member AccessPaths @()
}

$script:registered = $null
$script:foreign = $null
$script:attached = $null
$script:hib = 0
$script:sleepAC = 0
$script:sleepDC = 0
$script:battery = 3
$script:crash = $false
$script:stuck = $false
$script:changeOnOffline = $false
$script:events = @()
function Get-WindowsOptionalFeature { @{State='Enabled'} }
function Get-CimInstance { @{HypervisorPresent=$true} }
function Get-ItemPropertyValue { $script:hib }
function Get-VMSwitch { @{SwitchType='Internal'} }
function powercfg.exe {
    if ($args[0] -ne '/qh') { throw 'Unexpected power change' }
    $global:LASTEXITCODE = 0
    'Subgroup: 11111111-1111-1111-1111-111111111111'
    if ($args[2] -eq 'SUB_SLEEP') {
        'Setting: 29f6c1db-86da-48c5-9fdb-f2b67b1f44da'
        'Maximum: 0xffffffff'
        'AC: 0x{0:x8}' -f $script:sleepAC
        'DC: 0x{0:x8}' -f $script:sleepDC
    } else {
        'Setting: 637ea02f-bbcb-4015-8e2c-a1c7b9c0b546'
        'AC: 0x00000002'
        'DC: 0x{0:x8}' -f $script:battery
    }
    'Setting: 22222222-2222-2222-2222-222222222222'
    'Other: 0x00000005'
}
function Get-Disk { $script:disks }
function Get-Partition {
    param($DiskNumber)
    if ($DiskNumber -ne $script:linux.Number -or $script:linux.IsOffline) { throw 'Wrong partition query.' }
    $script:linux.Parts
}
function Set-Disk {
    param($InputObject,$IsOffline)
    if (!$IsOffline -or $InputObject -ne $script:linux -or $InputObject.IsBoot) { throw 'Wrong offline operation' }
    $script:events += 'offline'
    $InputObject.IsOffline = $true
    if ($script:changeOnOffline) { $InputObject.Guid = [guid]::NewGuid() }
}
function Get-VM { param($Id) if ($script:registered) { $script:registered }; if (!$Id -and $script:foreign) { $script:foreign } }
function New-VM {
    param($Name,[switch]$NoVHD,$Generation,$MemoryStartupBytes,$Path,$SwitchName)
    if (!$NoVHD -or $SwitchName -ne 'Default Switch') { throw 'Expected an empty VM' }
    $script:registered = [pscustomobject]@{
        Id=[guid]::NewGuid(); Name=$Name; Generation=$Generation; MemoryStartup=$MemoryStartupBytes
        DynamicMemoryEnabled=$true; State='Off'; ProcessorCount=0; AutomaticStartAction=''
        AutomaticStopAction=''; CheckpointType=''; AutomaticCheckpointsEnabled=$true
    }
    $script:registered
}
function Set-VM {
    param($VM,[switch]$StaticMemory,$ProcessorCount,$AutomaticStartAction,$AutomaticStopAction,$CheckpointType,$AutomaticCheckpointsEnabled)
    $VM.DynamicMemoryEnabled = !$StaticMemory
    foreach ($p in 'ProcessorCount','AutomaticStartAction','AutomaticStopAction','CheckpointType','AutomaticCheckpointsEnabled') { $VM.$p = $PSBoundParameters[$p] }
}
function Set-VMProcessor { param($VM,$ExposeVirtualizationExtensions) $script:nested = $ExposeVirtualizationExtensions }
function Get-VMProcessor { @{ExposeVirtualizationExtensions=$script:nested} }
function Set-VMFirmware { param($VM,$EnableSecureBoot,$FirstBootDevice) if ($EnableSecureBoot) { $script:secure = $EnableSecureBoot } }
function Get-VMFirmware { @{SecureBoot=$script:secure} }
function Get-VMNetworkAdapter { @{SwitchName='Default Switch'; IPAddresses=@('172.18.1.23')} }
function Get-VMSnapshot {}
function Get-VMDvdDrive {}
# Real Hyper-V describes a physical disk in Path. A virtual disk file has no DiskNumber.
function Get-PhysicalPath($Number) { "Disk $Number 3815.45 GB Bus 0 Lun 0 Target 0" }
function Get-VMHardDiskDrive {
    param($VM)
    if ($VM -eq $script:foreign) { @{Path=(Get-PhysicalPath $script:linux.Number); DiskNumber=$script:linux.Number} }
    elseif ($script:attached) { $script:attached }
}
function Add-VMHardDiskDrive {
    param($VM,$ControllerType,$ControllerNumber,$ControllerLocation,$DiskNumber)
    if ($script:attached -or !$script:linux.IsOffline -or $DiskNumber -ne $script:linux.Number) { throw 'Unsafe attach' }
    $script:events += 'attach'
    $script:attached = [pscustomobject]@{Path=(Get-PhysicalPath $DiskNumber);DiskNumber=$DiskNumber;ControllerType=$ControllerType;ControllerNumber=$ControllerNumber;ControllerLocation=$ControllerLocation}
}
function Remove-VMHardDiskDrive {
    param($VMHardDiskDrive)
    if ($VMHardDiskDrive -ne $script:attached -or $script:registered.State -ne 'Off') { throw 'Unsafe detach' }
    $script:events += 'detach'
    $script:attached = $null
}
function Start-VM {
    if (!$script:attached) { throw 'Started empty' }
    if ($script:crash) { throw 'Simulated start failure' }
    $script:events += 'start'
    $script:registered.State = 'Running'
}
function Stop-VM {
    if ($args -match 'Force|TurnOff|Save') { throw 'Unsafe shutdown' }
    $script:events += 'stop'
    if (!$script:stuck) { $script:registered.State = 'Off' }
}
function Deny($Action,$Expected) {
    try { & $run $Action } catch {
        if ($_.Exception.Message -like "*$Expected*") { return }
        throw
    }
    throw "Unexpected success for $Action"
}
function Expect-Events($Expected) {
    if (($script:events -join ',') -ne $Expected) { throw "Wrong lifecycle: $script:events" }
    $script:events = @()
}
& $run Check
& $run Setup
Deny Setup 'already exists'
$script:hib = 1
Deny Check 'hibernation'
Deny Start 'hibernation'
$script:hib = 0
$script:sleepAC = 900
Deny Start 'sleep'
$script:sleepAC = 0
$script:sleepDC = 120
Deny Start 'sleep'
$script:sleepDC = 0
$script:battery = 2
Deny Start 'critical battery'
$script:battery = 3
$script:linux.IsBoot = $true
Deny Start 'unsafe'
$script:linux.IsBoot = $false
$originalId = $script:linux.UniqueId
$script:linux.UniqueId = $script:osDisk.UniqueId
Deny Start 'ambiguous'
$script:linux.UniqueId = $originalId
$script:osDisk.IsSystem = $false
Deny Start 'Windows boot disk'
$script:osDisk.IsSystem = $true
$script:linux.Parts[1].DriveLetter = 'F'
Deny Start 'mounted'
$script:linux.Parts[1].DriveLetter = [char]0
$part = $script:linux.Parts[1].Guid
$script:linux.Parts[1].Guid = [guid]::NewGuid()
Deny Start 'partition GUIDs'
$script:linux.Parts[1].Guid = $part
$script:registered.State = 'Saved'
Deny Start 'VM drift'
$script:registered.State = 'Off'
$script:registered.AutomaticStopAction = 'Save'
Deny Start 'VM drift'
$script:registered.AutomaticStopAction = 'ShutDown'
$script:foreign = [pscustomobject]@{Id=[guid]::NewGuid();Name='Other'}
Deny Start 'another VM'
$script:foreign = $null
Expect-Events ''
$guid = $script:linux.Guid
$script:changeOnOffline = $true
Deny Start 'unsafe'
Expect-Events 'offline'
$script:linux.Guid = $guid
$script:changeOnOffline = $false
$script:linux.IsOffline = $false
$script:linux.Number = 9
& $run Start
Expect-Events 'offline,attach,start'
if ((& $run Address) -ne 'ssh -o HostName=172.18.1.23 nixos-shared') { throw 'Wrong SSH alias' }
Deny Start 'requires Off'
$script:stuck = $true
Deny Stop 'wait for Off'
Expect-Events 'stop'
$script:stuck = $false
$script:hib = 1
& $run Stop
Expect-Events 'stop,detach'
$script:hib = 0
$script:crash = $true
Deny Start 'simulated'
Expect-Events 'attach,detach'
$script:crash = $false
& $run Start
$script:registered.State = 'Off'
$script:attached.DiskNumber = $script:osDisk.Number
Deny Start 'unexpected attachment'
$script:attached.DiskNumber = $null
$script:attached.Path = 'C:\unknown.vhdx'
Deny Start 'unexpected attachment'
$script:attached.Path = Get-PhysicalPath 9
$script:attached.DiskNumber = 9
& $run Start
& $run Stop
Expect-Events 'attach,start,detach,attach,start,stop,detach'
if (!$script:linux.IsOffline -or $script:osDisk.IsOffline) { throw 'Wrong final disk states' }
Write-Output 'Shared SSD helper passed the private Phase A fixture and failure tests.'
