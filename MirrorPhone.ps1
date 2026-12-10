<#
.SYNOPSIS
    1-Click Plug-and-Play Wireless & USB Android Mirroring Launcher (via scrcpy + adb).

.DESCRIPTION
    Device-agnostic launcher designed for daily use and damaged-display rescue.
    Automatically discovers any connected Android device over a private Windows Mobile Hotspot
    (192.168.137.x) or USB, promotes USB connections to wireless ADB when on the hotspot,
    handles reboots, stale offline entries, single-instance focusing, and screen blanking.

.PARAMETER Serial
    Optional Android device serial (e.g. from `adb devices`) to target when multiple devices exist.

.PARAMETER KeepScreenOn
    Keep the phone's physical display turned on while mirroring (by default `-S` turns it off).

.PARAMETER NoStayAwake
    Do not pass `-w` (`--stay-awake`) to scrcpy.

.PARAMETER PhoneAudio
    Keep audio playing on the mobile phone (`--no-audio`) instead of forwarding to the laptop.

.PARAMETER ToggleAudio
    1-click toggle: restarts an active scrcpy session switching audio between Laptop and Mobile (or starts in Mobile audio if not running).

.PARAMETER PhoneHotspot
    Also check the active Wi-Fi default gateway IP on port 5555 (useful when connecting your
    laptop directly to your phone's own offline Wi-Fi hotspot). Public Wi-Fi subnets are never scanned.

.PARAMETER NoAutoHotspot
    Do not attempt to auto-start Windows Mobile Hotspot when no device is found.

.PARAMETER Quality
    Stream quality profile: `Auto` (full quality on USB, smooth 1024p/2Mbps/30fps on Wireless), `High`, `Balanced`, or `Low`.

.PARAMETER ExtraArgs
    Additional arguments passed directly to scrcpy.
#>
param(
    [string]$Serial = '',
    [switch]$KeepScreenOn,
    [switch]$NoStayAwake,
    [switch]$PhoneAudio,
    [switch]$ToggleAudio,
    [switch]$PhoneHotspot,
    [switch]$NoAutoHotspot,
    [ValidateSet('Auto', 'High', 'Balanced', 'Low')][string]$Quality = 'Auto',
    [string[]]$ExtraArgs = @()
)

$ErrorActionPreference = 'Continue'

$HotspotPrefix = '192.168.137.'
$HotspotGateway = '192.168.137.1'
$AdbPort = 5555
$StateDir = Join-Path $env:LOCALAPPDATA 'scrcpy-launcher'
$StateFile = Join-Path $StateDir 'state.json'

if (-not (Test-Path $StateDir)) {
    New-Item -ItemType Directory -Path $StateDir -Force | Out-Null
}

Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class MirrorWin32Helper {
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
}
"@ -ErrorAction SilentlyContinue

function Set-ConsoleState {
    param([ValidateSet('Minimize', 'Restore')][string]$State)
    try {
        $hwnd = [MirrorWin32Helper]::GetConsoleWindow()
        if ($hwnd -ne [IntPtr]::Zero) {
            $cmd = if ($State -eq 'Minimize') { 6 } else { 9 }
            [void][MirrorWin32Helper]::ShowWindow($hwnd, $cmd)
        }
    } catch {}
}

function Pause-OnError {
    param([string]$Message)
    Set-ConsoleState -State Restore
    if ($Message) {
        Write-Host "`n[!] $Message" -ForegroundColor Red
    }
    Write-Host "`nPress any key to close..." -ForegroundColor Yellow
    [void]$Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
}

function Load-State {
    if (Test-Path $StateFile) {
        try {
            return (Get-Content -Path $StateFile -Raw -Encoding UTF8 | ConvertFrom-Json)
        } catch {}
    }
    return [PSCustomObject]@{
        LastIp     = ''
        LastMac    = ''
        LastSerial = ''
        LastModel  = ''
    }
}

function Save-State {
    param(
        [string]$Ip,
        [string]$Mac,
        [string]$DeviceSerial,
        [string]$Model
    )
    $current = Load-State
    $obj = [PSCustomObject]@{
        LastIp     = if ($Ip) { $Ip } else { $current.LastIp }
        LastMac    = if ($Mac) { $Mac } else { $current.LastMac }
        LastSerial = if ($DeviceSerial) { $DeviceSerial } else { $current.LastSerial }
        LastModel  = if ($Model) { $Model } else { $current.LastModel }
    }
    $obj | ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8
}

function Find-Tools {
    $adb = $null
    $scrcpy = $null

    $cmdAdb = Get-Command 'adb.exe' -ErrorAction SilentlyContinue
    $cmdScrcpy = Get-Command 'scrcpy.exe' -ErrorAction SilentlyContinue
    if ($cmdAdb) { $adb = $cmdAdb.Source }
    if ($cmdScrcpy) { $scrcpy = $cmdScrcpy.Source }

    $wingetRoot = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    if ((-not $adb -or -not $scrcpy) -and (Test-Path $wingetRoot)) {
        $pkgDirs = Get-ChildItem -Path $wingetRoot -Directory -Filter 'Genymobile.scrcpy*' -ErrorAction SilentlyContinue
        foreach ($pkg in $pkgDirs) {
            if (-not $adb) {
                $foundAdb = Get-ChildItem -Path $pkg.FullName -Filter 'adb.exe' -Recurse -ErrorAction SilentlyContinue |
                    Sort-Object FullName -Descending | Select-Object -First 1
                if ($foundAdb) { $adb = $foundAdb.FullName }
            }
            if (-not $scrcpy) {
                $foundScrcpy = Get-ChildItem -Path $pkg.FullName -Filter 'scrcpy.exe' -Recurse -ErrorAction SilentlyContinue |
                    Sort-Object FullName -Descending | Select-Object -First 1
                if ($foundScrcpy) { $scrcpy = $foundScrcpy.FullName }
            }
        }
    }

    return @{ Adb = $adb; Scrcpy = $scrcpy }
}

function Focus-ExistingScrcpy {
    $procs = Get-Process -Name 'scrcpy' -ErrorAction SilentlyContinue
    foreach ($p in $procs) {
        if ($p.MainWindowHandle -ne [IntPtr]::Zero) {
            try {
                if ([MirrorWin32Helper]::IsIconic($p.MainWindowHandle)) {
                    [void][MirrorWin32Helper]::ShowWindow($p.MainWindowHandle, 9)
                }
                [void][MirrorWin32Helper]::SetForegroundWindow($p.MainWindowHandle)
                return $true
            } catch {}
        }
    }
    return $false
}

function Test-HotspotActive {
    $ip = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -eq $HotspotGateway }
    return [bool]$ip
}

