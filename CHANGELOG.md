# 변경 이력 · Release notes

## [v0.2.11](https://github.com/hangyodong123/djmax-respect-v-on-macos/releases/tag/v0.2.11) · Build 22

### 한국어

- **설치 및 업데이트** — DJMAX와 Steam, 런처를 종료한 뒤 `DJMAX-Launcher-v0.2.11.dmg`에서 앱을 응용 프로그램 폴더로 옮기세요. 전용 엔진 v0.2.0 또는 v0.2.7 사용자는 런처에서 **엔진 업데이트**를 한 번 눌러 주세요. 새로 설치할 때는 **원클릭 엔진 설치**를 사용하세요. 엔진 압축 파일을 직접 풀 필요는 없습니다.
- **게임 중 메뉴 막대 자동 숨기기** — 고급 설정의 사용자 편의 옵션에서 켤 수 있습니다. 메뉴 막대 갱신에 따른 끊김을 줄이기 위해 게임이 활성화된 동안 메뉴 막대와 Dock을 함께 숨깁니다. 기본값은 꺼짐이며 다른 앱으로 전환하면 표시 방식이 복원됩니다.
- **게임 전용 엔진** — 변경되지 않은 레지스트리 구간을 재사용하고 저지연 절전 방지 요청을 게임에 한정합니다. 오디오 드라이버 초기화, 장치 전환과 종료 처리를 보완했습니다.
- **설정 및 영점 보호** — 오디오 원복을 재시도할 수 있고 게임 중 런처 종료 시 확인합니다. 영점 조절을 취소한 후의 입력을 분리하고 저장한 판정값과 측정 이력을 보호합니다.
- **업데이트 안전성** — 기존 게임과 영점 설정은 유지합니다. 설치 파일이 지원 대상과 다르면 교체를 중단하고, 교체 중 오류가 발생하면 이전 파일로 되돌립니다. 공개판은 ad hoc 서명이며 Apple 공증을 받지 않았습니다.

### English

- **Install or update** — Exit DJMAX, Steam and the launcher. Open `DJMAX-Launcher-v0.2.11.dmg` and drag the app to Applications. For custom engines v0.2.0 or v0.2.7, click **엔진 업데이트** (Update Engine) once. New users can use **원클릭 엔진 설치** (One-Click Engine Install). The launcher handles the engine archive.
- **Optional menu bar auto-hide** — Enable this in Advanced Settings under 사용자 편의 옵션 to reduce interruptions from menu bar updates. It hides the menu bar and Dock while DJMAX is active. Switching away restores the foreground app’s presentation.
- **Custom engine** — Reuse unchanged registry sections, limit the low-latency power assertion to the game and improve audio driver startup, device switching and shutdown.
- **Recovery and calibration** — Retry failed audio restoration, confirm quitting during gameplay, isolate cancelled input sessions and preserve saved timing history.
- **Updates** preserve installed games and calibration profiles, stop on unfamiliar files and roll back failed replacements. The public app is ad hoc signed and has no Apple notarization.

## v0.2.11 · Build 21 · Local build

### 한국어

- 전용 엔진에서 저지연 절전 방지 요청을 DJMAX 게임 프로세스로 한정했습니다. 런처는 게임의 우선순위만 높이고 공유 `wineserver`의 기존 우선순위를 유지합니다.
- 새 ASIO와 WASAPI 드라이버는 장치의 샘플레이트와 버퍼를 직접 변경하지 않습니다. 런처가 원래 값을 기록한 후 변경을 확인하고, 종료 때 복구에 실패하면 재시도와 백업을 지원합니다. ASIO 장치 전환과 종료가 겹칠 때의 처리도 수정했습니다.
- 최소화하거나 다른 데스크탑에 둔 Steam 창을 보호하고, 게임 도중 런처를 종료할 때 확인합니다. 영점 조절을 취소한 뒤 늦게 도착하는 입력과 DXMT 파일 교체 실패도 처리합니다.

### English

