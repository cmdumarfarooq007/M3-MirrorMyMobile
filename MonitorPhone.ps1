<#
.SYNOPSIS
    Task-Manager-Style Tabular Live Monitor for any Android device (CPU, RAM, Swap, Storage, Network Speed, Battery & Top Processes).

.PARAMETER Serial
    Optional ADB target/serial (e.g. `192.168.137.80:5555` or USB serial). Auto-selects the first connected device if omitted.

.PARAMETER IntervalSeconds
    Refresh interval in seconds (default: 2).

.PARAMETER TopCount
    Number of top processes to display (default: 10).

.PARAMETER Once
    Take a baseline + live sample and print one full dashboard snapshot, then exit.
#>
param(
    [string]$Serial = '',
    [int]$IntervalSeconds = 2,
    [int]$TopCount = 10,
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

function Format-Bytes {
    param([double]$Bytes)
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N1} KB' -f ($Bytes / 1KB)) }
    return ('{0:N0} B' -f $Bytes)
}

function Format-Rate {
    param([double]$BytesPerSec)
    if ($BytesPerSec -lt 0) { $BytesPerSec = 0 }
    if ($BytesPerSec -ge 1MB) { return ('{0:N2} MB/s' -f ($BytesPerSec / 1MB)) }
    if ($BytesPerSec -ge 1KB) { return ('{0:N1} KB/s' -f ($BytesPerSec / 1KB)) }
    return ('{0:N0} B/s' -f $BytesPerSec)
}

function Format-Bar {
    param([double]$Percent, [int]$Width = 10)
    if ($Percent -lt 0) { $Percent = 0 }
    if ($Percent -gt 100) { $Percent = 100 }
    $filled = [int][Math]::Round(($Percent / 100.0) * $Width)
    $empty = $Width - $filled
    return ('[' + ('#' * $filled) + ('.' * $empty) + '] ' + ('{0,5:N1}%' -f $Percent))
}

function Fit-Text {
    param([string]$Text, [int]$Width)
    if ($null -eq $Text) { $Text = '' }
    if ($Text.Length -gt $Width) {
        if ($Width -gt 3) { return $Text.Substring(0, $Width - 3) + '...' }
        return $Text.Substring(0, $Width)
    }
    return $Text.PadRight($Width)
}

function New-TableRow {
    param([string[]]$Cells, [int[]]$Widths, [string[]]$Align = @())
    $parts = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt $Widths.Count; $i++) {
        $val = if ($i -lt $Cells.Count -and $null -ne $Cells[$i]) { $Cells[$i] } else { '' }
        $w = $Widths[$i]
        if ($val.Length -gt $w) {
            $val = if ($w -gt 3) { $val.Substring(0, $w - 3) + '...' } else { $val.Substring(0, $w) }
        }
        $a = if ($i -lt $Align.Count) { $Align[$i] } else { 'L' }
        if ($a -eq 'R') { $parts.Add(' ' + $val.PadLeft($w) + ' ') }
        else { $parts.Add(' ' + $val.PadRight($w) + ' ') }
    }
    return '|' + ($parts -join '|') + '|'
}

function New-TableBorder {
    param([int[]]$Widths)
    $segs = foreach ($w in $Widths) { '-' * ($w + 2) }
    return '+' + ($segs -join '+') + '+'
}

function Get-RawSnapshot {
    param([string]$AdbPath, [string]$Target)
    $cmd = "echo '@@STAT@@'; grep -E '^cpu[0-9]* ' /proc/stat; echo '@@FREQ@@'; cat /sys/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq 2>/dev/null; echo '@@MEM@@'; grep -E '^(MemTotal|MemFree|MemAvailable|Buffers|Cached|SwapTotal|SwapFree):' /proc/meminfo; echo '@@NET@@'; cat /proc/net/dev; echo '@@IP@@'; ip -f inet addr show wlan0 2>/dev/null | grep 'inet '; echo '@@DF@@'; df -k /data; echo '@@BAT@@'; dumpsys battery | grep -E 'level:|temperature:|status:|AC powered:|USB powered:'; echo '@@TOP@@'; top -b -n 1 | head -n 30"
    $raw = & $AdbPath -s $Target shell $cmd 2>&1
    if ($LASTEXITCODE -ne 0) { return $null }
    return ($raw -join "`n")
}