function Ensure-MobileHotspot {
    if (Test-HotspotActive) {
        return $true
    }

    Write-Host "[*] Mobile Hotspot is OFF. Attempting to turn it on..." -ForegroundColor Cyan
    try {
        Add-Type -AssemblyName System.Runtime.WindowsRuntime
        $asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() |
            Where-Object {
                $_.Name -eq 'AsTask' -and
                $_.GetParameters().Count -eq 1 -and
                $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
            })[0]

        $netInfo = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]
        $tetherType = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime]

        $profile = $netInfo::GetInternetConnectionProfile()
        if (-not $profile) {
            $profile = $netInfo::GetConnectionProfiles() | Select-Object -First 1
        }
        if ($profile) {
            $manager = $tetherType::CreateFromConnectionProfile($profile)
            if ($manager.TetheringOperationalState -eq 'Off') {
                $op = $manager.StartTetheringAsync()
                $task = $asTaskGeneric.MakeGenericMethod($op.GetType().GetGenericArguments()[0]).Invoke($null, @($op))
                $null = $task.Wait(8000)
            }
        }
    } catch {}

    for ($i = 0; $i -lt 10; $i++) {
        if (Test-HotspotActive) {
            Write-Host "[+] Mobile Hotspot is ON ($HotspotGateway)." -ForegroundColor Green
            return $true
        }
        Start-Sleep -Milliseconds 500
    }

    Write-Host "[!] Could not auto-start Mobile Hotspot (Windows requires an active Wi-Fi/Ethernet link)." -ForegroundColor Yellow
    Write-Host "    Opening Mobile Hotspot settings — toggle it ON, or plug in a USB cable instead..." -ForegroundColor Gray
    Start-Process 'ms-settings:network-mobilehotspot' -ErrorAction SilentlyContinue
    for ($i = 0; $i -lt 16; $i++) {
        if (Test-HotspotActive) {
            Write-Host "[+] Mobile Hotspot detected!" -ForegroundColor Green
            return $true
        }
        Start-Sleep -Milliseconds 500
    }
    return $false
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

