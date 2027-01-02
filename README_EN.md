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
| **Frame Pacing** | Notifications, HDR switching, and BGA load can cause micro-stutters | Hides other windows, automates Do Not Disturb, and supports hardware-accelerated BGA playback |
| **Input & Judgment** | IME glitches, App Nap, and Steam background CPU load | Direct fastpath for normal keys and Left/Right Shift, auto-locked English (`ABC`) input, Steam helpers isolated to E-cores |
| **Sync Calibrator** | Manual trial-and-error whenever switching speakers, earphones, or monitors | Measures timing offsets during play and lets you compare saved timing with a latency estimate for new outputs |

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

1. Download **DJMAX-Launcher-v0.2.11.dmg** from [GitHub Releases](https://github.com/hangyodong123/djmax-respect-v-on-macos/releases/latest), open it and drag **DJMAX Launcher.app** into **Applications**.
2. Open the app and click through in order:
   - **One-Click Engine Install** → **One-Click Steam Install** → install game in **Open Steam** → **Launch DJMAX RESPECT V**
3. Low on internal SSD space? Use **Change Storage Folder (External SSD)...** inside the launcher.

> [!TIP]
> **To update**, quit DJMAX, Steam and the launcher before replacing the app. For custom engines v0.2.0 and v0.2.7, click **엔진 업데이트** (Update Engine) once in the new launcher to install v0.2.11. If Steam is still running in the background, exit it from its menu and retry. Installed games and saved calibration profiles stay intact. ([Release notes](CHANGELOG.md))

> [!NOTE]
> The public build is ad hoc signed. macOS Gatekeeper may warn on first launch. Click **System Settings > Privacy & Security > Open Anyway**, or run once in Terminal:
> ```bash
> xattr -cr "/Applications/DJMAX Launcher.app"
> ```

### In-game song pack purchases

1. Open Steam from the launcher. Enable the Steam Overlay under **Settings → In Game** and **Library → DJMAX RESPECT V → Properties → General**, then select **Steam → Exit**.
2. In the bottom bar, click **Steam 결제용 열기** (Open Steam for purchases) to the left of **Steam 열기** and confirm. This allows the overlay for this Steam session only. Launching the game does not authorize a transaction.
3. Check the overlay with `Shift+Tab` (default) in the game. Review and authorize purchases in Steam.
4. After the game exits, the launcher asks the checkout Steam client to exit. If Steam remains open, exit it manually. The next normal game launch blocks the overlay again.

The launcher leaves your Steam settings and Wine registry intact. Use normal launches for gameplay and calibration. Overlay availability can vary with Steam and Wine.

<details>
<summary><b>🛠 Build From Source (For Developers, Requires Homebrew)</b></summary>

<br>

```bash
git clone https://github.com/hangyodong123/djmax-respect-v-on-macos.git
cd djmax-respect-v-on-macos
brew install mingw-w64  # Build the window positioning helper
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

### Example advanced settings

These settings are in use on a MacBook Pro with an M4 Pro and an external 165 Hz monitor. Select **자동 최적 모드** (Auto) and expand **고급 설정** (Advanced Settings). The automatic buffer size and frame cap depend on your Mac and Low Power Mode.

![Advanced Settings with window centering, app selection, Do Not Disturb, MacCoreASIO at 64 samples and no DXMT cap](docs/img/launcher-advanced.png)

| Section | Setting | Example value |
|---|---|---|
| Convenience | Center game window · Ask which apps to quit · Hide other windows at launch | **On** |
| | Hide reopened apps when returning to the game | **Off** |
| | Auto-hide the menu bar during gameplay | **Optional** · Requires a compatible driver |
| | Automate Do Not Disturb | **On** · [Requires two Shortcuts](#additional-guides) |
| Engine and sound | Engine track | DJMAX Custom Low-Latency |
| | Audio backend and buffer | MacCoreASIO direct · Ultra Low **64 samples** |
| | Lock the sample rate to 48,000 Hz | **On** |
| Keyboard, rendering and debugging | DXMT frame limit | **Unlimited** |
| | Lock ABC input and disable press-and-hold · Keyboard input fast path | **On** |
| | Force SDR · Start in Windowed mode on initial setup · VideoToolbox BGA acceleration · Lightweight Steam | **On** |
| | Metal Performance HUD | **Off** during play · Enable for frame diagnostics |

### If notes stutter during play

**If notes briefly stutter at the start of each minute**, try Advanced Settings → Convenience → **게임 중 메뉴 막대 자동 숨기기** (Auto-hide the menu bar during gameplay). This can reduce frame delays when the clock and status icons refresh. It requires the custom engine with [patch 06](scripts/patches/README.md).

Compare `Unlimited` and `240 fps` on the same song under **F10 → DISPLAY**. If stutter persists or the notes leave a more noticeable trail at `240 fps`, keep `Unlimited`. Leave the launcher's DXMT frame limit at `제한 없음` (unlimited).

Try these checks one at a time and replay the same song after each change.

- **Desktop widgets** such as Batteries refresh periodically. Temporarily remove frequently updated widgets and check whether the stutter improves.
- **Background apps** such as VPN clients can keep checking for updates or syncing while their windows are hidden. Save your work and quit unused apps before playing. Leave any VPN required for work or security running.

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

Your preferred timing may change when you switch audio outputs or monitors. Click **Sync Calibrator** in the launcher header to measure exact per-note `ms` timing error in the background without adding a game overlay.

> [!NOTE]
> The 2-step boundary calibration and Auto-Center workflow are inspired by [DmJudge](https://github.com/rne123/DmJudge), implemented natively for macOS (Swift) with permission from the original author.

| 1. Grant Permissions (One-Time) | 2. Gear & Judgment Line Auto-Detect | 3. Step 1: Baseline (`B₀`) Locked |
|---|---|---|
| ![Permission Setup Gate](docs/img/sync-calibrator-permissions.png) | ![Gear and Judgment Line Auto-Detect](docs/img/sync-calibrator-gear.jpg) | ![Step 1 Baseline Calibration Locked](docs/img/sync-calibrator-baseline.png) |

> [!TIP]
> **Before calibrating**, turn off automatic pause on focus loss in the game options and **Key Guide** in **Custom HUD**. Switching to the launcher can otherwise bring up a pause screen that hides the gear. The opening key guide can also be mistaken for the judgment line.

1. **Grant Permissions (One-Time)**: Allow macOS `Screen Recording` and `Input Monitoring` permissions in the **Sync Calibrator** sheet and reopen the launcher.
2. **Gear, Judgment Line & Key Setup**: Select your button mode (`4B/5B/6B/8B`) and lane keys (`DFJK` / `DFKL`, etc.), then click **Capture Game Snapshot → Auto-Detect Gear & Judgment Line** on a gameplay screen. Check that the blue lines match the gear edges and the yellow line matches the judgment line.
3. **Step 1 — Per-Display Baseline (`B₀`) Calibration**: Turn in-game `FAST/SLOW` ON, pick an easy chart (`MX 10` or below), and play **1 song slightly fast (`20+ FAST`) followed by 1 song slightly slow (`20+ SLOW`)** in one session.
   - *If you don't know your ideal timing yet, mute game audio during Step 1 and visually hit slightly above (FAST) and below (SLOW) the yellow judgment line.*
4. **Step 2 — Auto-Center & Multi-Song Pooled Zero-Point**: Turn in-game `FAST/SLOW` OFF and play at your normal difficulty. Save directly when within `±5ms`, or accumulate **2 to 5 different songs** to average out per-song chart variance into one pooled zero-point.

> **Using multiple displays**  The launcher stores the judgment line and `B₀` by macOS display identifier and maximum refresh rate. A short identifier distinguishes matching models. For first-time migration of a name-only profile, connect only the original screen if multiple displays have the same name. If an adapter does not provide a unique identifier, moving ports may create a new screen entry. Confirm the line and run Step 1 on each new screen. **이 화면 눈금 초기화** resets only the current screen’s baseline and leaves saved timing values intact.
>
> **현재 값 저장** saves the timing for the current audio device and display. The launcher loads the corresponding baseline and timing recommendation when you switch screens. Set the in-game judgment timing manually under **F10 → GAME**.
>
> **New audio outputs** start with the reference profile’s timing. Compare it with the latency estimate or go straight to calibration. For example, if the reference is `+18` and the estimated delay increases by 14 ms, you can choose `+18` or `+4`. The estimate assumes your taps follow the entire change in latency. Both outputs can measure the same. Check provisional estimates, especially across displays. Selecting a value only fills in the calibrator. Match F10 in the game and click **Save current value** to store it. A saved profile takes priority for the same display, audio backend and latency. Buffer changes on the same output still use the existing conversion.

---

## Additional Guides

<details>
<summary><b>🍎 macOS Checklist & Focus Mode Automation</b></summary>

<br>

- **Low Power Mode OFF**: Turn off in `System Settings > Battery` to keep 120Hz ProMotion active.
- **Sticky Keys & Slow Keys OFF**: Turn off in `System Settings > Accessibility > Keyboard` for clean Shift side-track inputs.

#### Launcher preferences under 고급 설정 → 사용자 편의 옵션

- **Center the game window** — The launcher centers the window once on the display where it opens. You can move it freely afterward. To keep the previous position, turn off **게임 실행 시 창을 화면 중앙에 배치** before launching.
- **Choose apps to quit before playing** — On by default. Click **DJMAX RESPECT V 실행** to see running desktop apps. Each launch starts with an empty selection. Choose **그대로 실행** to keep them open or **선택 종료 후 실행** to request a normal quit for the selected apps. Save your work first, as this affects all windows of each selected app. After eight seconds you can check again or launch with the remaining apps open. The launcher never forces a quit. Cancelling the game launch does not reopen apps. Turn this off in Advanced Settings with **게임 실행 전 종료할 앱 묻기**. The Steam and purchase buttons skip this step.
- **Auto-hide the menu bar during gameplay** — In Advanced Settings → Convenience, enable **게임 중 메뉴 막대 자동 숨기기** to auto-hide both the menu bar and Dock when DJMAX is active, including in windowed mode. Move the pointer to the corresponding edge to reveal them. Switching apps or quitting restores the foreground app’s presentation. System Settings stay unchanged. This also works when launching the game later from a normal Steam session. Purchase sessions are excluded. If prompted after a change, quit Steam from its menu and launch again.
  - Disabled by default. Requires the custom engine with [patch 06](scripts/patches/README.md). The v0.2.11 custom engine includes this patch. The option is unavailable with stock Wine or older public engine builds.
- **Background windows** — In Advanced Settings, enable **게임 실행 시 다른 앱 창 숨기기** to reveal **게임 복귀 시 다시 연 앱도 숨기기**. The latter is off by default. Enable it before opening Steam to hide apps you switched to when you return to the game. This hides all windows of each affected app across displays. It skips purchase sessions on return. Builds, downloads, or video playback may continue in hidden apps.
- **Automatic Do Not Disturb (Apple Shortcuts)**: Create two 1-action shortcuts in the **Shortcuts** app and enable Focus Mode Automation in Advanced Settings:
  1. `DJMAX 방해금지 켜기` → **Set Focus** → Turn **Do Not Disturb On** until **Turned Off**
  2. `DJMAX 방해금지 끄기` → **Set Focus** → Turn **Do Not Disturb Off**

</details>

<details>
<summary><b>⚙️ Technical Details (Wine Patches, MacCoreASIO, CLI)</b></summary>

<br>

#### Custom CrossOver 26.3.0 Wine Patches (`scripts/patches/`)
- `01-winecoreaudio-lowlatency-period.patch` sets the minimum WASAPI period from `DJMAX_AUDIO_PERIOD_FRAMES` (about 1.33 ms for 64 frames at 48 kHz). Wine’s `mmdevapi` keeps a 10 ms default period. MacCoreASIO uses a separate path.
- `02-kernelbase-steam-inproc-gpu.patch`: Appends `--in-process-gpu` to `steamwebhelper.exe` to fix black Steam windows under DXMT
- `03-mfplat-dxmt-bga-video.patch`: Fixes Unity 6 `VideoPlayer` DXGI path for hardware Apple VideoToolbox BGA playback (`GPU < 1ms`)
- `04-winemac-raw-key-fastpath.patch`: Direct fastpath for normal keys and Left/Right Shift, cached IME state, and in-process `NSActivityLatencyCritical`
- The v0.2.11 custom engine includes `05-wineserver-registry-cache.patch` to reuse unchanged sections of `system.reg` during periodic saves. [Conditions and tests](scripts/patches/README.md)
- `06-winemac-game-menu-bar.patch` optionally hides the menu bar and Dock while DJMAX is active. macOS restores the foreground app’s presentation when switching away.

#### Audio, Display & Process Isolation
- **DXMT**: `d3d11.preferredMaxFrameRate=0` and `dxgi.forceSDR=True` are the recommended settings. Check the actual presentation mode in the Metal HUD
- **MacCoreASIO (`driver/maccoreasio/`)**: Expanded lock-free SPSC ring buffer (handles large 4096-frame callbacks cleanly), unified `mach_continuous_time` clock, pre-start priming, underrun resync
- **Scheduling** boosts the game, leaves the shared `wineserver` priority unchanged and checks for new `steamwebhelper` processes every 20 seconds to lower their priority.
- **Recovery** runs on exit and retries at the next launch after a crash. If it still fails, the recovery management button lets you review and back up pending entries before skipping them.
- **With the v0.2.11 custom engine**, the launcher records the original audio settings before adjusting the sample rate and buffer. **Update Engine** also refreshes the existing ASIO driver in the Bottle. With older engines, the launcher disables ASIO for Steam-only launches and when it cannot record the original buffer.

#### CLI Diagnostics (`djmax-cli`)

Only one launcher or CLI process can manage a game session at a time. Read-only diagnostics remain available during gameplay.

```bash
CLI="/Applications/DJMAX Launcher.app/Contents/Resources/djmax-cli"

"$CLI" doctor        # Check engine, CoreAudio latency, disk space, accessibility keys
"$CLI" audio-probe   # Measure active output device buffer & stream latency (ms)
"$CLI" hud-report --list    # 0 is current, 1 is the most recent archive
"$CLI" hud-report --session 1 --minutes --hz 165  # Compare minute boundaries in the previous session
"$CLI" hud-report    # Analyze Metal HUD frame intervals (p50/p95/p99/p99.9/max)
"$CLI" hud-report --hz 165  # Compare Present intervals and paired GPU times with a fixed 165 Hz display
"$CLI" recover       # Manually restore macOS audio & input settings after a crash
```

Starting a fresh Steam session with the HUD enabled moves the previous raw log to `~/Library/Application Support/DJMAXMac/HUD-History/`. **HUD 기록 보기** reveals the current `last-hud-session.log` and up to five previous logs in Finder. Reusing Steam appends to the same file. Use `--pid PID` to select a game process. Review raw logs for other Wine diagnostics and local paths before sharing.

HUD frame numbers may advance faster than the sample count. Gaps in numbering cannot establish a display drop rate. `--minutes` also reports when intervals of 25 ms or longer end within the same 50 ms window in at least three distinct half-minute periods. This includes menus and loading screens and cannot identify the cause.

`--minutes` estimates frame times from batch timestamps and Present intervals. It counts 100 ms windows with an interval of at least 12 ms at the start of each minute and compares them with seconds 15, 30 and 45. Each window needs at least five samples and coverage in both the first and last 25 ms. Select one PID. Add `--hz` to count windows containing an interval that matches one refresh period (6.06 ms at 165 Hz). A match alone cannot establish a missed refresh or a change of presentation mode.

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