function Parse-Snapshot {
    param([string]$RawText)

    $sections = @{}
    $currentKey = ''
    foreach ($line in ($RawText -split "`r?`n")) {
        if ($line -match '^@@([A-Z]+)@@$') {
            $currentKey = $Matches[1]
            $sections[$currentKey] = New-Object System.Collections.Generic.List[string]
        } elseif ($currentKey) {
            $sections[$currentKey].Add($line)
        }
    }

    # --- CPU (/proc/stat + cpufreq) ---
    $cpuTotal = 0.0; $cpuIdle = 0.0; $cpuUser = 0.0; $cpuSys = 0.0; $cores = 0
    if ($sections.ContainsKey('STAT')) {
        foreach ($l in $sections['STAT']) {
            if ($l -match '^cpu\s+(.+)$') {
                $nums = @($Matches[1].Trim() -split '\s+' | ForEach-Object { [double]$_ })
                if ($nums.Count -ge 4) {
                    $user = $nums[0] + $nums[1]
                    $sys  = $nums[2] + $(if ($nums.Count -ge 7) { $nums[5] + $nums[6] } else { 0 })
                    $idle = $nums[3] + $(if ($nums.Count -ge 5) { $nums[4] } else { 0 })
                    $tot  = 0.0; foreach ($n in $nums) { $tot += $n }
                    $cpuTotal = $tot; $cpuIdle = $idle; $cpuUser = $user; $cpuSys = $sys
                }
            } elseif ($l -match '^cpu\d+\s+') {
                $cores++
            }
        }
    }

    $freqs = @()
    if ($sections.ContainsKey('FREQ')) {
        foreach ($l in $sections['FREQ']) {
            if ($l.Trim() -match '^\d+$') { $freqs += ([double]$l.Trim() / 1000000.0) }
        }
    }
    $avgGhz = if ($freqs.Count -gt 0) { ($freqs | Measure-Object -Average).Average } else { 0.0 }
    $maxGhz = if ($freqs.Count -gt 0) { ($freqs | Measure-Object -Maximum).Maximum } else { 0.0 }

    # --- Memory (/proc/meminfo) ---
    $mem = @{}
    if ($sections.ContainsKey('MEM')) {
        foreach ($l in $sections['MEM']) {
            if ($l -match '^(\w+):\s+(\d+)\s+kB') {
                $mem[$Matches[1]] = [double]$Matches[2] * 1024.0
            }
        }
    }
    $memTotal = if ($mem['MemTotal']) { $mem['MemTotal'] } else { 1.0 }
    $memAvail = if ($mem.ContainsKey('MemAvailable')) { $mem['MemAvailable'] } else { ($mem['MemFree'] + $mem['Cached'] + $mem['Buffers']) }
    $memUsed  = [Math]::Max(0.0, $memTotal - $memAvail)
    $memCached = if ($mem['Cached']) { $mem['Cached'] } else { 0.0 }
    $swapTotal = if ($mem['SwapTotal']) { $mem['SwapTotal'] } else { 0.0 }
    $swapFree  = if ($mem['SwapFree']) { $mem['SwapFree'] } else { 0.0 }
    $swapUsed  = [Math]::Max(0.0, $swapTotal - $swapFree)

    # --- Storage (df -k /data) ---
    $diskTotal = 0.0; $diskUsed = 0.0; $diskAvail = 0.0; $diskPct = 0.0
    if ($sections.ContainsKey('DF')) {
        foreach ($l in $sections['DF']) {
            if ($l -match '^\S+\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)%') {
                $diskTotal = [double]$Matches[1] * 1024.0
                $diskUsed  = [double]$Matches[2] * 1024.0
                $diskAvail = [double]$Matches[3] * 1024.0
                $diskPct   = [double]$Matches[4]
            }
        }
    }

    # --- Network (/proc/net/dev) ---
    $wlanRx = 0.0; $wlanTx = 0.0; $cellRx = 0.0; $cellTx = 0.0
    if ($sections.ContainsKey('NET')) {
        foreach ($l in $sections['NET']) {
            if ($l -match '^\s*([^:]+):\s*(.+)$') {
                $iface = $Matches[1].Trim()
                $cols = @($Matches[2].Trim() -split '\s+')
                if ($cols.Count -ge 9) {
                    $rx = [double]$cols[0]; $tx = [double]$cols[8]
                    if ($iface -like 'wlan*') {
                        $wlanRx += $rx; $wlanTx += $tx
                    } elseif ($iface -match '^(ccmni|rmnet|pdp)') {
                        $cellRx += $rx; $cellTx += $tx
                    }
                }
            }
        }
    }

    $wlanIp = 'N/A'
    if ($sections.ContainsKey('IP')) {
        $ipText = ($sections['IP'] -join ' ')
        if ($ipText -match 'inet\s+(\d+\.\d+\.\d+\.\d+)/') { $wlanIp = $Matches[1] }
    }

    # --- Battery ---
    $batLevel = 0; $batTemp = 0.0; $batSource = 'Battery'; $batState = 'Unknown'
    if ($sections.ContainsKey('BAT')) {
        $batText = ($sections['BAT'] -join "`n")
        if ($batText -match 'level:\s*(\d+)') { $batLevel = [int]$Matches[1] }
        if ($batText -match 'temperature:\s*(\d+)') { $batTemp = [double]$Matches[1] / 10.0 }
        $ac  = ($batText -match 'AC powered:\s*true')
        $usb = ($batText -match 'USB powered:\s*true')
        if ($ac) { $batSource = 'AC Power' }
        elseif ($usb) { $batSource = 'USB Power' }
        else { $batSource = 'On Battery' }
        if ($batText -match 'status:\s*(\d+)') {
            switch ([int]$Matches[1]) {
                2 { $batState = 'Charging' }
                3 { $batState = 'Discharging' }
                4 { $batState = 'Not Charging' }
                5 { $batState = 'Full' }
                default { $batState = 'Unknown' }
            }
        }
    }

    # --- Top Processes ---
    $procs = New-Object System.Collections.Generic.List[object]
    $normDiv = if ($cores -gt 0) { [double]$cores } else { 1.0 }
    if ($sections.ContainsKey('TOP')) {
        foreach ($l in $sections['TOP']) {
            $t = $l.Trim()
            if ($t -match '^(\d+)\s+\S+\s+\S+\s+\S+\s+\S+\s+(\S+)\s+\S+\s+([A-Z])\s+(\d+(?:\.\d+)?)\s+(\d+(?:\.\d+)?)\s+\S+\s+(.+)$') {
                $pidNum = $Matches[1]
                $resStr = $Matches[2]
                $pState = $Matches[3]
                $rawCpu = [double]$Matches[4]
                $memPct = [double]$Matches[5]
                $cmdRaw = $Matches[6].Trim()

                # Clean up long app_process / package strings for readability
                if ($cmdRaw -match 'app_process.*?/\s*([^\s]+)') {
                    $procName = $Matches[1]
                } else {
                    $procName = ($cmdRaw -split '\s+')[0]
                }

                $normCpu = $rawCpu / $normDiv
                $procs.Add([PSCustomObject]@{
                    Pid     = $pidNum
                    Name    = $procName
                    CpuPct  = $normCpu
                    Res     = $resStr
                    MemPct  = $memPct
                    State   = $pState
                })
            }
        }
    }

    return [PSCustomObject]@{
        Timestamp  = Get-Date
        Cores      = $cores
        CpuTotal   = $cpuTotal
        CpuIdle    = $cpuIdle
        CpuUser    = $cpuUser
        CpuSys     = $cpuSys
        AvgGhz     = $avgGhz
        MaxGhz     = $maxGhz
        MemTotal   = $memTotal
        MemAvail   = $memAvail
        MemUsed    = $memUsed
        MemCached  = $memCached
        SwapTotal  = $swapTotal
        SwapUsed   = $swapUsed
        SwapFree   = $swapFree
        DiskTotal  = $diskTotal
        DiskUsed   = $diskUsed
        DiskAvail  = $diskAvail
        DiskPct    = $diskPct
        WlanRx     = $wlanRx
        WlanTx     = $wlanTx
        CellRx     = $cellRx
        CellTx     = $cellTx
        WlanIp     = $wlanIp
        BatLevel   = $batLevel
        BatTemp    = $batTemp
        BatSource  = $batSource
        BatState   = $batState
        Processes  = $procs
    }
}