function Get-AdbEntries {
    param([string]$AdbPath)
    $lines = & $AdbPath devices -l 2>$null
    $entries = @()
    foreach ($line in $lines) {
        $trimmed = $line.Trim()
        if (-not $trimmed -or $trimmed.StartsWith('List of devices')) { continue }
        if ($trimmed -match '^(\S+)\s+(device|offline|unauthorized)\b(.*)$') {
            $entries += [PSCustomObject]@{
                Serial = $Matches[1]
                State  = $Matches[2]
                Detail = $Matches[3]
                IsWifi = ($Matches[1] -match '^\d+\.\d+\.\d+\.\d+:\d+$')
            }
        }
    }
    return $entries
}

function Get-DeviceMetadata {
    param([string]$AdbPath, [string]$AdbTarget)
    try {
        $out = (& $AdbPath -s $AdbTarget shell "echo SERIAL=`$(getprop ro.serialno); echo MODEL=`$(getprop ro.product.model)" 2>$null | Out-String)
        $hwSerial = ''
        $model = 'Android Device'
        if ($out -match 'SERIAL=(.+)') { $hwSerial = $Matches[1].Trim() }
        if ($out -match 'MODEL=(.+)') {
            $m = $Matches[1].Trim()
            if ($m) { $model = $m }
        }
        if (-not $hwSerial) { return $null }
        return [PSCustomObject]@{ Serial = $hwSerial; Model = $model }
    } catch {
        return $null
    }
}

function Get-MacForIp {
    param([string]$Ip)
    $n = Get-NetNeighbor -AddressFamily IPv4 -IPAddress $Ip -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($n) { return $n.LinkLayerAddress }
    return ''
}

function Get-HotspotCandidateIps {
    param($State)
    $candidates = New-Object System.Collections.Generic.List[string]

    if ($State.LastIp -and $State.LastIp -like "$HotspotPrefix*" -and $State.LastIp -ne $HotspotGateway) {
        $candidates.Add($State.LastIp)
    }

    $preferredMac = $State.LastMac
    $neighbors = Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object {
            $_.IPAddress -like "$HotspotPrefix*" -and
            $_.IPAddress -ne $HotspotGateway -and
            $_.IPAddress -ne '192.168.137.255' -and
            $_.State -ne 'Unreachable'
        } |
        Sort-Object @{ Expression = { if ($preferredMac -and $_.LinkLayerAddress -eq $preferredMac) { 0 } else { 1 } } }, IPAddress

    foreach ($n in $neighbors) {
        if (-not $candidates.Contains($n.IPAddress)) {
            $candidates.Add($n.IPAddress)
        }
    }

    return $candidates
}

function Get-WifiGatewayIp {
    try {
        $route = Get-NetRoute -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
            Where-Object { $_.InterfaceAlias -like '*Wi-Fi*' -and $_.NextHop -ne '0.0.0.0' } |
            Sort-Object RouteMetric | Select-Object -First 1
        if ($route) { return $route.NextHop }
    } catch {}
    return $null
}

function Try-ConnectWirelessTarget {
    param([string]$AdbPath, [string]$Ip, $State)
    $endpoint = "${Ip}:${AdbPort}"
    if (-not (Test-TcpPort -Ip $Ip -Port $AdbPort -TimeoutMs 400)) {
        return $null
    }

    & $AdbPath connect $endpoint 2>$null | Out-Null
    Start-Sleep -Milliseconds 300
    $entries = Get-AdbEntries -AdbPath $AdbPath
    $match = $entries | Where-Object { $_.Serial -eq $endpoint -and $_.State -eq 'device' }
    if (-not $match) { return $null }

    $meta = Get-DeviceMetadata -AdbPath $AdbPath -AdbTarget $endpoint
    if (-not $meta) { return $null }
    if ($Serial -and $meta.Serial -ne $Serial) { return $null }

    $mac = Get-MacForIp -Ip $Ip
    Save-State -Ip $Ip -Mac $mac -DeviceSerial $meta.Serial -Model $meta.Model
    return [PSCustomObject]@{ Target = $endpoint; Mode = 'Wireless'; Model = $meta.Model; Serial = $meta.Serial }
}

