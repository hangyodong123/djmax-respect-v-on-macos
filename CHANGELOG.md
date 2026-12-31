# 변경 이력 · Release notes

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
