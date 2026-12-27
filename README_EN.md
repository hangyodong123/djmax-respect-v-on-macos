[🇰🇷 한국어](README.md) | **🇺🇸 English**

# DJMAX Mac Launcher

| Main Launcher Window | Built-in 120fps Precision Sync Calibrator |
|---|---|
| ![DJMAX Mac Launcher Main Screen](docs/img/launcher-main.png) | ![Precision Sync Calibrator Report](docs/img/sync-calibrator-result.png) |

A free, open-source dedicated launcher built to play [DJMAX RESPECT V](https://store.steampowered.com/app/960170/DJMAX_RESPECT_V/) smoothly on Apple Silicon Macs (M1 to M4) with low-latency audio, stable 240–400fps frame pacing, and consistent rhythm-game judgment.

> [!IMPORTANT]
> Launches strictly through the official Steam client. Game binaries and anti-cheat modules are never modified. Only macOS host settings and the open-source compatibility stack (`Wine`, `DXMT`, `MacCoreASIO`) are optimized.

---

## Why Use This Instead of CrossOver or Virtual Machines?

General tools like CrossOver, Sikarugir, or Parallels can boot DJMAX, but rhythm games demand **low key-sound latency, tear-free note scrolling, and consistent chord judgment**. This launcher focuses exclusively on DJMAX RESPECT V and optimizes three core areas:

| Core Area | General Tools (CrossOver, Parallels, etc.) | DJMAX Mac Launcher |
|---|---|---|
| **Audio Latency (ASIO)** | Default audio layers add delay and drift out of sync over longer tracks | Built-in **MacCoreASIO** native CoreAudio ASIO driver selectable directly in `F10 > SOUND`. Lowers key-sound delay (64 samples) and locks audio clock sync until the end of the song without muting Discord or YouTube |
| **Refresh Rate & Note Scroll** | Notifications, HDR switching, window compositing, and BGA load cause subtle micro-stutters | Disables frame-cap back-pressure and HDR compositing, auto-hides background apps, and toggles Do Not Disturb. Runs steadily at **120fps / 240fps** in Windowed mode with Apple hardware-accelerated BGA playback |
| **Key Input & Judgment** | IME switching, key-hold popups, macOS App Nap, and Steam background load cause inconsistent judgment | Direct fastpath for normal keys and independent Left/Right Shift (side tracks), auto-locked English (`ABC`) input on focus, App Nap disabled, and Steam web helpers isolated to E-cores |
| **Precision Sync Calibrator** | Switching between speakers, wired earphones, and external monitors forces manual guesswork | Built-in **Precision Sync Calibrator** measures real per-note `ms` offset and FAST/SLOW balance during play (no in-game overlay) to recommend your exact Judgment Timing and remembers per-device profiles with automatic `1ms` latency conversion |

---

## Real Gameplay Verification

Tested extensively on Apple Silicon across both the built-in MacBook setup and an external 165Hz monitor + wired earphones desk setup:

![Real macOS In-Game Gameplay Demo](docs/img/gameplay-demo.gif)

| Cross Destiny (feat. Moreen) (4B SC 5) | BORDERLINE (4B SC 7) |
|---|---|
| ![Cross Destiny 4B SC 5 100.00% PERFECT PLAY](docs/img/result-cross-destiny-pp.jpg) | ![BORDERLINE 4B SC 7 99.99% MAX COMBO](docs/img/result-borderline.jpg) |

| Aria (feat. DIEIN) (4B SC 10) | To. Jealousy (feat. uyu) (4B SC 9) |
|---|---|
| ![Aria 4B SC 10 99.97% MAX COMBO](docs/img/result-aria.jpg) | ![To. Jealousy 4B SC 9 99.95% MAX COMBO](docs/img/result-to-jealousy.jpg) |

| Eternalize (4B SC 10) | PARALLAX TRACE (feat. H1AH) (4B SC 12) |
|---|---|
| ![Eternalize 4B SC 10 99.93% MAX COMBO](docs/img/result-eternalize.jpg) | ![PARALLAX TRACE 4B SC 12 99.75% MAX COMBO](docs/img/result-parallax-trace.jpg) |

- **Verified Machine**: MacBook Pro (Apple M4 Pro, 48GB). Designed for all Apple Silicon Macs (`M1` to `M4`, `macOS 14.0+`); community reports on M1/M2/M3 are welcome via Issues.
- **Built-In Setup (42-Min Continuous Benchmark)**: Built-in 120Hz ProMotion + Built-in Speakers (`18.0ms`) + External Keyboard held **239.8 to 240.0 FPS** (`Windowed 1800 × 1013`) with zero thermal throttling or frame drops.
- **Desk Setup (External 165Hz + Wired Earphones)**: External 165Hz Monitor + 3.5mm Wired Earphones (`4.0ms`) + External Keyboard held **~400 FPS Direct** (`Unlimited`, frame interval p99 `3.79ms`).
- **Sync Calibrator Validation (13,422 Notes)**: Switching from built-in speakers (`+2`) to wired earphones (`-14ms` lower audio latency) shifted judgment heavily FAST; the built-in calibrator converged cleanly to **`+20`** across 11 songs (`13,422` notes), lifting `Crazy` (`98.82% -> 99.87%`) and `Rush` (`99.34% -> 99.86%`) and enabling `BORDERLINE 99.99%` and `Cross Destiny 100.00% PERFECT PLAY`.

---

## Built-In Precision Sync Calibrator (Why We Built It)

Initially, playing on the **MacBook built-in 120Hz display + built-in speakers (`18.0ms`) + external keyboard** felt dialed-in at in-game `Judgment Timing +2`. However, switching to an **external 165Hz monitor + 3.5mm wired earphones (`4.0ms`) + external keyboard** dropped audio delay by ~14ms and changed display pacing, causing constant FAST hits under the old setting.

To eliminate guesswork whenever you swap earphones, DACs, speakers, or monitors, we built a **native zero-overlay 120fps Precision Sync Calibrator** directly into the launcher:

- **Zero-Overlay 120fps Tracking**: Uses native `ScreenCaptureKit`, `CGEventTap`, and Apple `Vision` OCR without drawing any overlay over the game (keeping `Direct` scanout intact) to measure exact per-note `ms` offset and in-game `FAST`/`SLOW` ratios.
- **Cumulative Convergence & Per-Device `1ms` Auto-Conversion**: Averages across 3 consecutive songs to cancel chart-to-chart variance, accumulates note-weighted multi-session history so one device converges to a single rock-solid number, and automatically converts CoreAudio hardware latency deltas (`1ms` per step) when you switch output devices.

### How to Use (30-Second One-Time Setup)

| Step 1: One-Click Gear & Judgment Line Auto-Detect | Step 2: 3-Song Measurement & Precision Sync Report |
|---|---|
| ![Gear and Judgment Line Auto-Detect](docs/img/sync-calibrator-gear.jpg) | ![Precision Sync Analysis Report](docs/img/sync-calibrator-result.png) |

1. Click **Sync Calibrator** in the launcher header, grant macOS `Screen Recording` and `Input Monitoring` permissions once, and reopen the launcher.
2. Pick your button mode and lane keys (e.g. `DFJK` / `DFKL`), then click **Capture Game Snapshot -> Auto-Detect Gear & Judgment Line** on a gameplay screen.
3. Match the **Current DJMAX Timing** stepper to your in-game value, click **Start Precision Calibration**, play **3 different songs back-to-back**, and click **Stop & Analyze** (enable in-game `FAST/SLOW` display).
4. Apply the recommended value in-game and save it as your device profile. (If you forgot to update the stepper before playing, you can adjust it directly on the result card for instant recalculation.)

---

## Quick Start (One-Click Install)

**Requirements**: Apple Silicon Mac (`M4 Pro` verified / `M1` to `M3` supported via shared Apple Silicon stack), `macOS 14.0+`, official Steam copy of `DJMAX RESPECT V`

### Option 1. Download Ready-to-Run App (Recommended, No Terminal Build)

1. Download **`DJMAX-Launcher-v0.1.0.dmg`** from [GitHub Releases](https://github.com/hangyodong123/djmax-respect-v-on-macos/releases/latest).
2. Open the DMG and drag **`DJMAX Launcher.app`** into your **`Applications`** folder.
3. Open **`DJMAX Launcher.app`** and click:
   - **Step 1: One-Click Engine Install** (automatically downloads and verifies the custom Wine + DXMT + MacCoreASIO engine)
   - **Step 2: One-Click Steam Install** → log in via **Open Steam** and install DJMAX RESPECT V
   - **Launch DJMAX RESPECT V**

> [!NOTE]
> Because this is a free, unsigned open-source app, macOS Gatekeeper may show a warning on first launch. Open **System Settings > Privacy & Security > Open Anyway**, or run once in Terminal:
> ```bash
> xattr -cr "/Applications/DJMAX Launcher.app"
> ```

> [!TIP]
> Running low on internal SSD space? Click **Change Storage Folder (External SSD)...** inside the launcher to keep the Steam game library on an external SSD.

<details>
<summary><b>🛠 Option 2. Build From Source (For Developers, Requires Homebrew)</b></summary>

<br>

```bash
# 1. Clone and package the macOS launcher app
git clone https://github.com/hangyodong123/djmax-respect-v-on-macos.git
cd djmax-respect-v-on-macos
chmod +x scripts/package-app.sh scripts/install-engine.sh scripts/build-custom-engine.sh
./scripts/package-app.sh
cp -R "dist/DJMAX Launcher.app" "/Applications/DJMAX Launcher.app"

# 2. Install pinned baseline Wine Staging (11.23) + DXMT (v0.81)
./scripts/install-engine.sh

# 3. Compile custom low-latency engine + MacCoreASIO (~5 min)
./scripts/build-custom-engine.sh
```

</details>

---

## Recommended Settings (Built-In vs External Monitor + Wired Earphones)

Frame cap and Judgment Timing should be tailored to your display refresh rate and audio output latency:

| Category | Built-In MacBook Setup (120Hz ProMotion + Built-In Speakers + External Keyboard) | Desk Setup (External 165Hz Monitor + Wired Earphones + External Keyboard) |
|---|---|---|
| **Effective Audio Latency** | ~`18.0 ms` (`MacCoreASIO 64 Samples`) | ~`4.0 ms` (`MacCoreASIO 64 Samples`, ~14ms lower) |
| **DISPLAY (`F10`)** | `Windowed`, `1800 × 1013`, Anti-Aliasing `Off`, **`240 fps`** | `Windowed`, Anti-Aliasing `Off`, **`Unlimited`** (~400 FPS Direct) |
| **SOUND (`F10`)** | `[ASIO] DJMAX Mac CoreASIO`, Buffer `Min (64)`, Background Sound `OFF` | Same (`[ASIO] DJMAX Mac CoreASIO`, Buffer `Min (64)`) |
| **CONTROL (`F10`)** | `Input Rate 1000 (1ms)`, Vibration `OFF` | Same (`Input Rate 1000 (1ms)`, Vibration `OFF`) |
| **GAME (`F10`)** | `BGA OFF` (or `ON`), Opening Movie `OFF`, **Judgment Timing `+2`**, Note Output `0ms` | `BGA OFF` (or `ON`), Opening Movie `OFF`, **Judgment Timing `+20`**, Note Output `0ms` |

> [!TIP]
> The Judgment Timing values above (`+2` / `+20`) are real verified examples for those specific setups. Run one 3-song measurement in **Sync Calibrator** to dial in the exact number for your own speakers, earphones, DAC, and monitor.

<details>
<summary><b>📸 View Verified In-Game Settings Screenshots (DISPLAY / GAME / SOUND / CONTROL)</b></summary>

<br>

| DISPLAY SETTING | GAME SETTING |
|---|---|
| ![DISPLAY SETTING](docs/img/setting-display.jpg) | ![GAME SETTING](docs/img/setting-game.jpg) |

| SOUND SETTING | CONTROL SETTING |
|---|---|
| ![SOUND SETTING](docs/img/setting-sound.jpg) | ![CONTROL SETTING](docs/img/setting-control.jpg) |

</details>

---

## Detailed Guides (Click to Expand)

<details>
<summary><b>🍎 macOS Checklist & Focus Mode (Do Not Disturb) Automation</b></summary>

<br>

- **Low Power Mode OFF**: Turn off in `System Settings > Battery`, otherwise ProMotion drops from 120Hz to 60Hz.
- **Sticky Keys & Slow Keys OFF**: Turn off in `System Settings > Accessibility > Keyboard` so rapid Shift side-track presses never trigger system dialogs.
- **Automatic Do Not Disturb (Apple Shortcuts)**: Even a single notification banner can break direct display presentation and cause a brief frame hitch. Create two 1-action shortcuts in the macOS **Shortcuts** app so Focus Mode toggles automatically when the game starts and exits:
  1. Shortcut name `DJMAX 방해금지 켜기` → Action: **Set Focus** → Turn **Do Not Disturb On** until **Turned Off**
  2. Shortcut name `DJMAX 방해금지 끄기` → Action: **Set Focus** → Turn **Do Not Disturb Off**
  3. Enable the **Focus Mode Automation** toggle inside the launcher's Advanced Settings.

</details>

<details>
<summary><b>⚙️ Technical Architecture (4 Custom Wine Patches, MacCoreASIO, CLI Diagnostics)</b></summary>

<br>

#### Custom CrossOver 26.3.0 Open-Source Wine Patches (`scripts/patches/`)
- `01-winecoreaudio-lowlatency-period.patch`: Lowers stock Wine's fixed `5~10ms` audio period floor down to `DJMAX_AUDIO_PERIOD_FRAMES` (`0.67~2.67ms`).
- `02-kernelbase-steam-inproc-gpu.patch`: Appends `--in-process-gpu` to `steamwebhelper.exe` at spawn time to fix black Steam UI windows under DXMT without touching Steam binaries.
- `03-mfplat-dxmt-bga-video.patch`: Routes Unity 6 `VideoPlayer` away from unimplemented DXGI shared handles so Apple VideoToolbox decodes full-color BGA video in hardware (`GPU < 1ms`).
- `04-winemac-raw-key-fastpath.patch`: Dispatches key and Left/Right Shift events directly to `WineWindow`, caches macOS IME state atomically, and activates `NSActivityLatencyCritical` inside the game process to disable App Nap and timer coalescing.

#### Audio, Display & Process Isolation
- **DXMT Direct Presentation**: Explicitly passes `d3d11.preferredMaxFrameRate=0` and `dxgi.forceSDR=True` to avoid Metal presentation back-pressure and HDR compositing.
- **MacCoreASIO (`driver/maccoreasio/`)**: Clean-room Win64 ASIO 2.3 COM driver bridged to CoreAudio real-time threads via lock-free SPSC ring buffers, unified `mach_continuous_time` clock alignment, pre-start buffer priming, and underrun resynchronization.
- **WatchdogGuard**: Prioritizes `DJMAX RESPECT V.exe` and `wineserver` on Apple Silicon P-cores, isolates `steamwebhelper.exe` to E-cores, and automatically restores macOS audio/IME settings even after unexpected crashes.

#### CLI Diagnostics (`djmax-cli`)
```bash
CLI="/Applications/DJMAX Launcher.app/Contents/Resources/djmax-cli"

"$CLI" doctor        # Inspect engine, CoreAudio latency, disk space, accessibility keys
"$CLI" audio-probe   # Measure active output device buffer & hardware/stream latency (ms)
"$CLI" hud-report    # Analyze Metal HUD frame intervals (p50/p95/p99/p99.9/max) after play
"$CLI" recover       # Manually restore macOS audio & input settings after an abnormal exit
```

</details>

<details>
<summary><b>❓ FAQ & Complete Uninstall</b></summary>

<br>

#### Frequently Asked Questions
- **Q. Does this work on M1, M2, and M3 Macs as well?**
  Yes. Any Apple Silicon Mac (`M1` to `M4`) running `macOS 14.0+` is supported. Fanless Air models automatically default to a safe `128 Samples` buffer, and `120 fps` + `BGA OFF` is recommended on 8GB RAM or 60Hz models.
- **Q. Why Windowed mode with Unlimited refresh rate instead of Fullscreen?**
  On macOS, external DXMT frame caps or overlapping windows force WindowServer compositing, adding display latency. Windowed mode with hidden background apps and no external cap produced the lowest latency and cleanest pacing.
- **Q. Is 32 Samples always better than 64 Samples?**
  The difference between 64 and 32 samples is under `0.7ms`, while built-in MacBook speakers alone add ~`14ms` of DSP latency. Keep `64 Samples` for stability, and connect wired headphones or a USB DAC first if you want a major latency drop.

#### Complete Uninstall
Remove these two paths to completely uninstall the launcher, engine, bottle, and settings:
1. Launcher app: `/Applications/DJMAX Launcher.app`
2. Engine, bottle, and config data: `~/Library/Application Support/DJMAXMac` (plus your external SSD folder if configured)

</details>

---

## Bug Reports & Contributions

If you run into issues (especially on M1/M2/M3 Macs or specific audio interfaces) or have improvement ideas, feel free to open an [Issue](https://github.com/hangyodong123/djmax-respect-v-on-macos/issues) or [Pull Request](https://github.com/hangyodong123/djmax-respect-v-on-macos/pulls).

---

## License & Disclaimer

- Launcher UI, host optimizer, CLI (`Sources/`, `Tests/`): **MIT License** ([LICENSE](LICENSE))
- Wine patches and `MacCoreASIO` driver (`scripts/patches/`, `driver/maccoreasio/`): **LGPL-2.1-or-later** ([LICENSE-LGPL-2.1](LICENSE-LGPL-2.1))
- All rights to *DJMAX RESPECT V* game content and assets belong to NEOWIZ and Rocky Studio.
- This is an unofficial open-source project with no affiliation or endorsement from NEOWIZ, Rocky Studio, CodeWeavers, Valve, or Steinberg. All product names and trademarks belong to their respective owners.