function Try-ConnectHotspotWireless {
    param([string]$AdbPath, $State)

    $entries = Get-AdbEntries -AdbPath $AdbPath

    # Clean up stale/offline Wi-Fi entries
    foreach ($e in $entries) {
        if ($e.IsWifi -and $e.State -eq 'offline') {
            & $AdbPath disconnect $e.Serial 2>$null | Out-Null
        }
    }

    # Fast path: reuse an already-connected private hotspot (or gateway) wireless ADB target
    foreach ($e in $entries) {
        if ($e.IsWifi -and $e.State -eq 'device') {
            $ipOnly = $e.Serial.Split(':')[0]
            $isAllowed = $ipOnly.StartsWith($HotspotPrefix) -or ($PhoneHotspot -and $ipOnly -eq (Get-WifiGatewayIp))
            if (-not $isAllowed) { continue }

            $meta = Get-DeviceMetadata -AdbPath $AdbPath -AdbTarget $e.Serial
            if ($meta -and (-not $Serial -or $meta.Serial -eq $Serial)) {
                $mac = Get-MacForIp -Ip $ipOnly
                Save-State -Ip $ipOnly -Mac $mac -DeviceSerial $meta.Serial -Model $meta.Model
                return [PSCustomObject]@{ Target = $e.Serial; Mode = 'Wireless'; Model = $meta.Model; Serial = $meta.Serial }
            }
        }
    }

    # Probe Mobile Hotspot (192.168.137.x) neighbors
    if (Test-HotspotActive) {
        foreach ($ip in (Get-HotspotCandidateIps -State $State)) {
            $res = Try-ConnectWirelessTarget -AdbPath $AdbPath -Ip $ip -State $State
            if ($res) { return $res }
        }
    }

    # Optional: check Wi-Fi default gateway only (safe when tethered to phone's own offline hotspot)
    if ($PhoneHotspot) {
        $gw = Get-WifiGatewayIp
        if ($gw -and -not $gw.StartsWith($HotspotPrefix)) {
            $res = Try-ConnectWirelessTarget -AdbPath $AdbPath -Ip $gw -State $State
            if ($res) { return $res }
        }
    }

    return $null
}

