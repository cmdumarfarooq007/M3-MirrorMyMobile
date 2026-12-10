# M3 — MirrorMyMobile (`scrcpy` Plug & Play Launcher & Live Monitor)

A **1-click, device-agnostic Windows launcher** built around [scrcpy](https://github.com/Genymobile/scrcpy) and `adb` that turns any Android phone (including phones with a **damaged, cracked, or flickering display**) into a plug-and-play wireless or USB device controlled from your laptop — **safely isolated even on public/university/hostel Wi-Fi**, plus a **live CPU, RAM, storage, and battery monitor**.

---

## Why This Exists (Use Cases Covered)

- **Damaged Display Rescue & Daily Driver:** Use a phone whose screen is cracked, showing lines, flickering, or partially unusable directly from your laptop's mouse and keyboard.
- **True 1-Click Plug & Play:** After a one-time USB Debugging setup, double-click **Mirror Phone** on your Desktop to connect automatically without touching Developer Options again.
- **Safe Wireless Mirroring on Public / University / Hostel Wi-Fi:** Never exposes ADB (`5555`) to shared campus/hostel Wi-Fi subnets. Connects strictly over your laptop's private **Windows Mobile Hotspot** (`192.168.137.x`), or optionally over your phone's own offline hotspot.
- **Works Completely Offline:** Full mirroring over USB with zero internet or Wi-Fi, or wireless over a local hotspot with no internet required.
- **Battery & Screen Saver:** Automatically passes `-S` (`--turn-screen-off`) and `-w` (`--stay-awake`) so the phone's physical screen stays blank while mirroring (with OEM/Android 14 caveats noted below).
- **Live System Telemetry:** View real-time **CPU, RAM, Swap, Storage, and Battery** stats from your laptop in a clean auto-refreshing dashboard (`MonitorPhone.ps1`).
- **Any Android Device:** Automatically discovers whichever phone is connected, caches its last known private IP/MAC dynamically, and names the mirroring window after the device model.

---

## Requirements

- **OS:** Windows 10 or Windows 11 (PowerShell 5.1+ built-in)
- **Phone:** Any Android device (USB-C / Micro-USB cable for one-time setup and post-reboot wireless re-activation)
- **Tools:** [`Genymobile.scrcpy`](https://github.com/Genymobile/scrcpy) (bundles both `scrcpy.exe` and `adb.exe`)

> **Hardware Note:** Most budget/mid-range Android phones with USB 2.0 Type-C ports do **not** support DisplayPort Alt Mode (USB-C to HDMI video out). USB/Wi-Fi mirroring via `scrcpy` works on virtually **every** Android phone without special video-out hardware.

---

## Quick Start (5-Minute Setup)

### 1. Clone or Download This Repository
```powershell
git clone https://github.com/cmdumarfarooq007/3M-MirrorMyMobile.git
cd 3M-MirrorMyMobile
```

### 2. Install `scrcpy` and Create Desktop Shortcuts
Run the installer script in PowerShell:
```powershell
powershell -ExecutionPolicy Bypass -File .\Install-Shortcuts.ps1 -InstallScrcpy
```
This will:
- Install `Genymobile.scrcpy` via `winget` (if not already installed).
- Create three 1-click Desktop shortcuts:
  - **Mirror Phone** (`MirrorPhone.ps1` — screen off, phone audio on laptop)
  - **Toggle Phone Audio** (`MirrorPhone.ps1 -ToggleAudio` — 1-click switch audio between Laptop & Mobile)
  - **Phone Live Stats** (`MonitorPhone.ps1`)

*(If you prefer manual installation: `winget install --id Genymobile.scrcpy --exact`.)*

### 3. One-Time Phone Setup (Do Once While You Can See the Screen)
1. **Enable Developer Options:**
   - Open **Settings → About phone / My Phone** → tap **Build number** 7 times.
2. **Enable USB Debugging:**
   - Open **Settings → System → Developer options** → turn **ON** **USB debugging**.
3. **Make Trust Permanent (Critical for Android 11–14+):**
   - In **Developer options**, turn **ON** **Disable adb authorization timeout**.
   - *Why:* By default (`adb_allowed_connection_time=null`), Android 11+ automatically expires USB debugging authorization after **7 days** of inactivity. Turning this setting ON prevents future lockouts if your screen stops working completely later.
4. **Authorize Your Laptop Once:**
   - Plug the phone in via USB and double-click **Mirror Phone**.
   - On the phone popup **"Allow USB debugging?"**, check **"Always allow from this computer"** and tap **Allow**.

### 4. Back Up Your Laptop's ADB Identity Key (Recommended)
Your laptop's RSA trust key is stored at:
```text
%USERPROFILE%\.android\adbkey
%USERPROFILE%\.android\adbkey.pub
```
Back up these two files to cloud storage or a USB drive. If you ever reinstall Windows or move to a new PC, placing `adbkey` and `adbkey.pub` into `%USERPROFILE%\.android\` lets the new PC mirror your phone **without** needing to tap "Allow" on a broken screen.

---

## Damaged Display Scenarios (Before Setup)

| Screen Condition | How to Complete One-Time Setup |
| --- | --- |
| **Partial screen visible, touch works** | Enable USB Debugging + Disable ADB timeout normally, then tap **Allow** on the USB debugging popup. |
| **Screen visible, touch broken** | Plug a regular **USB mouse** into the phone via a **USB-C OTG adapter** to unlock the phone and turn on USB Debugging + Disable ADB timeout. *(Note: you still need a working touch or OTG hub to tap "Allow" when connected to the PC, unless the PC's `adbkey` was previously trusted.)* |
| **Screen black, fingerprint/PIN still unlocks** | Unlock the phone first while plugged in (ADB often stays restricted before first unlock after reboot). If this PC's `adbkey` was already authorized earlier (or copied from another trusted PC/OS), `scrcpy` connects immediately. |
| **Screen completely dead & never authorized** | Android blocks USB debugging until unlocked and approved on-screen. Temporarily attaching a replacement display at a repair shop to authorize your laptop's `adbkey` (or back up data) is required. |

---

## Safe Wireless Mirroring on Public / Hostel / Campus Wi-Fi

Opening wireless ADB (`adb tcpip 5555`) directly on a shared public/university/hostel Wi-Fi network is risky (and often blocked by AP/client isolation anyway).

### Recommended Setup: Private Windows Mobile Hotspot
1. On your Windows laptop, turn on **Mobile Hotspot** (**Settings → Network & internet → Mobile hotspot**) with a strong password.
2. Connect your **phone's Wi-Fi** to your laptop's Mobile Hotspot (`192.168.137.x`).
3. On your phone, **forget** or disable **Auto-connect** for the public/hostel Wi-Fi so the phone never exposes port `5555` on public Wi-Fi.
4. Double-click **Mirror Phone** while plugged in via USB **once** after a reboot — `MirrorPhone.ps1` automatically switches the phone to wireless mode (`tcpip 5555`), connects over `192.168.137.x`, and tells you when you can unplug the USB cable.

From then on, double-click **Mirror Phone** anytime to connect wirelessly in ~2–3 seconds.

> **Tip (Prevent IP Churn):** On your phone's Wi-Fi settings for the laptop's hotspot, tap the gear icon → **Privacy → Use device MAC** so Windows Hotspot assigns a consistent IP. Even if DHCP changes the IP, `MirrorPhone.ps1` automatically re-discovers it.

> **Important Reboot Rule:** Android resets `adb tcpip 5555` whenever the phone reboots. After a reboot, just double-click **Mirror Phone** and plug in the USB cable for 5 seconds — the launcher waits up to 30 seconds, detects USB, re-enables wireless mode automatically, and lets you unplug again.

---

## Using Without Internet (Offline Modes)

Neither `scrcpy` nor `adb` uses the internet. Everything runs 100% locally.

1. **USB Cable (100% Offline, Always Works):**
   - Works with Wi-Fi, Mobile Data, and Hotspot completely OFF. Just plug in USB and double-click **Mirror Phone**.
2. **Windows Mobile Hotspot (No Internet Needed, Needs Active Adapter Link):**
   - Works even if the upstream Wi-Fi has no internet (e.g., before captive-portal login), **but** Windows normally requires your laptop's `Wi-Fi` or `Ethernet` to be connected to *some* network before enabling Mobile Hotspot.
3. **Phone's Own Hotspot (100% Offline Wireless, Zero External Wi-Fi):**
   - Turn on your **phone's Portable Hotspot** (with **Mobile Data OFF**), connect your laptop's Wi-Fi to your phone, and run with `-PhoneHotspot`:
     ```powershell
     .\MirrorPhone.ps1 -PhoneHotspot
     ```
     *(Or install the shortcut with `-PhoneHotspot` via `Install-Shortcuts.ps1 -PhoneHotspot`.)*
   - For safety, `-PhoneHotspot` only checks the Wi-Fi **default gateway IP** (which is the phone itself when tethered) and verifies the device over ADB — it **never** scans public Wi-Fi subnets.

---

## Turning Off the Phone's Physical Display & Shortcuts

By default, `MirrorPhone.ps1` launches `scrcpy` with **`-S -w`** (phone audio plays on your **laptop**):
- **`-S` (`--turn-screen-off`):** Turns the physical screen off while continuing to mirror and accept mouse/keyboard input (saves battery and stops cracked-screen lines from staying lit).
- **`-w` (`--stay-awake`):** Prevents the phone from going to sleep while plugged in.
- **1-Click Audio Toggle (Laptop ↔ Mobile):** `scrcpy` sets audio routing per session (there is no built-in live hotkey), so double-clicking **Toggle Phone Audio** (`.\MirrorPhone.ps1 -ToggleAudio`) restarts the active session in ~1.5s, flipping audio between **Laptop speakers** and **Mobile speaker (`--no-audio`)**. Pass `-PhoneAudio` to launch directly with audio on the phone.
- **Smooth Wireless Quality (`-Quality Auto`):** By default, `MirrorPhone.ps1` uses full native quality over USB and automatically tunes wireless sessions to `Balanced` (`-m 1024 -b 2M --max-fps=30 --audio-buffer=80`) to prevent stutter/audio crackle on 2.4 GHz single-radio Wi-Fi + Mobile Hotspot adapters. Override with `-Quality High` or `-Quality Low`.

### Useful `scrcpy` Keyboard & Mouse Controls
| Action | Shortcut / Input |
| --- | --- |
| Tap / Swipe | Left-click & drag |
| Back | Right-click |
| Home | Middle-click or `Alt + H` |
| App Switcher / Recents | `Alt + S` |
| **Turn physical screen OFF / toggle** | **`Left Alt + O`** |
| **Turn physical screen ON** | **`Left Alt + Shift + O`** |
| Expand notification panel | `Alt + N` |
| Copy / Paste between laptop & phone | `Ctrl + C` / `Ctrl + V` |

### Note on Android 14+ / Some OEM ROMs (e.g., Infinix XOS, Transsion, etc.)
On some Android 14 vendor ROMs, unlocking the phone, pressing the power button, or system wake events can override `SurfaceControl.setDisplayPowerMode(POWER_MODE_OFF)` and turn the physical display back on (`SurfaceFlinger powerMode=On`).
- If the phone screen lights back up after unlocking, press **`Left Alt + O`** inside the `scrcpy` window to blank it again.
- You can pass extra `scrcpy` flags such as `--no-power-on` or `--power-off-on-close` via `-ExtraArgs`:
  ```powershell
  .\MirrorPhone.ps1 -ExtraArgs "--no-power-on","--power-off-on-close"
  ```
- If you want the phone screen left on at launch, pass `-KeepScreenOn`.

---

## Live CPU, RAM, Storage & Battery Monitor

Double-click **Phone Live Stats** on your Desktop (or run `.\MonitorPhone.ps1`) to open a real-time dashboard refreshing every 2 seconds (works over both USB and wireless ADB):

```powershell
.\MonitorPhone.ps1
```
Options:
- `-Serial <id>` — target a specific device if multiple are attached
- `-IntervalSeconds 1` — change refresh rate
- `-TopCount 15` — number of top processes to display
- `-Once` — print a single snapshot and exit

It displays a Task-Manager-style tabular dashboard with:
- **Processor:** core count, live total CPU load bar (`%`), User/Sys split, and Avg/Max clock speed (`GHz`)
- **Memory (RAM & Swap):** Used / Total, true Available RAM (`MemAvailable`), Cached RAM, and Swap / MemFusion usage
- **Storage (`/data`):** Used / Total GB, Free GB, and usage bar
- **Network Speed:** live Download (`Dn`) and Upload (`Up`) speeds (`KB/s`, `MB/s`), IP, and total transferred data
- **Battery & Thermal:** charge `%`, temperature (`°C`), power source, and charging state
- **Top Processes:** sorted table (`PID`, `PROCESS / PACKAGE`, `CPU %`, `RAM`, `MEM %`, `STATE`)

### Built-in Android / App Alternatives (Inside `scrcpy`)
- **Per-app live RAM:** **Settings → System → Developer options → Running services**
- **Storage breakdown:** **Settings → Storage**
- **Floating overlay apps:** Play Store tools such as **DevCheck** or **CPU-Z**

---

## All Edge Cases Handled by `MirrorPhone.ps1`

1. **Single-Instance Protection:** If `scrcpy` is already open, double-clicking **Mirror Phone** brings the existing window to the foreground instead of spawning a conflicting session.
2. **Survives `scrcpy` Upgrades:** Dynamically locates `adb.exe` and `scrcpy.exe` from `PATH` or the newest `Genymobile.scrcpy*` package under `%LOCALAPPDATA%\Microsoft\WinGet\Packages`.
3. **Strict Public Wi-Fi Isolation:** Only probes the private Windows Mobile Hotspot subnet (`192.168.137.*`), and never scans campus/public Wi-Fi subnets.
4. **Device Identity Verification:** Caches `LastIp`, `LastMac`, `LastSerial`, and `LastModel` locally in `%LOCALAPPDATA%\scrcpy-launcher\state.json`, and verifies `ro.serialno` when `-Serial` is set so it never connects to someone else's device.
5. **Auto-Start Mobile Hotspot:** If neither wireless nor USB is active and Mobile Hotspot is off, attempts to start Windows Mobile Hotspot automatically via WinRT `NetworkOperatorTetheringManager` (or opens Hotspot Settings and waits).
6. **DHCP IP Change Recovery:** Probes the cached hotspot IP first (400ms TCP timeout so closed ports fail instantly), then scans active `192.168.137.*` ARP neighbors (prioritizing the last seen MAC).
7. **Instant USB Mode (Even Offline):** Checks USB immediately before trying to toggle Mobile Hotspot, so USB mirroring starts right away even when laptop Wi-Fi is off.
8. **Auto-Promote USB → Wireless After Reboot:** When plugged in via USB while on the Mobile Hotspot, automatically runs `adb tcpip 5555`, connects wirelessly, and prompts you to unplug the cable.
9. **30-Second Plug-In Wait Loop:** If the phone rebooted (resetting `5555`) or Wi-Fi is still connecting, waits up to 30s polling every 2s so you can plug in USB once without re-clicking.
10. **Stale `offline` ADB Cleanup & Clear `unauthorized` Guidance:** Automatically disconnects `offline` TCP entries and surfaces actionable instructions if a device is `unauthorized`.

---

## Troubleshooting

### 1. `ERROR: Device is unauthorized` (Even After Tapping Allow / Toggling USB Debugging)
- **Check `%USERPROFILE%\.android\`:** Sometimes on first run (or after toggling USB debugging off/on), the `.android` folder is created empty without `adbkey` and `adbkey.pub`.
- **Fix:**
  ```powershell
  adb kill-server
  adb start-server
  adb devices
  ```
  Verify `adbkey` and `adbkey.pub` now exist in `%USERPROFILE%\.android\`, unlock your phone, unplug and replug the USB cable (or switch USB mode between **Charging** and **File Transfer**), and tap **Allow** (with **Always allow from this computer** checked).
- If the popup still refuses to appear, go to **Developer options → Revoke USB debugging authorizations**, then replug the cable.

### 2. Wireless Stops Working After a Phone Reboot
- Android resets `adb tcpip 5555` on every reboot.
- Double-click **Mirror Phone** and plug in the USB cable for ~5 seconds; it will automatically re-enable `tcpip 5555` and switch back to wireless.

### 3. `adb` or `scrcpy` Not Recognized in Terminal
- After `winget install --id Genymobile.scrcpy --exact`, open a **new** PowerShell/Command Prompt window so `PATH` refreshes.
- `MirrorPhone.ps1` and `MonitorPhone.ps1` automatically find `adb.exe` inside the WinGet package folder even if `adb` isn't on `PATH`.

### 4. Mobile Hotspot Won't Turn On Automatically
- Windows Mobile Hotspot requires an active `Wi-Fi` or `Ethernet` connection to share. If you are completely offline, either plug in USB directly or tether your laptop to your phone's hotspot with `-PhoneHotspot`.

---

## Project Structure

```text
3M-MirrorMyMobile/
├── MirrorPhone.ps1        # 1-click wireless + USB launcher covering all edge cases
├── MonitorPhone.ps1       # Live CPU, RAM, storage & battery terminal dashboard
├── Install-Shortcuts.ps1  # Installs scrcpy (optional) & creates Desktop shortcuts
├── README.md              # Full setup, security, offline, and troubleshooting guide
├── LICENSE                # MIT License
└── .gitignore
```

---

## License

MIT — see [LICENSE](LICENSE). Built on top of the awesome open-source [Genymobile/scrcpy](https://github.com/Genymobile/scrcpy).
