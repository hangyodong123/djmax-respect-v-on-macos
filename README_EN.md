[🇰🇷 한국어](README.md) | **🇺🇸 English**

# DJMAX Mac Launcher

![DJMAX Mac Launcher Main Screen](docs/img/launcher-main.png)

| Precision Sync Calibrator (Multi-Song Pooled Zero-Point) | Timing Offset & Accuracy Report (`ms`) |
|---|---|
| ![Multi-Song Pooled Zero-Point Calibrator](docs/img/sync-calibrator-pooled.png) | ![Precision Sync Analysis Report](docs/img/sync-calibrator-result.png) |

A free, open-source launcher for playing [DJMAX RESPECT V](https://store.steampowered.com/app/960170/DJMAX_RESPECT_V/) on Apple Silicon Macs (M1 to M4) with low-latency audio, stable high-FPS scrolling, and consistent rhythm-game judgment.

> [!IMPORTANT]
> Launches strictly through official Steam. Game binaries and anti-cheat modules are never modified. Only macOS host settings and the open-source stack (`Wine`, `DXMT`, `MacCoreASIO`) are optimized.

---

## Key Features

| Area | General Tools (CrossOver, Parallels, etc.) | DJMAX Mac Launcher |
|---|---|---|
| **Audio Latency (ASIO)** | Delayed key sounds and clock drift over longer tracks | Built-in **MacCoreASIO** selectable directly in `F10 > SOUND` (plays alongside Discord and YouTube) |
| **Frame Pacing** | Notifications, HDR switching, and BGA load cause micro-stutters | Blocks compositing interruptions for steady **240fps / 400fps** Direct scanout with hardware-accelerated BGA |
| **Input & Judgment** | IME glitches, App Nap, and Steam background CPU load | Direct fastpath for normal keys and Left/Right Shift, auto-locked English (`ABC`) input, Steam helpers isolated to E-cores |
| **Sync Calibrator** | Manual trial-and-error whenever switching speakers, earphones, or monitors | Measures per-note `ms` offset during play to recommend optimal timing and auto-converts saved profiles when switching outputs or buffers |

---

## Gameplay Verification

![Real macOS In-Game Gameplay Demo](docs/img/gameplay-demo.gif)

| Cross Destiny (feat. Moreen) (4B SC 5) | To. Jealousy (feat. uyu) (4B SC 9) |
|---|---|
| ![Cross Destiny 4B SC 5 100.00% PERFECT PLAY](docs/img/result-cross-destiny-pp.jpg) | ![To. Jealousy 4B SC 9 99.96% MAX COMBO](docs/img/result-to-jealousy.jpg) |

| 섈로우 킵 보스 \~RVNBAEK Remix\~ (4B SC 11) | 백야 \~Kapoo Remix\~ (4B SC 12) |
|---|---|
| ![섈로우 킵 보스 RVNBAEK Remix 4B SC 11 99.96% MAX COMBO](docs/img/result-shallow-keep-boss.jpg) | ![백야 Kapoo Remix 4B SC 12 99.91% MAX COMBO](docs/img/result-white-night.jpg) |

| PARALLAX TRACE (feat. H1AH) (4B SC 12) | INTEGRAL ELEMENT (4B SC 14) |
|---|---|
| ![PARALLAX TRACE 4B SC 12 99.93% MAX COMBO](docs/img/result-parallax-trace.jpg) | ![INTEGRAL ELEMENT 4B SC 14 99.52% MAX COMBO](docs/img/result-integral-element.jpg) |

- **Tested Machine**: MacBook Pro (M4 Pro / macOS 14+, supports M1 to M4 Apple Silicon)
- **Built-In Display (120Hz + Built-In Speakers)**: 42-minute continuous play held **239.8 to 240.0 FPS** with no stutters or thermal throttling
- **External Monitor (165Hz + Wired Earphones)**: `Unlimited` Windowed held ~**400 FPS** Direct (`p99 3.79ms`), calibrated to **`+18`** with the Sync Calibrator

---

## Quick Start

**Requirements**: Apple Silicon Mac (M1 to M4), macOS 14.0+, official Steam copy of DJMAX RESPECT V

1. Download **DJMAX-Launcher-v0.2.9.dmg** from [GitHub Releases](https://github.com/hangyodong123/djmax-respect-v-on-macos/releases/latest) and drag **DJMAX Launcher.app** into **Applications**.
2. Open the app and click through in order:
   - **One-Click Engine Install** → **One-Click Steam Install** → install game in **Open Steam** → **Launch DJMAX RESPECT V**
3. Low on internal SSD space? Use **Change Storage Folder (External SSD)...** inside the launcher.

> [!TIP]
> **Upgrading an existing installation**: Quit DJMAX and Steam completely before replacing the app, then click **엔진 업데이트** (Update Engine) once if shown. Installed games and saved calibration profiles stay intact. ([Release notes](CHANGELOG.md))

> [!NOTE]
> Because this is a free unsigned open-source app, macOS Gatekeeper may warn on first launch. Click **System Settings > Privacy & Security > Open Anyway**, or run once in Terminal:
> ```bash
> xattr -cr "/Applications/DJMAX Launcher.app"
> ```

### In-game song pack purchases

1. Open Steam from the launcher. Enable the Steam Overlay under **Settings → In Game** and **Library → DJMAX RESPECT V → Properties → General**, then select **Steam → Exit**.
2. In the bottom bar, click **Steam 결제용 열기** (Open Steam for purchases) to the left of **Steam 열기** and confirm. This allows the overlay for this Steam session only. Launching the game does not authorize a transaction.
3. Check the overlay with `Shift+Tab` (default) in the game. Review and authorize purchases in Steam.
4. After the game exits, the launcher asks the checkout Steam client to exit. If Steam remains open, exit it manually. The next normal game launch blocks the overlay again.

The launcher leaves your Steam settings and Wine registry intact. Use normal launches for gameplay and calibration. Overlay availability can vary with Steam and Wine. If you have the v0.2.7 engine, update only the app.

<details>
<summary><b>🛠 Build From Source (For Developers, Requires Homebrew)</b></summary>

<br>

```bash
git clone https://github.com/hangyodong123/djmax-respect-v-on-macos.git
cd djmax-respect-v-on-macos
chmod +x scripts/package-app.sh scripts/install-engine.sh scripts/build-custom-engine.sh
./scripts/package-app.sh
cp -R "dist/DJMAX Launcher.app" "/Applications/DJMAX Launcher.app"
./scripts/install-engine.sh
./scripts/build-custom-engine.sh
```

</details>

---

## Recommended Settings

Frame cap and Judgment Timing vary depending on your display refresh rate and audio output latency:

| Category | Built-In Setup (120Hz ProMotion + Built-In Speakers) | Desk Setup (External 144Hz+ Monitor + Wired Earphones) |
|---|---|---|
| **Audio Latency** | `~18–27 ms` (`MacCoreASIO 64`) | `~4–5.5 ms` (`MacCoreASIO 64`) |
| **DISPLAY (`F10`)** | `Windowed`, 16:9 (`1280×720`–`1920×1080`), Anti-Aliasing `Off`, **`120`** or **`240 fps`** | `Windowed`, 16:9 Windowed, Anti-Aliasing `Off`, **`Unlimited`** or **`240 fps`** |
| **SOUND (`F10`)** | `[ASIO] DJMAX Mac CoreASIO`, Buffer `Min (64)`, Background Sound `OFF` | Same |
| **CONTROL (`F10`)** | `Input Rate 1000 (1ms)`, Vibration `OFF` | Same |
| **GAME (`F10`)** | `BGA OFF` (or `ON`), Opening `OFF`, **Judgment Timing `+2`** (example), Note Output `0ms` | `BGA OFF` (or `ON`), Opening `OFF`, **Judgment Timing `+18`** (example), Note Output `0ms` |

> [!TIP]
> Optimal Judgment Timing varies by earphones, display, and personal timing. Treat the numbers above as examples and calibrate your exact setup with the **Sync Calibrator** below.

<details>
<summary><b>📸 View In-Game Settings Screenshots (DISPLAY / GAME / SOUND / CONTROL)</b></summary>

<br>

| DISPLAY SETTING | GAME SETTING |
|---|---|
| ![DISPLAY SETTING](docs/img/setting-display.jpg) | ![GAME SETTING](docs/img/setting-game.jpg) |

| SOUND SETTING | CONTROL SETTING |
|---|---|
| ![SOUND SETTING](docs/img/setting-sound.jpg) | ![CONTROL SETTING](docs/img/setting-control.jpg) |

</details>

---

## Precision Sync Calibrator

Switching from MacBook built-in speakers to wired earphones or an external monitor shifts audio and display timing enough to throw off your previous Judgment Timing. Click **Sync Calibrator** in the launcher header to measure exact per-note `ms` timing error in the background without adding a game overlay.

> [!NOTE]
> The 2-step boundary calibration and Auto-Center workflow are inspired by [DmJudge](https://github.com/rne123/DmJudge), implemented natively for macOS (Swift) with permission from the original author.

| 1. Grant Permissions (One-Time) | 2. Gear & Judgment Line Auto-Detect | 3. Step 1: Baseline (`B₀`) Locked |
|---|---|---|
| ![Permission Setup Gate](docs/img/sync-calibrator-permissions.png) | ![Gear and Judgment Line Auto-Detect](docs/img/sync-calibrator-gear.jpg) | ![Step 1 Baseline Calibration Locked](docs/img/sync-calibrator-baseline.png) |

1. **Grant Permissions (One-Time)**: Allow macOS `Screen Recording` and `Input Monitoring` permissions in the **Sync Calibrator** sheet and reopen the launcher.
2. **Gear, Judgment Line & Key Setup**: Select your button mode (`4B/5B/6B/8B`) and lane keys (`DFJK` / `DFKL`, etc.), then click **Capture Game Snapshot → Auto-Detect Gear & Judgment Line** on a gameplay screen. *(Wait until the opening key-guide disappears for clean detection.)*
3. **Step 1 — Per-Display Baseline (`B₀`) Calibration**: Turn in-game `FAST/SLOW` ON, pick an easy chart (`MX 10` or below), and play **1 song slightly fast (`20+ FAST`) followed by 1 song slightly slow (`20+ SLOW`)** in one session.
   - *If you don't know your ideal timing yet, mute game audio during Step 1 and visually hit slightly above (FAST) and below (SLOW) the yellow judgment line.*
4. **Step 2 — Auto-Center & Multi-Song Pooled Zero-Point**: Turn in-game `FAST/SLOW` OFF and play at your normal difficulty. Save directly when within `±5ms`, or accumulate **2 to 5 different songs** to average out per-song chart variance into one pooled zero-point. *(Saved profiles automatically convert audio latency deltas at `1ms` per step when switching outputs or buffers.)*

> **Using multiple displays**  The launcher stores the judgment line and `B₀` by macOS display identifier and maximum refresh rate. A short identifier distinguishes matching models. For first-time migration of a name-only profile, connect only the original screen if multiple displays have the same name. If an adapter does not provide a unique identifier, moving ports may create a new screen entry. Confirm the line and run Step 1 on each new screen. **이 화면 눈금 초기화** resets only the current screen’s baseline and leaves saved timing values intact.
>
> **현재 값 저장** saves the timing for the current audio device and display. The launcher loads the corresponding baseline and timing recommendation when you switch screens. Set the in-game judgment timing manually under **F10 → GAME**.

---

## Additional Guides

<details>
<summary><b>🍎 macOS Checklist & Focus Mode Automation</b></summary>

<br>

- **Low Power Mode OFF**: Turn off in `System Settings > Battery` to keep 120Hz ProMotion active.
- **Sticky Keys & Slow Keys OFF**: Turn off in `System Settings > Accessibility > Keyboard` for clean Shift side-track inputs.
- **Background windows** — In Advanced Settings, enable **게임 실행 시 다른 앱 창 숨기기** to reveal **게임 복귀 시 다시 연 앱도 숨기기**. The latter is off by default. Enable it before opening Steam to hide apps you switched to when you return to the game. This hides all windows of each affected app across displays. It skips purchase sessions on return. Builds, downloads, or video playback may continue in hidden apps.
- **Automatic Do Not Disturb (Apple Shortcuts)**: Create two 1-action shortcuts in the **Shortcuts** app and enable Focus Mode Automation in Advanced Settings:
  1. `DJMAX 방해금지 켜기` → **Set Focus** → Turn **Do Not Disturb On** until **Turned Off**
  2. `DJMAX 방해금지 끄기` → **Set Focus** → Turn **Do Not Disturb Off**

</details>

<details>
<summary><b>⚙️ Technical Details (4 Wine Patches, MacCoreASIO, CLI)</b></summary>

<br>

#### Custom CrossOver 26.3.0 Wine Patches (`scripts/patches/`)
- `01-winecoreaudio-lowlatency-period.patch`: Lowers Wine audio period floor (`5~10ms`) down to `DJMAX_AUDIO_PERIOD_FRAMES` (`0.67~2.67ms`)
- `02-kernelbase-steam-inproc-gpu.patch`: Appends `--in-process-gpu` to `steamwebhelper.exe` to fix black Steam windows under DXMT
- `03-mfplat-dxmt-bga-video.patch`: Fixes Unity 6 `VideoPlayer` DXGI path for hardware Apple VideoToolbox BGA playback (`GPU < 1ms`)
- `04-winemac-raw-key-fastpath.patch`: Direct fastpath for normal keys and Left/Right Shift, cached IME state, and in-process `NSActivityLatencyCritical`

#### Audio, Display & Process Isolation
- **DXMT**: `d3d11.preferredMaxFrameRate=0` and `dxgi.forceSDR=True` are the recommended settings. Check the actual presentation mode in the Metal HUD
- **MacCoreASIO (`driver/maccoreasio/`)**: Expanded lock-free SPSC ring buffer (handles large 4096-frame callbacks cleanly), unified `mach_continuous_time` clock, pre-start priming, underrun resync
- **WatchdogGuard**: Prioritizes game and `wineserver` on P-cores, checks for new `steamwebhelper` processes every 20 seconds and lowers their scheduling priority, and auto-restores macOS settings on exit or crash

#### CLI Diagnostics (`djmax-cli`)

Only one launcher or CLI process can manage a game session at a time. Read-only diagnostics remain available during gameplay.

```bash
CLI="/Applications/DJMAX Launcher.app/Contents/Resources/djmax-cli"

"$CLI" doctor        # Check engine, CoreAudio latency, disk space, accessibility keys
"$CLI" audio-probe   # Measure active output device buffer & stream latency (ms)
"$CLI" hud-report    # Analyze Metal HUD frame intervals (p50/p95/p99/p99.9/max)
"$CLI" hud-report --hz 165  # Compare Present intervals and paired GPU times with a fixed 165 Hz display
"$CLI" recover       # Manually restore macOS audio & input settings after a crash
```

Use the fixed monitor refresh rate for `--hz`. The command reads an existing log after gameplay. Long Present intervals can include menus and loading and do not measure missed display refreshes. Check `Direct` or `Composited` separately at the top of the HUD while playing.

</details>

<details>
<summary><b>❓ FAQ & Complete Uninstall</b></summary>

<br>

- **Q. Why Windowed mode instead of Fullscreen?**
  On macOS, Windowed mode with hidden background apps and no external frame cap delivered the lowest latency and cleanest pacing.
- **Q. Is 32 Samples always better than 64 Samples?**
  The difference is under `0.7ms`. Keep `64 Samples` for stability, and connect **wired earphones or a USB DAC** first for a much larger latency drop (~14ms vs built-in speakers).
- **Q. Settings remained after a crash.**
  Reopen the launcher or run `djmax-cli recover` to restore your original macOS audio and input settings.

#### Complete Uninstall
1. Remove `/Applications/DJMAX Launcher.app`
2. Remove `~/Library/Application Support/DJMAXMac` (plus your external SSD game folder if used)

</details>

---

## Bug Reports & Contributions

Open an [Issue](https://github.com/hangyodong123/djmax-respect-v-on-macos/issues) or [Pull Request](https://github.com/hangyodong123/djmax-respect-v-on-macos/pulls) for bug reports, M1/M2/M3 feedback, or suggestions.

---

## License, References & Disclaimer

- Launcher UI, host optimizer, CLI (`Sources/`, `Tests/`): **MIT License** ([LICENSE](LICENSE))
- Wine patches and `MacCoreASIO` driver (`scripts/patches/`, `driver/maccoreasio/`): **LGPL-2.1-or-later** ([LICENSE-LGPL-2.1](LICENSE-LGPL-2.1))
- Sync Calibrator Reference: [DmJudge](https://github.com/rne123/DmJudge) (2-step boundary calibration and Auto-Center workflow inspired by DmJudge, natively implemented for macOS with permission from the original author)
- All rights to *DJMAX RESPECT V* game content and assets belong to NEOWIZ and Rocky Studio.
- This is an unofficial open-source project unaffiliated with NEOWIZ, Rocky Studio, CodeWeavers, Valve, or Steinberg. All product names and trademarks belong to their respective owners.