function Try-UsbOrPromoteWireless {
    param([string]$AdbPath)

    $entries = Get-AdbEntries -AdbPath $AdbPath
    $usbUnauth = $entries | Where-Object {
        -not $_.IsWifi -and $_.State -eq 'unauthorized' -and (-not $Serial -or $_.Serial -eq $Serial)
    } | Select-Object -First 1

    $usbDevices = @($entries | Where-Object {
        -not $_.IsWifi -and $_.State -eq 'device' -and (-not $Serial -or $_.Serial -eq $Serial)
    })

    if ($usbDevices.Count -eq 0) {
        if ($usbUnauth) {
            return [PSCustomObject]@{ Mode = 'Unauthorized'; Target = $usbUnauth.Serial; Model = '' }
        }
        return $null
    }

    $chosen = $usbDevices[0]
    if ($usbDevices.Count -gt 1) {
        Write-Host "[*] Multiple USB devices found; using $($chosen.Serial). Pass -Serial <id> to pin one." -ForegroundColor Yellow
    }

    $meta = Get-DeviceMetadata -AdbPath $AdbPath -AdbTarget $chosen.Serial
    $model = if ($meta) { $meta.Model } else { $chosen.Serial }
    $hwSerial = if ($meta) { $meta.Serial } else { $chosen.Serial }

    # Check if phone is on our private hotspot (or phone-hotspot gateway mode)
    $wlanIp = $null
    $ipOut = (& $AdbPath -s $chosen.Serial shell "ip -f inet addr show wlan0" 2>$null | Out-String)
    if ($ipOut -match 'inet\s+(\d+\.\d+\.\d+\.\d+)/') {
        $candidateIp = $Matches[1]
        if ($candidateIp.StartsWith($HotspotPrefix) -and (Test-HotspotActive)) {
            $wlanIp = $candidateIp
        }
    }

    if ($wlanIp) {
        Write-Host "[*] USB detected ($model). Enabling wireless mode ($wlanIp`:$AdbPort)..." -ForegroundColor Cyan
        & $AdbPath -s $chosen.Serial tcpip $AdbPort 2>$null | Out-Null
        for ($i = 0; $i -lt 10; $i++) {
            Start-Sleep -Milliseconds 500
            if (Test-TcpPort -Ip $wlanIp -Port $AdbPort -TimeoutMs 400) {
                $endpoint = "${wlanIp}:${AdbPort}"
                & $AdbPath connect $endpoint 2>$null | Out-Null
                Start-Sleep -Milliseconds 300
                $checkMeta = Get-DeviceMetadata -AdbPath $AdbPath -AdbTarget $endpoint
                if ($checkMeta -and $checkMeta.Serial -eq $hwSerial) {
                    $mac = Get-MacForIp -Ip $wlanIp
                    Save-State -Ip $wlanIp -Mac $mac -DeviceSerial $hwSerial -Model $model
                    Write-Host "[+] Wireless mode enabled! You can unplug the USB cable now." -ForegroundColor Green
                    return [PSCustomObject]@{ Target = $endpoint; Mode = 'Wireless'; Model = $model; Serial = $hwSerial }
                }
            }
        }
    }

    Save-State -Ip '' -Mac '' -DeviceSerial $hwSerial -Model $model
    return [PSCustomObject]@{ Target = $chosen.Serial; Mode = 'USB'; Model = $model; Serial = $hwSerial }
}

# --- Main ---
Clear-Host
Write-Host "=== Android Plug & Play Mirror Launcher ===" -ForegroundColor Cyan

$usePhoneAudio = [bool]$PhoneAudio

if ($ToggleAudio) {
    $running = @(Get-CimInstance Win32_Process -Filter "Name='scrcpy.exe'" -ErrorAction SilentlyContinue)
    if ($running.Count -gt 0) {
        $cmdLine = ($running | Select-Object -First 1).CommandLine
        $wasPhoneAudio = ($cmdLine -match '--no-audio')
        $usePhoneAudio = (-not $wasPhoneAudio)
        $targetLabel = if ($usePhoneAudio) { 'Mobile (phone speaker)' } else { 'Laptop (PC speakers)' }
        Write-Host "[*] Toggling audio -> $targetLabel..." -ForegroundColor Cyan
        foreach ($proc in $running) {
            Stop-Process -Id $proc.ProcessId -Force -ErrorAction SilentlyContinue
        }
        Start-Sleep -Milliseconds 600
    } else {
        $usePhoneAudio = $true
        Write-Host "[*] Starting with audio on Mobile (phone speaker)..." -ForegroundColor Cyan
    }
} elseif (Focus-ExistingScrcpy) {
    Write-Host "[+] scrcpy is already running — brought window to front." -ForegroundColor Green
    Start-Sleep -Seconds 1
    exit 0
}

$tools = Find-Tools
if (-not $tools.Adb -or -not $tools.Scrcpy) {
    Pause-OnError "Could not find adb.exe or scrcpy.exe. Install with: winget install --id Genymobile.scrcpy --exact"
    exit 1
}

$adb = $tools.Adb
$scrcpy = $tools.Scrcpy
$state = Load-State

& $adb start-server 2>$null | Out-Null

$connection = $null

# 1) Fast path: if private hotspot (or -PhoneHotspot) is ready, try wireless first
if ((Test-HotspotActive) -or $PhoneHotspot) {
    Write-Host "[*] Checking private wireless connection for your phone..." -ForegroundColor Cyan
    $connection = Try-ConnectHotspotWireless -AdbPath $adb -State $state
}

