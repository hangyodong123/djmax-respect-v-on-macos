# 변경 이력 · Release notes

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
