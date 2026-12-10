<#
.SYNOPSIS
    Live CPU, RAM, Storage, and Battery Monitor for any connected Android device (USB or Wireless).

.PARAMETER Serial
    Optional ADB target/serial (e.g. `192.168.137.80:5555` or USB serial). Auto-selects the first connected device if omitted.

.PARAMETER IntervalSeconds
    Refresh interval in seconds (default: 2).
#>
param(
    [string]$Serial = '',
    [int]$IntervalSeconds = 2
)

$ErrorActionPreference = 'Continue'

function Find-Adb {
    $cmd = Get-Command 'adb.exe' -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }

    $wingetRoot = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    if (Test-Path $wingetRoot) {
        $found = Get-ChildItem -Path $wingetRoot -Directory -Filter 'Genymobile.scrcpy*' -ErrorAction SilentlyContinue |
            ForEach-Object { Get-ChildItem -Path $_.FullName -Filter 'adb.exe' -Recurse -ErrorAction SilentlyContinue } |
            Sort-Object FullName -Descending | Select-Object -First 1
        if ($found) { return $found.FullName }
    }
    return $null
}

function Get-ConnectedTarget {
    param([string]$AdbPath, [string]$PreferredSerial)
    $lines = & $AdbPath devices 2>$null
    $targets = @()
    foreach ($line in $lines) {
        if ($line.Trim() -match '^(\S+)\s+device$') {
            $targets += $Matches[1]
        }
    }
    if ($PreferredSerial) {
        if ($targets -contains $PreferredSerial) { return $PreferredSerial }
        return $null
    }
    return ($targets | Select-Object -First 1)
}

$adb = Find-Adb
if (-not $adb) {
    Write-Host "[!] adb.exe not found. Install scrcpy first: winget install --id Genymobile.scrcpy --exact" -ForegroundColor Red
    pause
    exit 1
}

& $adb start-server 2>$null | Out-Null

$target = Get-ConnectedTarget -AdbPath $adb -PreferredSerial $Serial
if (-not $target) {
    Write-Host "[!] No authorized Android device connected via USB or wireless ADB." -ForegroundColor Yellow
    Write-Host "    Launch Mirror Phone first or connect your device via USB." -ForegroundColor Gray
    pause
    exit 1
}

$model = (& $adb -s $target shell getprop ro.product.model 2>$null | Out-String).Trim()
if (-not $model) { $model = $target }

Write-Host "Starting live monitor for $model ($target)... Press Ctrl+C to exit." -ForegroundColor Cyan

while ($true) {
    $cmd = @'
echo "=== BATTERY ==="
dumpsys battery | grep -E "level:|temperature:|status:|USB powered:|AC powered:"
echo "=== RAM ==="
free -h
echo "=== STORAGE (/data) ==="
df -h /data
echo "=== CPU & TOP PROCESSES ==="
top -b -n 1 | head -n 15
'@ -replace "`r`n", "`n"

    $output = & $adb -s $target shell $cmd 2>&1
    $ok = ($LASTEXITCODE -eq 0)

    Clear-Host
    Write-Host "============================================================" -ForegroundColor DarkCyan
    Write-Host " Live Phone Monitor: $model [$target]  |  $(Get-Date -Format 'HH:mm:ss')  (Ctrl+C to quit)" -ForegroundColor Cyan
    Write-Host "============================================================" -ForegroundColor DarkCyan

    if ($ok) {
        $output
    } else {
        Write-Host "[!] Lost connection to $target. Waiting to reconnect..." -ForegroundColor Yellow
        $retry = Get-ConnectedTarget -AdbPath $adb -PreferredSerial $Serial
        if ($retry) { $target = $retry }
    }

    Start-Sleep -Seconds $IntervalSeconds
}