- Limit the custom engine’s low-latency power assertion to the game. Boost DJMAX while leaving the shared `wineserver` priority unchanged.
- Record and verify hardware changes in the launcher. Updated ASIO and WASAPI drivers leave hardware settings to the launcher. Synchronize ASIO device changes with teardown and offer recovery retries and backups.
- Protect minimized Steam windows and windows on other desktops. Confirm quitting during gameplay, ignore late calibration input and roll back failed DXMT file updates.

## v0.2.11 · Build 20 · Local build

- 사용자 편의 옵션에 **게임 중 메뉴 막대 자동 숨기기**를 추가했습니다. 지원하는 전용 엔진에서 DJMAX가 활성화된 동안 메뉴 막대와 Dock을 함께 자동으로 숨깁니다. 다른 앱으로 전환하거나 게임을 종료하면 원래 표시 방식이 적용됩니다. 기본값은 꺼짐이며 결제용 세션은 제외됩니다.
- Added an opt-in menu bar and Dock auto-hide setting for DJMAX on compatible custom engines. Switching apps or exiting restores the foreground app’s presentation. Purchase sessions are excluded.

## v0.2.11 · Build 19 · Local build

### 한국어

- 게임이 끝나면 열려 있는 영점 조절기도 게임 창과 오디오 버퍼 정보를 비웁니다. 측정 종료 시 창을 확인하는 동안 새 입력을 수집하지 않으며, 취소 후 재시작한 측정은 별도 버퍼를 사용합니다.
- 같은 판정값을 다시 저장할 때 기존 표본과 측정 당시의 B₀ 검증 상태를 함께 보존합니다. 화면 눈금 초기화는 장치별 측정 기록을 유지합니다. 잘못된 모니터별 눈금은 다시 확인하도록 안내합니다.
- Steam 로그인이나 다운로드 창이 보이면 강제 재시작을 피합니다. 설정 변경으로 재시작이 필요하면 Steam 메뉴에서 종료한 후 다시 실행하세요. Wine 종료 대기에 시간 제한을 두고, 프로세스 실행 실패 시 이전 세션 설정을 복원합니다.
- 사용자 지정 Bottle의 기본 게임 경로와 DXMT 설정 파일 위치를 바로잡았습니다. Steam이나 게임이 실행 중이면 Bottle 초기화와 Steam 재설치를 중단합니다.
- CLI와 GUI가 현재 전원 상태와 엔진에 맞춰 같은 실행 설정을 사용합니다. 잘못된 HUD 분석 옵션은 오류로 처리합니다.

### English

- Clear the game window and observed audio buffer when play ends with calibration open. Stop sampling while checking the final window and isolate retries from cancelled captures.
- Keep the original samples and B₀ verification together when saving an unchanged timing. Resetting a screen's baseline preserves device history. Invalid display calibrations require confirmation.
- Protect visible Steam windows during restarts. If settings changed, exit Steam from its menu and retry. Bound Wine shutdown waits and restore the previous environment record if process creation fails.
- Use the custom Bottle's own default Steam library and follow its active game path for DXMT settings. Defer Bottle setup and Steam reinstallation while Steam or DJMAX is running.
- Resolve power presets and engine fallback consistently in the CLI and GUI. Reject invalid HUD report options.

## v0.2.11 · Build 18 · Local build

### 한국어

- 레인 키나 기어 위치가 바뀌면 이전 측정 결과와 누적 표본을 비웁니다. 저장한 환산값을 별도로 표시하고, 프로필 삭제 시 다른 장치의 최신 기록을 유지합니다.
- 오디오 버퍼 조회에 실패하면 임의의 값으로 판정을 환산하지 않습니다. 장치 목록을 읽을 수 없으면 다음 복구를 위해 원래 설정을 보존합니다.
- Steam 라이브러리 연결이 자기 자신을 가리키는 경로를 차단합니다. 설정 저장에 실패하면 기존 폴더 연결을 복원합니다.
- Steam 경량 모드 변경을 세션 재시작 판단에 반영합니다. 기존 세션 종료에 실패하면 새 실행을 중단하고 설정을 보존합니다.

