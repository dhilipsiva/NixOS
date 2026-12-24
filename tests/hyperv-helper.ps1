# Offline unit tests. Run under Linux pwsh, never with a Hyper-V module loaded.
param([string]$Helper = "$PSScriptRoot/../hyperv/Trial.ps1")
$ErrorActionPreference = 'Stop'
if (!$IsLinux) { throw 'Use Linux for these mocked tests.' }
$source = Get-Content -Raw -LiteralPath $Helper
$ast = [scriptblock]::Create($source).Ast
$calls = $ast.FindAll({param($n) $n -is [System.Management.Automation.Language.CommandAst]}, $true)
foreach ($call in $calls) {
    if ($call.GetCommandName() -match '^(Set-Disk|Get-Disk|Add-VMHardDiskDrive|Remove-|Initialize-|Mount-|Clear-|Save-VM)' -or
        $call.Extent.Text -match '-TurnOff|-Force|-Save\b|-DiskNumber') { throw "Prohibited operation $call" }
}
$helperBlock = [scriptblock]::Create($source.Replace('#Requires -RunAsAdministrator', ''))
$env:ProgramData = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$env:SystemDrive = $env:ProgramData
$script:hib = 0
$script:starts = 0
$script:vmObject = $null
$script:drive = $null
$script:media = $null
$script:hash = 'b' * 64
$script:snapshots = @()
$script:meta = [pscustomobject]@{
    VhdFormat='VHDX'; VhdType='Dynamic'; Size=128GB; ParentPath=$null
    DiskIdentifier=[guid]::NewGuid(); Attached=$false
}
function Get-WindowsOptionalFeature { @{State='Enabled'} }
function Get-CimInstance { @{HypervisorPresent=$true} }
function Get-ItemPropertyValue { $script:hib }
function Get-VMSwitch { @{SwitchType='Internal'} }
function Get-VMHostSupportedVersion { '12.0' }
function Get-PSDrive { @{Free=300GB} }
function Get-FileHash { @{Hash=$script:hash} }
function Get-VM { if ($script:vmObject) { $script:vmObject } }
function New-VM {
    param($Name,$Generation,$MemoryStartupBytes,$Path,$NewVHDPath,$NewVHDSizeBytes,$SwitchName)
    if ($NewVHDSizeBytes -ne 128GB -or $SwitchName -ne 'Default Switch') { throw 'Creation settings' }
    $script:drive = [pscustomobject]@{Path=$NewVHDPath; ControllerType='SCSI'; DiskNumber=$null}
    $script:vmObject = [pscustomobject]@{
        Name=$Name; Id=[guid]::NewGuid(); State='Off'; Generation=$Generation
        MemoryStartup=$MemoryStartupBytes; ProcessorCount=0; DynamicMemoryEnabled=$true
        AutomaticStartAction=''; AutomaticStopAction=''; CheckpointType=''; AutomaticCheckpointsEnabled=$true
    }
    $script:vmObject
}
function Set-VM {
    param($VM,[switch]$StaticMemory,$ProcessorCount,$AutomaticStartAction,$AutomaticStopAction,$CheckpointType,$AutomaticCheckpointsEnabled)
    $VM.DynamicMemoryEnabled = !$StaticMemory
    foreach ($prop in 'ProcessorCount','AutomaticStartAction','AutomaticStopAction','CheckpointType','AutomaticCheckpointsEnabled') {
        $VM.$prop = $PSBoundParameters[$prop]
    }
}
function Set-VMProcessor { param($VM,$ExposeVirtualizationExtensions) $script:nested = $ExposeVirtualizationExtensions }
function Get-VMProcessor { @{ExposeVirtualizationExtensions=$script:nested} }
function Set-VMFirmware { param($VM,$EnableSecureBoot,$FirstBootDevice) if ($EnableSecureBoot) { $script:secure = $EnableSecureBoot } }
function Get-VMFirmware { @{SecureBoot=$script:secure} }
function Add-VMDvdDrive { param($VM,$Path,[switch]$Passthru) $script:media = [pscustomobject]@{Path=$Path}; $script:media }
function Get-VMDvdDrive { $script:media }
function Set-VMDvdDrive { param($VMDvdDrive,$Path) $VMDvdDrive.Path = $Path }
function Get-VMHardDiskDrive { $script:drive }
function Get-VHD { $script:meta }
function Get-VMSnapshot { $script:snapshots }
function Get-VMNetworkAdapter { @{SwitchName='Default Switch'; IPAddresses=@('fe80::1','172.20.5.7')} }
function Start-VM { param($VM) $script:starts++; $VM.State = 'Running' }
function Stop-VM { param($VM) $VM.State = 'Off' }
function Deny([string]$action, [string]$expected) {
    try { & $helperBlock $action } catch {
        if ($_.Exception.Message -like "*$expected*") { return }
        throw
    }
    throw "Unexpected success for $action"
}

& $helperBlock Check
Deny Setup 'ISO path'
& $helperBlock Setup -Iso 'C:\Downloads\trial.iso' -Sha256 $script:hash
Deny Setup 'already exists'
Deny Start 'FinishInstall'
$script:hash = 'a' * 64
Deny BootISO 'ISO path'
$script:hash = 'b' * 64
& $helperBlock BootISO
$script:hib = 1
& $helperBlock Stop
& $helperBlock FinishInstall
Deny Start 'hibernation'
$script:hib = 0
$original = $script:drive
$script:drive = @($original, $original)
Deny Start 'disk attachments'
$script:drive = $original
$originalPath = $script:drive.Path
$script:drive.Path = 'C:\different.vhdx'
Deny Start 'disk attachments'
$script:drive.Path = $originalPath
$script:drive.DiskNumber = 0
Deny Start 'disk attachments'
$script:drive.DiskNumber = $null
$script:meta.ParentPath = 'base.vhdx'
Deny Start 'standalone'
$script:meta.ParentPath = $null
$originalId = $script:meta.DiskIdentifier
$script:meta.DiskIdentifier = [guid]::NewGuid()
Deny Start 'identity changed'
$script:meta.DiskIdentifier = $originalId
$script:meta.Attached = $true
Deny Start 'unattached VHDX'
$script:meta.Attached = $false
$originalVm = $script:vmObject.Id
$script:vmObject.Id = [guid]::NewGuid()
Deny Start 'identity'
$script:vmObject.Id = $originalVm
$script:vmObject.State = 'Saved'
Deny Start 'saved'
$script:vmObject.State = 'Off'
$script:snapshots = @('unexpected')
Deny Start 'settings'
$script:snapshots = @()
$script:vmObject.ProcessorCount = 12
Deny Start 'settings'
$script:vmObject.ProcessorCount = 8
& $helperBlock Start
Deny Start 'off VM'
if ((& $helperBlock Address) -ne 'ssh -o HostName=172.20.5.7 nixos-trial') { throw 'SSH alias' }
& $helperBlock Stop
if ($script:starts -ne 2 -or $script:vmObject.State -ne 'Off') { throw 'Unexpected VM transition' }
Write-Output 'Trial helper tests passed.'