# 2) Check USB immediately (works completely offline, even when Hotspot/Wi-Fi is off)
if (-not $connection) {
    $usbResult = Try-UsbOrPromoteWireless -AdbPath $adb
    if ($usbResult) {
        if ($usbResult.Mode -eq 'Unauthorized') {
            Pause-OnError "USB connected ($($usbResult.Target)), but phone is unauthorized. Unlock phone, check 'Always allow from this computer', and tap Allow."
            exit 1
        }
        $connection = $usbResult
    }
}

# 3) If neither is connected yet and Hotspot is off, try turning Hotspot on
if (-not $connection -and -not $NoAutoHotspot -and -not (Test-HotspotActive)) {
    if (Ensure-MobileHotspot) {
        Write-Host "[*] Checking private Mobile Hotspot ($HotspotPrefix*) for phone..." -ForegroundColor Cyan
        $connection = Try-ConnectHotspotWireless -AdbPath $adb -State $state
    }
}

# 4) 30-second wait loop in case phone rebooted (awaiting quick USB plug-in) or Wi-Fi is still connecting
if (-not $connection) {
    Write-Host ""
    Write-Host "[!] Phone not reachable wirelessly yet." -ForegroundColor Yellow
    Write-Host "    - Ensure phone Wi-Fi is connected to your laptop's Mobile Hotspot." -ForegroundColor Gray
    Write-Host "    - If your phone rebooted, plug in the USB cable once — waiting 30s..." -ForegroundColor Gray

    for ($sec = 1; $sec -le 15; $sec++) {
        Start-Sleep -Seconds 2
        if ((Test-HotspotActive) -or $PhoneHotspot) {
            $connection = Try-ConnectHotspotWireless -AdbPath $adb -State $state
            if ($connection) { break }
        }
        $usbResult = Try-UsbOrPromoteWireless -AdbPath $adb
        if ($usbResult) {
            if ($usbResult.Mode -eq 'Unauthorized') {
                Pause-OnError "USB connected ($($usbResult.Target)), but phone is unauthorized. Unlock phone, check 'Always allow from this computer', and tap Allow."
                exit 1
            }
            $connection = $usbResult
            break
        }
    }
}

if (-not $connection) {
    Pause-OnError "Could not connect over Mobile Hotspot or USB. Verify Hotspot is ON and phone Wi-Fi/USB Debugging is enabled."
    exit 1
}

$scrcpyArgs = @('-s', $connection.Target, "--window-title=$($connection.Model)")
if (-not $KeepScreenOn) { $scrcpyArgs += '-S' }
if (-not $NoStayAwake)  { $scrcpyArgs += '-w' }
if ($usePhoneAudio)     { $scrcpyArgs += '--no-audio' }

$effectiveQuality = if ($Quality -eq 'Auto') {
    if ($connection.Mode -eq 'Wireless') { 'Balanced' } else { 'High' }
} else {
    $Quality
}

switch ($effectiveQuality) {
    'Balanced' {
        $scrcpyArgs += @('-m', '1024', '-b', '2M', '--max-fps=30')
        if (-not $usePhoneAudio) { $scrcpyArgs += '--audio-buffer=80' }
    }
    'Low' {
        $scrcpyArgs += @('-m', '800', '-b', '1M', '--max-fps=30')
        if (-not $usePhoneAudio) { $scrcpyArgs += '--audio-buffer=120' }
    }
}

if ($ExtraArgs.Count -gt 0) { $scrcpyArgs += $ExtraArgs }

$screenNote = if ($KeepScreenOn) { 'display ON' } else { 'phone display OFF (-S)' }
$audioNote  = if ($usePhoneAudio) { 'audio on Mobile (--no-audio)' } else { 'audio on Laptop' }
Write-Host "[+] Launching scrcpy ($($connection.Mode)/$effectiveQuality -> $($connection.Model) [$($connection.Target)], $screenNote, $audioNote)..." -ForegroundColor Green
Start-Sleep -Milliseconds 400
Set-ConsoleState -State Minimize

& $scrcpy @scrcpyArgs
$exitCode = $LASTEXITCODE

if ($exitCode -ne 0) {
    Pause-OnError "scrcpy exited with code $exitCode."
    exit $exitCode
}