### English

- Changing lane bindings or gear geometry clears earlier measurement samples. Saved estimates are labeled separately. Deleting a profile preserves recent changes to other devices.
- Calibration skips estimates when the audio buffer cannot be read. Recovery keeps the original settings if CoreAudio cannot enumerate devices.
- Reject recursive Steam library links and restore the original location if saving the new configuration fails.
- Check lightweight Steam mode when deciding whether to restart the client. If the previous session cannot be stopped, leave its settings intact and stop the new launch.

## v0.2.11 · Build 16 · Local build

### 한국어

- 복구가 끝나지 않은 시스템 설정과 샘플레이트 변경 전 오디오 버퍼를 보존합니다. 방해금지 자동 전환은 켜기·끄기 단축어를 모두 확인한 뒤 실행합니다.
- 읽을 수 없는 설정 파일은 그대로 두고 정상 설정을 변경할 때는 직전 파일을 `config.previous.json`으로 보관합니다. 일반 게임 실행을 120초 안에 확인하지 못하면 설정을 복구하고 Steam은 열어 둡니다.
- 측정 종료 시 출력을 다시 확인합니다. 새 출력의 추천값을 고를 때 같은 환경과 B₀ 검증 등급에서는 실측값을 수동 입력·환산값보다 우선합니다.
- 중앙에 뜬 시작 화면과 실제 게임 창을 구분합니다. HUD 번호 불연속은 경계 수로 표시하고 `--minutes`에 30초 단위로 반복되는 긴 간격 분석을 추가했습니다.

### English

- Preserve pending restoration records and the original audio buffer across rate changes. Automatic Focus switching requires both shortcuts.
- Keep unreadable settings intact and save the previous valid configuration in `config.previous.json`. Restore system settings after a 120-second game startup timeout while leaving Steam open.
- Refresh the selected audio output when calibration ends. Prefer measured timing over manual and converted values within the same environment and baseline quality.
- Check for the Unity window before centering. Report HUD numbering discontinuities and use `--minutes` to find long intervals recurring at similar positions within 30-second periods.

## [v0.2.10](https://github.com/hangyodong123/djmax-respect-v-on-macos/releases/tag/v0.2.10) · Build 15

### 한국어

- **고급 설정 → 사용자 편의 옵션**에서 창 중앙 배치, 종료할 앱 선택, 다른 앱 창 숨기기와 방해 금지 자동화를 관리합니다. 창 중앙 배치와 종료할 앱 묻기는 기본으로 켜져 있습니다.
- **게임 실행 전** 열린 앱 중 종료할 앱을 직접 선택할 수 있습니다. 매번 선택은 비어 있고, 선택한 앱에만 정상 종료를 요청합니다. 창모드로 실행한 게임은 해당 모니터의 중앙으로 한 번 이동합니다.
- **새 오디오 출력**을 연결하면 기존 판정값과 지연 환산값 중 선택하거나 직접 측정할 수 있습니다. 게임의 F10 설정을 직접 맞춘 뒤 **현재 값 저장**을 누르세요.
- **Metal HUD**는 최신 원본과 이전 Steam 세션 최대 5개를 보관합니다. **HUD 기록 보기**에서 파일을 확인하세요. 165Hz 화면에서는 `djmax-cli hud-report --session 0 --minutes --hz 165`로 최신 기록에서 매분 00초와 15·30·45초의 프레임 간격을 비교할 수 있습니다.
- **사용 가이드**에 실제 고급 설정 예시와 위젯, 백그라운드 앱, 인게임 240 fps를 점검하는 방법을 추가했습니다.
- **업데이트**하려면 게임, Steam, 런처를 종료한 뒤 DMG 안의 앱을 Applications로 옮겨 교체하세요. 기존 v0.2.7 엔진과 저장된 설정을 그대로 사용합니다.

### English

