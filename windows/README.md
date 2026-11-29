# Windows Equalizer APO Setup (ROG Ally & Gaming PC)

Zero-daemon, zero-latency system-wide Parametric EQ on Windows 11 using **Equalizer APO** — mirroring the macOS CamillaDSP setup with per-endpoint `Device:` routing, APO health diagnostics, and gapless level-matched A/B testing (`eq-compare`).

## Supported Machines & Presets

| Machine | Output Endpoint | Gear | Preset | Preamp / A/B Ref |
| :--- | :--- | :--- | :--- | :--- |
| **ROG Ally** *(Couch)* | `Schiit` USB DAC (`Modi 2` via CalDigit TS4) | **Audeze LCD-2 Classic** (Stock pads) | `presets/lcd2c_stock.txt` (Oratory1990 Harman 10-band, 1:1 with `lcd2c_stock.yml`) | `-8.0 dB` / `-7.0 dB` |
| **Gaming PC** *(Desk)* | `ADAM Audio D3V` (USB-C, `48 kHz / 16-bit`) | **ADAM Audio D3V** (15° stands) | `presets/adam_d3v.txt` *(flat placeholder until UMIK-1 measured)* | `0.0 dB` / `0.0 dB` |
| **Gaming PC** *(Desk)* | Motherboard Onboard Audio (bound during install) | **Sennheiser PC 360 G4ME** | `presets/pc360_harman.txt` (Oratory1990 PC37X/GAME ONE Harman 10-band) | `-9.5 dB` / `-9.0 dB` |
| **Other Outputs** | Built-in Ally speakers, Bluetooth, HDMI TV | Unchanged | APO not attached (`0%` CPU / battery impact) | — |

> **CalDigit TS3+ / TS4 Dock Note:** The **CalDigit TS3 Plus** (Intel Alpine Ridge TB3) requires a Thunderbolt host and cannot fall back to standard USB-C. The **CalDigit TS4** (Intel Goshen Ridge TB4/USB4) natively falls back to USB-C (`10 Gbps` + PD) on non-Thunderbolt USB-C hosts like the original ROG Ally — so swapping **TS4 → Couch** and **TS3+ → Work Desk** lets both the ROG Ally and MacBooks share the couch Schiit Modi 2 cleanly while Apple Silicon MacBooks use Thunderbolt on the TS3+ at the desk. *(Note: on non-TB USB-C hosts, TS4 USB ports + Schiit Modi 2 + PD charging work normally, while PCIe-backed Ethernet/SD slots may be inactive.)*

---

## Quick Install

