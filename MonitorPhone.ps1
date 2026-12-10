<#
.SYNOPSIS
    Live CPU, RAM, Storage, and Battery Monitor for any connected Android device (USB or Wireless).

.PARAMETER Serial
    Optional ADB target/serial (e.g. `192.168.137.80:5555` or USB serial). Auto-selects the first connected device if omitted.

.PARAMETER IntervalSeconds
    Refresh interval in seconds (default: 2).

.PARAMETER Once
    Print one snapshot and exit (useful for checks or scripts).
#>
param(
    [string]$Serial = '',
    [int]$IntervalSeconds = 2,
    [switch]$Once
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

function Test-TcpPort {
    param([string]$Ip, [int]$Port = 5555, [int]$TimeoutMs = 400)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect($Ip, $Port, $null, $null)
        $ok = $async.AsyncWaitHandle.WaitOne($TimeoutMs, $false)
        if ($ok) {
            $client.EndConnect($async)
            return $true
        }
        return $false
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

function Get-CachedHotspotEndpoint {
    $stateFile = Join-Path $env:LOCALAPPDATA 'scrcpy-launcher\state.json'
    if (Test-Path $stateFile) {
        try {
            $st = Get-Content -Path $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($st.LastIp -and $st.LastIp -like '192.168.137.*') {
                return "$($st.LastIp):5555"
            }
        } catch {}
    }
    return $null
}

function Get-ConnectedTarget {
    param(
        [string]$AdbPath,
        [string]$PreferredSerial,
        [string]$LastEndpoint = ''
    )

    $lines = & $AdbPath devices 2>$null
    $targets = @()
    foreach ($line in $lines) {
        $trimmed = $line.Trim()
        if ($trimmed -match '^(\S+)\s+offline$') {
            if ($Matches[1] -match '^\d+\.\d+\.\d+\.\d+:\d+$') {
                & $AdbPath disconnect $Matches[1] 2>$null | Out-Null
            }
        } elseif ($trimmed -match '^(\S+)\s+device$') {
            $targets += $Matches[1]
        }
    }

    if ($PreferredSerial) {
        if ($targets -contains $PreferredSerial) { return $PreferredSerial }
    } elseif ($targets.Count -gt 0) {
        return ($targets | Select-Object -First 1)
    }

    # Auto-reconnect wireless ADB if it dropped or hasn't been connected yet
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($ep in @($PreferredSerial, $LastEndpoint, (Get-CachedHotspotEndpoint))) {
        if ($ep -and $ep -match '^(\d+\.\d+\.\d+\.\d+):(\d+)$' -and -not $candidates.Contains($ep)) {
            $candidates.Add($ep)
        }
    }

    foreach ($ep in $candidates) {
        if ($ep -match '^(\d+\.\d+\.\d+\.\d+):(\d+)$') {
            if (Test-TcpPort -Ip $Matches[1] -Port ([int]$Matches[2]) -TimeoutMs 400) {
                & $AdbPath disconnect $ep 2>$null | Out-Null
                & $AdbPath connect $ep 2>$null | Out-Null
                Start-Sleep -Milliseconds 300
                $recheck = & $AdbPath devices 2>$null
                foreach ($line in $recheck) {
                    if ($line.Trim() -match '^(\S+)\s+device$' -and $Matches[1] -eq $ep) {
                        return $ep
                    }
                }
            }
        }
    }

    return $null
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
    $cmd = "echo '=== BATTERY ==='; dumpsys battery | grep -E 'level:|temperature:|status:|USB powered:|AC powered:'; echo '=== RAM ==='; free -h; echo '=== STORAGE (/data) ==='; df -h /data; echo '=== CPU & TOP PROCESSES ==='; top -b -n 1 | head -n 15"

    $output = & $adb -s $target shell $cmd 2>&1
    $ok = ($LASTEXITCODE -eq 0)

    Clear-Host
    Write-Host "============================================================" -ForegroundColor DarkCyan
    Write-Host " Live Phone Monitor: $model [$target]  |  $(Get-Date -Format 'HH:mm:ss')  (Ctrl+C to quit)" -ForegroundColor Cyan
    Write-Host "============================================================" -ForegroundColor DarkCyan

    if ($ok) {
        $output
    } else {
        Write-Host "[!] Lost connection to $target. Attempting to reconnect..." -ForegroundColor Yellow
        $retry = Get-ConnectedTarget -AdbPath $adb -PreferredSerial $Serial -LastEndpoint $target
        if ($retry) {
            $target = $retry
            $newModel = (& $adb -s $target shell getprop ro.product.model 2>$null | Out-String).Trim()
            if ($newModel) { $model = $newModel }
            Write-Host "[+] Reconnected to $model [$target]!" -ForegroundColor Green
        }
    }

    if ($Once) { break }
    Start-Sleep -Seconds $IntervalSeconds
}