- **Advanced Settings** groups window centering, app selection, hiding background windows and Do Not Disturb under **사용자 편의 옵션**. Centering and the app prompt are on by default.
- **Before launching**, select which running apps to quit. Each launch starts with an empty selection. The launcher requests a normal quit only for selected apps and centers the game window once on its display.
- **New audio outputs** let you choose the previous timing, use a latency estimate or measure directly. Match the in-game F10 setting and click **현재 값 저장** to save the profile.
- **Metal HUD** retains the current raw log and up to five previous Steam sessions. Click **HUD 기록 보기** to reveal the logs in Finder. For a 165 Hz display, use `djmax-cli hud-report --session 0 --minutes --hz 165` to compare minute boundaries with other points in the latest log.
- **Setup guides** now include an example configuration and tips for testing desktop widgets, background apps and the in-game 240 fps cap.
- **To update**, quit the game, Steam and the launcher, then replace the app in Applications using the DMG. Keep your existing v0.2.7 engine and settings.

## [v0.2.9](https://github.com/hangyodong123/djmax-respect-v-on-macos/releases/tag/v0.2.9) · Build 11

### 한국어

- **모니터별 영점** — 화면 식별자와 주사율별로 B₀와 판정선 높이를 저장합니다. 같은 모델의 모니터도 구분하고, 오디오 장치별 판정값은 해당 화면에 연결합니다. 측정 중 화면이나 창 크기가 바뀌면 결과를 저장하지 않습니다.
- **기존 설정** — 같은 이름의 화면이 하나일 때 기존 기록을 자동으로 연결합니다. 같은 모델이 여러 대라면 처음에는 기존에 교정한 화면만 연결하고 런처를 여세요. 게임 내 판정 타이밍은 F10에서 직접 적용합니다.
- **중복 실행 방지** — 앱을 두 번 열면 기존 런처를 활성화합니다. 다른 런처나 CLI가 게임 세션을 관리할 때 중복 실행과 설정 복구를 차단합니다.
- **백그라운드 창 관리** — 고급 설정에서 **게임 실행 시 다른 앱 창 숨기기**를 켜면 **게임 복귀 시 다시 연 앱도 숨기기**를 선택할 수 있습니다. 복귀 옵션은 기본적으로 꺼져 있습니다. 실행 중인 작업은 계속될 수 있습니다.
- **기타 변경** — **Steam 결제용 열기**를 **Steam 열기** 왼쪽으로 옮겼습니다. 교정기 종료 시 남은 캡처를 취소하고, `djmax-cli hud-report --hz 165`로 모니터 주사율에 맞춰 Present 간격을 확인할 수 있습니다.
- **설치** — 기존 게임과 런처를 종료한 뒤 DMG 안의 앱을 Applications로 옮겨 교체하세요. v0.2.7 엔진을 계속 사용합니다. 이번 릴리스는 런처 앱만 업데이트합니다.

### English

- **Per-display calibration** — Store B₀, judgment line and audio timing profiles separately for each display identity and refresh rate. Discard measurements if the screen or window size changes.
- **Migration** — If several monitors share a name, connect only the previously calibrated one when opening the new launcher for the first time. Apply timing manually in the game under F10.
- **Session ownership** — A second launch activates the existing window. The app and CLI coordinate to prevent duplicate launches and accidental restoration of another session’s settings.
- **Background windows** — An optional setting hides apps you switched to when returning to the game. It is off by default and does not stop background tasks.
- **Other changes** — Moved the Steam purchase button to the left of the regular Steam button, cancelled outstanding snapshot work on dismissal and added `djmax-cli hud-report --hz 165` for refresh-relative Present intervals.
- **Installation** — Quit the game and launcher before replacing the app in Applications. The existing v0.2.7 engine is unchanged.

## [v0.2.8](https://github.com/hangyodong123/djmax-respect-v-on-macos/releases/tag/v0.2.8) · Build 10

### 한국어