### 1. Install Equalizer APO
Download and run the official installer from [SourceForge (Equalizer APO)](https://sourceforge.net/projects/equalizerapo/).

During Equalizer APO's **Device Selector** step:
- **ROG Ally:** Plug in your **CalDigit TS4 + Schiit Modi 2** first, then tick **only** the Schiit USB playback device. **Leave the built-in ROG Ally Realtek speakers unchecked** so ASUS/Dolby SmartAmp tuning stays untouched.
- **Gaming PC:** Tick **ADAM Audio D3V** and your **motherboard headphone jack** (Sennheiser PC 360 G4ME).
- Reboot when prompted.

### 2. Run `windows\install.ps1` (Administrator PowerShell)
Open **Windows Terminal / PowerShell as Administrator**, then:

```powershell
git clone https://github.com/bonkf/macos-camilladsp-eq.git "$HOME\code\macos-camilladsp-eq"
cd "$HOME\code\macos-camilladsp-eq\windows"
Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned

# On ROG Ally:
.\install.ps1 -Machine ally

# On Gaming PC:
.\install.ps1 -Machine gaming-pc
```

Reload your shell profile once (or open a new terminal):
```powershell
. $PROFILE
```

### What `install.ps1` Does
1. Verifies Equalizer APO is installed and locates its `ConfigPath` (`C:\Program Files\EqualizerAPO\config`).
2. Backs up the default `config.txt` (which ships a sample `-6 dB` preamp & example filters!) once to `config.txt.pre-eq-backup`, then replaces `config.txt` with a single `Include: eq-profiles\active.txt`.
3. Validates and installs all preset `.txt` files (UTF-8 without BOM) and `eq-ctl.ps1` into `<ConfigPath>\eq-profiles\`.
4. Grants your user account `Modify` permission on `eq-profiles\` (while preserving `LOCAL SERVICE` read access for `audiodg.exe`) so all daily `eq-*` commands and gapless A/B switching run **without UAC/Admin prompts**.
5. Configures device bindings in `eq-profiles\bindings.json` (preserved across re-runs when pulling updated presets unless `-Rebind` is passed).
6. Appends `eq-*` helper functions idempotently to your PowerShell profile (`WindowsPowerShell` and PowerShell 7 if present).

---

## Daily Usage (No Admin Required)

- `eq-status` — Show active Windows default output, APO hook health, Audio Enhancements state, active preset, and all bound devices
- `eq-devices` (`eq-devices -All`) — List Windows playback endpoints with APO / SysFx / binding status
- `eq-compare` (`eq-compare pc360`) — Interactive gapless level-matched A/B tester (`[SPACE]` flips EQ ↔ Flat Bypass, `[r]` Raw `0 dB`, `[q]` restores EQ)
- `eq-toggle` / `eq-ab` — Flip active (or specified) device between EQ ↔ Level-Matched Flat Bypass
- `eq-on` / `eq-off` / `eq-raw` — Set EQ, level-matched flat bypass, or `0 dB` raw passthrough
- `eq-bind [profile] [pattern]` / `eq-unbind <profile>` — Rebind or remove a device mapping interactively
- `eq-selector` — Launch Equalizer APO's `DeviceSelector.exe` elevated (handy after Windows Updates)

> **Sennheiser PC 360 G4ME Multiplayer Tip:** `presets/pc360_harman.txt` uses Oratory1990's full 10-band Harman profile (`-9.5 dB` preamp). If you want less sub-bass rumble for FPS footsteps or extra volume headroom on motherboard onboard audio, edit Filter 1 (`50 Hz +4.0 dB`) to `OFF` and raise `Preamp` to `-5.5 dB` (and `pc360_flat_ab.txt` to `-5.2 dB`).

---

## Measuring ADAM Audio D3V on Windows (UMIK-1 + REW 5.31.3)

### Pre-Measurement Hardware Checklist
1. **Firmware:** Confirm the D3Vs are updated to **Firmware `v1.7`** (tweeter behavior + auto-standby control).
2. **Rear Room Adaptation switches → ALL FLAT (`0 dB`):** On the back of the primary (Left) monitor, set:
   - **Position:** Free-standing / Stand (`0 dB`)
   - **Desk:** None (`0 dB`)
   - **Room:** Treated (`0 dB`)
3. **Physical setup:**
   - Mount on the included `15°` angled stands aimed at seated ear height.
   - Leave clearance on **both sides** of each cabinet (dual side-firing `3.5"` passive radiators).
   - Set Windows volume for the D3V to **`100%`** (USB-C is `16-bit / 48 kHz`) and control playback loudness with the D3V's front rotary knob.
   - Confirm Left plays Left and Right plays Right (triple-press the front knob if L/R are swapped).

### REW Sweep Protocol (Matching the Munich A3X Calibration)
1. **Microphone:** **miniDSP UMIK-1** (`718-6308`), pointed `90°` straight up at the ceiling (no foam), using `calibration/7186308_90deg.txt`.
2. **REW Preferences → Soundcard:**
   - **Driver:** `Java`
   - **Baseline (uncorrected) sweeps:** Select **`EXCL:` (WASAPI Exclusive)** for both Output (`ADAM Audio D3V`) and Input (`UMIK-1`). Exclusive mode locks bit-perfect `48 kHz` and automatically bypasses Equalizer APO and Windows enhancements.
   - **Post-EQ verification sweeps (later):** Switch Output from `EXCL:` to **Shared Java** (so sweeps route *through* Equalizer APO; verify Windows Sound format for D3V is `48000 Hz`, Spatial Sound = `Off`, Audio enhancements = `Device Default Effects`).
3. **Sweep Settings:**
   - Sample rate: `48 kHz` | Length: `512k` Log Swept Sine (`20 Hz – 20 kHz`)
   - Timing: **Use acoustic timing reference** on **Left** speaker (`0 dB` ref trim; raise to `+6 dB` if room noise prevents lock)
   - Level: `-12 dBFS` in REW; adjust D3V front knob for `~65–72 dB SPL` at listening position — ensure the front ADAM logo does **not** flash red (limiter active).
4. **Spatial Grid (6 sweeps total):**
   - `L_Center`, `R_Center`
   - `L_Left10cm`, `R_Left10cm` (`~10 cm` left of seated center)
   - `L_Right10cm`, `R_Right10cm` (`~10 cm` right of seated center)
5. **Export for analysis:**
   - Save the `.mdat` file as backup, and run **`File → Export → Export all measurements as text`** with **no smoothing** and **include phase** checked so we can run the same center-weighted RMS + complex IFFT room acoustics (`RT60`, `EDT`, `C50`, early reflections) analysis used on the A3X.

---

## Troubleshooting

- **EQ suddenly stopped working after a Windows Update:** Run `eq-status`. If it reports `APO: NOT INSTALLED`, run `eq-selector`, tick the device again, and reboot.
- **`Audio Fx: DISABLED` warning:** Open **Windows Settings → System → Sound → [Device] → Audio enhancements** and set it to **Device Default Effects** (if set to `Off`, Windows disables all APOs including Equalizer APO).
- **APO still has no effect on a specific USB device (Windows 11 24H2+):** Open `eq-selector`, click the device name, tick **Troubleshooting options**, try **`Install as SFX/EFX`** (or `SFX/MFX`), apply, and reboot.
- **Equalizer APO error log (Admin prompt):**
  ```powershell
  Get-Content "C:\Windows\ServiceProfiles\LocalService\AppData\Local\Temp\EqualizerAPO.log"
  ```

## Uninstall
From an Administrator PowerShell prompt:
```powershell
.\uninstall.ps1
```
Restores `config.txt` from backup, deletes `eq-profiles\`, and removes the `eq-*` helper block from your PowerShell profile(s).
