<#
.SYNOPSIS
    Creates 1-click Desktop shortcuts for MirrorPhone.ps1 and MonitorPhone.ps1,
    and optionally installs scrcpy via winget if not already installed.

.PARAMETER InstallScrcpy
    Automatically install Genymobile.scrcpy via winget if scrcpy.exe is missing.

.PARAMETER PhoneHotspot
    Include `-PhoneHotspot` in the Mirror Phone shortcut so offline phone-tethered hotspots also connect.

.PARAMETER KeepScreenOn
    Include `-KeepScreenOn` in the Mirror Phone shortcut instead of blanking the phone screen by default.
#>
param(
    [switch]$InstallScrcpy,
    [switch]$PhoneHotspot,
    [switch]$KeepScreenOn
)

$ErrorActionPreference = 'Stop'

function Test-ScrcpyInstalled {
    if (Get-Command 'scrcpy.exe' -ErrorAction SilentlyContinue) { return $true }
    $wingetRoot = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    if (Test-Path $wingetRoot) {
        $found = Get-ChildItem -Path $wingetRoot -Directory -Filter 'Genymobile.scrcpy*' -ErrorAction SilentlyContinue |
            ForEach-Object { Get-ChildItem -Path $_.FullName -Filter 'scrcpy.exe' -Recurse -ErrorAction SilentlyContinue } |
            Select-Object -First 1
        if ($found) { return $true }
    }
    return $false
}

if (-not (Test-ScrcpyInstalled)) {
    $winget = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
    if ($winget) {
        $doInstall = $InstallScrcpy
        if (-not $doInstall) {
            $answer = Read-Host "scrcpy is not installed. Install Genymobile.scrcpy via winget now? (Y/n)"
            $doInstall = ($answer -eq '' -or $answer -match '^[Yy]')
        }
        if ($doInstall) {
            Write-Host "[*] Installing Genymobile.scrcpy via winget..." -ForegroundColor Cyan
            winget install --id Genymobile.scrcpy --exact --accept-package-agreements --accept-source-agreements
        }
    } else {
        Write-Warning "winget.exe not found. Please install scrcpy manually from https://github.com/Genymobile/scrcpy/releases"
    }
}

$desktop = [Environment]::GetFolderPath('Desktop')
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$mirrorScript = Join-Path $PSScriptRoot 'MirrorPhone.ps1'
$monitorScript = Join-Path $PSScriptRoot 'MonitorPhone.ps1'

if (-not (Test-Path $mirrorScript)) { throw "Missing $mirrorScript" }
if (-not (Test-Path $monitorScript)) { throw "Missing $monitorScript" }

$mirrorArgs = "-NoProfile -ExecutionPolicy Bypass -File `"$mirrorScript`""
if ($PhoneHotspot) { $mirrorArgs += ' -PhoneHotspot' }
if ($KeepScreenOn) { $mirrorArgs += ' -KeepScreenOn' }

$wsh = New-Object -ComObject WScript.Shell

$mirrorShortcutPath = Join-Path $desktop 'Mirror Phone.lnk'
$s1 = $wsh.CreateShortcut($mirrorShortcutPath)
$s1.TargetPath = $psExe
$s1.Arguments = $mirrorArgs
$s1.WorkingDirectory = $PSScriptRoot
$s1.IconLocation = "$env:SystemRoot\System32\imageres.dll,109"
$s1.Description = '1-Click Wireless & USB Android Mirroring (scrcpy)'
$s1.Save()

$monitorShortcutPath = Join-Path $desktop 'Phone Live Stats.lnk'
$s2 = $wsh.CreateShortcut($monitorShortcutPath)
$s2.TargetPath = $psExe
$s2.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$monitorScript`""
$s2.WorkingDirectory = $PSScriptRoot
$s2.IconLocation = "$env:SystemRoot\System32\shell32.dll,21"
$s2.Description = 'Live Android CPU, RAM, Storage & Battery Monitor'
$s2.Save()

$toggleShortcutPath = Join-Path $desktop 'Toggle Phone Audio.lnk'
$s3 = $wsh.CreateShortcut($toggleShortcutPath)
$s3.TargetPath = $psExe
$s3.Arguments = "$mirrorArgs -ToggleAudio"
$s3.WorkingDirectory = $PSScriptRoot
$s3.IconLocation = "$env:SystemRoot\System32\shell32.dll,168"
$s3.Description = '1-Click Toggle Phone Audio Between Laptop & Mobile'
$s3.Save()

Write-Host "[+] Created Desktop shortcuts:" -ForegroundColor Green
Write-Host "    - $mirrorShortcutPath"
Write-Host "    - $toggleShortcutPath"
Write-Host "    - $monitorShortcutPath"