- **게임 내 구매** — 런처 하단의 **결제용 실행…**을 눌러 한 번의 Steam 세션에만 오버레이를 허용할 수 있습니다. Steam 설정과 DJMAX 속성에서 게임 내 오버레이를 켜고 Steam을 완전히 종료한 뒤 사용하세요. 실행만으로 결제되지 않습니다.
- **일반 실행 복귀** — 게임이 끝나면 결제용 Steam에 종료를 요청합니다. Steam이 남아 있으면 메뉴에서 **종료**를 선택하세요. 다음 일반 실행과 **Steam 열기**는 다시 오버레이를 차단합니다.
- **프로세스 감지** — Wine이 Windows 실행 파일명을 macOS 프로세스 이름으로 사용하는 경우에도 Steam과 DJMAX를 확인합니다. 실행 경로와 실행 파일명 검사는 유지합니다.
- **설치** — v0.2.7 엔진과 기존 영점 설정을 그대로 사용합니다. 런처 앱만 교체하면 됩니다.

### English

- **In-game purchases** — Enable the Steam Overlay in Steam settings and in the game's properties, then exit Steam completely. Click **결제용 실행…** (Launch for purchase) to allow the overlay for one Steam session. Launching does not authorize a transaction.
- **Return to normal play** — The launcher asks the checkout Steam client to exit after the game closes. If it remains open, choose **Steam → Exit**. Standard game and Steam-only launches block the overlay again.
- **Process detection** — Recognize Steam and DJMAX when Wine reports the Windows executable name to macOS. Engine path and executable identity checks remain in place.
- **Installation** — Replace the launcher app. This release uses the existing v0.2.7 engine and saved calibration profiles.

## [v0.2.7](https://github.com/hangyodong123/djmax-respect-v-on-macos/releases/tag/v0.2.7) · Build 9

### 한국어

- **영점 조절** — 어두운 판정선이 초반 키 가이드와 겹치면 자동 확정을 보류합니다. 판정선을 확인한 뒤 측정을 시작할 수 있습니다.
- **측정 품질** — 1단계 OCR을 미리 준비하고 준비 취소를 지원합니다. 플레이 중 낮은 캡처 FPS나 지속적인 프레임 누락이 감지되면 기존 B₀를 유지하고 해당 2단계 표본을 자동 누적에서 제외합니다.
- **일반 플레이** — 게임 중 반복되는 엔진 확인과 Steam 보조 프로세스 검색 비용을 줄였습니다. 새 보조 프로세스의 우선순위 조정은 20초 간격으로 유지합니다.
- **오디오** — MacCoreASIO의 버퍼 처리와 재생 종료 시 자원 해제를 개선했습니다. 장치별 영점 환산에는 검증된 프로필을 우선 사용합니다.
- **업데이트** — DJMAX와 Wine에서 실행한 Steam을 종료한 후 런처 앱을 교체하세요. 기존 공식 엔진 `v0.2.0`이 있으면 **엔진 업데이트**를 눌러 주세요. 새 엔진의 SHA-256을 확인한 뒤 기존 드라이버만 교체합니다. 게임을 다시 설치할 필요가 없습니다.

### English

- **Calibration** — The launcher defers ambiguous detections when the initial key guide competes with a dim judgment line. Confirm the line before starting a measurement.
- **Capture quality** — Step 1 prepares OCR in advance and supports cancellation. Low capture FPS or sustained capture gaps protect the saved baseline and exclude affected Step 2 samples from automatic pooling.
- **Gameplay** — Reduced repeated engine inspections and the cost of finding new Steam helpers. The launcher still checks for new helpers every 20 seconds to lower their scheduling priority.
- **Audio** — Updated MacCoreASIO buffering and shutdown handling. Device conversions prefer verified calibration profiles.
- **Existing installations** — Quit DJMAX and Steam running under Wine, replace the app, then click **엔진 업데이트** (Update Engine) if the official `v0.2.0` engine is detected. The launcher verifies the engine archive against its pinned SHA-256 and updates the drivers in place. Your games and calibration settings stay in place.