# --- Main ---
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

$prev = $null
# Take a quick baseline sample so CPU load & Network Speed are accurate on the very first frame
$initRaw = Get-RawSnapshot -AdbPath $adb -Target $target
if ($initRaw) {
    $prev = Parse-Snapshot -RawText $initRaw
    Start-Sleep -Milliseconds 600
}

$summaryWidths = @(18, 30, 21, 19)
$summaryBorder = New-TableBorder -Widths $summaryWidths
$procWidths    = @(7, 42, 8, 9, 7, 5)
$procBorder    = New-TableBorder -Widths $procWidths

if (-not $Once) { Clear-Host }

while ($true) {
    $raw = Get-RawSnapshot -AdbPath $adb -Target $target
    if (-not $raw) {
        if (-not $Once) { Clear-Host }
        Write-Host "[!] Lost connection to $model [$target]. Attempting to reconnect..." -ForegroundColor Yellow
        $retry = Get-ConnectedTarget -AdbPath $adb -PreferredSerial $Serial -LastEndpoint $target
        if ($retry) {
            $target = $retry
            $newModel = (& $adb -s $target shell getprop ro.product.model 2>$null | Out-String).Trim()
            if ($newModel) { $model = $newModel }
            $prev = $null
            Write-Host "[+] Reconnected to $model [$target]!" -ForegroundColor Green
        }
        if ($Once) { break }
        Start-Sleep -Seconds $IntervalSeconds
        continue
    }

    $cur = Parse-Snapshot -RawText $raw

    # Compute CPU % and Network Speed deltas
    $cpuPct = 0.0; $userPct = 0.0; $sysPct = 0.0
    $downRate = 0.0; $upRate = 0.0; $netLabel = 'Wi-Fi'; $netTotRx = $cur.WlanRx; $netTotTx = $cur.WlanTx; $netExtra = $cur.WlanIp

    if ($prev) {
        $dt = ($cur.Timestamp - $prev.Timestamp).TotalSeconds
        if ($dt -le 0) { $dt = 1.0 }

        $totDelta = $cur.CpuTotal - $prev.CpuTotal
        if ($totDelta -gt 0) {
            $idleDelta = $cur.CpuIdle - $prev.CpuIdle
            $userDelta = $cur.CpuUser - $prev.CpuUser
            $sysDelta  = $cur.CpuSys  - $prev.CpuSys
            $cpuPct  = [Math]::Max(0.0, [Math]::Min(100.0, (($totDelta - $idleDelta) / $totDelta) * 100.0))
            $userPct = [Math]::Max(0.0, [Math]::Min(100.0, ($userDelta / $totDelta) * 100.0))
            $sysPct  = [Math]::Max(0.0, [Math]::Min(100.0, ($sysDelta / $totDelta) * 100.0))
        }

        $wRxRate = [Math]::Max(0.0, ($cur.WlanRx - $prev.WlanRx) / $dt)
        $wTxRate = [Math]::Max(0.0, ($cur.WlanTx - $prev.WlanTx) / $dt)
        $cRxRate = [Math]::Max(0.0, ($cur.CellRx - $prev.CellRx) / $dt)
        $cTxRate = [Math]::Max(0.0, ($cur.CellTx - $prev.CellTx) / $dt)

        if (($cRxRate + $cTxRate) -gt ($wRxRate + $wTxRate) -and $cur.WlanIp -eq 'N/A') {
            $netLabel = 'Cellular'
            $downRate = $cRxRate; $upRate = $cTxRate
            $netTotRx = $cur.CellRx; $netTotTx = $cur.CellTx
            $netExtra = 'Mobile Data'
        } else {
            $downRate = $wRxRate; $upRate = $wTxRate
        }
    }

    $ramPct  = ($cur.MemUsed / $cur.MemTotal) * 100.0
    $swapPct = if ($cur.SwapTotal -gt 0) { ($cur.SwapUsed / $cur.SwapTotal) * 100.0 } else { 0.0 }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('================================================================================================')
    [void]$sb.AppendLine(("  M3 TASK MANAGER   |   {0} [{1}]   |   {2} (Refresh: {3}s)" -f $model, $target, $cur.Timestamp.ToString('HH:mm:ss'), $IntervalSeconds))
    [void]$sb.AppendLine('================================================================================================')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine($summaryBorder)
    [void]$sb.AppendLine((New-TableRow -Cells @('SUBSYSTEM', 'IN USE / SPEED', 'AVAILABLE / INFO', 'UTILIZATION') -Widths $summaryWidths))
    [void]$sb.AppendLine($summaryBorder)

    $cpuDetail = ('Usr {0:N1}% / Sys {1:N1}%' -f $userPct, $sysPct)
    $cpuFreq   = if ($cur.AvgGhz -gt 0) { ('Avg {0:N2}/{1:N2} GHz' -f $cur.AvgGhz, $cur.MaxGhz) } else { "$($cur.Cores) cores" }
    [void]$sb.AppendLine((New-TableRow -Cells @("Processor ($($cur.Cores)c)", $cpuDetail, $cpuFreq, (Format-Bar -Percent $cpuPct)) -Widths $summaryWidths))

    $ramUsedStr = ('{0} / {1}' -f (Format-Bytes $cur.MemUsed), (Format-Bytes $cur.MemTotal))
    $ramAvlStr  = ('{0} Avail' -f (Format-Bytes $cur.MemAvail))
    [void]$sb.AppendLine((New-TableRow -Cells @('Memory (RAM)', $ramUsedStr, $ramAvlStr, (Format-Bar -Percent $ramPct)) -Widths $summaryWidths))

    $ramCacheStr = ('Cached: {0}' -f (Format-Bytes $cur.MemCached))
    if ($cur.SwapTotal -gt 0) {
        $swapUsedStr = ('{0} / {1}' -f (Format-Bytes $cur.SwapUsed), (Format-Bytes $cur.SwapTotal))
        $swapAvlStr  = ('{0} Free' -f (Format-Bytes $cur.SwapFree))
        [void]$sb.AppendLine((New-TableRow -Cells @('Swap / MemFusion', $swapUsedStr, $swapAvlStr, (Format-Bar -Percent $swapPct)) -Widths $summaryWidths))
    }

    $diskUsedStr = ('{0} / {1}' -f (Format-Bytes $cur.DiskUsed), (Format-Bytes $cur.DiskTotal))
    $diskAvlStr  = ('{0} Free' -f (Format-Bytes $cur.DiskAvail))
    [void]$sb.AppendLine((New-TableRow -Cells @('Storage (/data)', $diskUsedStr, $diskAvlStr, (Format-Bar -Percent $cur.DiskPct)) -Widths $summaryWidths))

    $netSpeedStr = ('Dn {0} | Up {1}' -f (Format-Rate $downRate), (Format-Rate $upRate))
    $netTotStr   = ('Tot {0}/{1}' -f (Format-Bytes $netTotRx), (Format-Bytes $netTotTx))
    [void]$sb.AppendLine((New-TableRow -Cells @("Network ($netLabel)", $netSpeedStr, $netExtra, $netTotStr) -Widths $summaryWidths))

    $batInfo = ('{0}%  |  {1:N1} C' -f $cur.BatLevel, $cur.BatTemp)
    [void]$sb.AppendLine((New-TableRow -Cells @('Battery & Thermal', $batInfo, $cur.BatSource, $cur.BatState) -Widths $summaryWidths))
    [void]$sb.AppendLine($summaryBorder)
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(("TOP PROCESSES (Sorted by CPU — $ramCacheStr  |  Ctrl+C to quit)").PadRight(96))
    [void]$sb.AppendLine($procBorder)
    [void]$sb.AppendLine((New-TableRow -Cells @('PID', 'PROCESS / PACKAGE', 'CPU %', 'RAM', 'MEM %', 'STATE') -Widths $procWidths -Align @('R','L','R','R','R','L')))
    [void]$sb.AppendLine($procBorder)

    $shown = 0
    foreach ($p in ($cur.Processes | Select-Object -First $TopCount)) {
        $cpuCol = ('{0:N1}%' -f $p.CpuPct)
        $memCol = ('{0:N1}%' -f $p.MemPct)
        [void]$sb.AppendLine((New-TableRow -Cells @($p.Pid, $p.Name, $cpuCol, $p.Res, $memCol, $p.State) -Widths $procWidths -Align @('R','L','R','R','R','L')))
        $shown++
    }
    if ($shown -eq 0) {
        [void]$sb.AppendLine((New-TableRow -Cells @('-', 'No process data returned', '-', '-', '-', '-') -Widths $procWidths))
    }
    [void]$sb.AppendLine($procBorder)

    if (-not $Once) {
        try {
            [Console]::SetCursorPosition(0, 0)
        } catch {
            Clear-Host
        }
    }
    Write-Host $sb.ToString()

    $prev = $cur
    if ($Once) { break }
    Start-Sleep -Seconds $IntervalSeconds
}
