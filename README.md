**🇰🇷 한국어** | [🇺🇸 English](README_EN.md)

# DJMAX Mac Launcher

![DJMAX Mac Launcher 메인 화면](docs/img/launcher-main.png)

| 정밀 영점 조절기 (다곡 누적 통합 영점 & 장치별 환산) | 타점 오차 · 실 DJMAX RATE 분석 (`ms`) |
|---|---|
| ![다곡 누적 통합 영점 화면](docs/img/sync-calibrator-pooled.png) | ![정밀 영점 분석 결과 화면](docs/img/sync-calibrator-result.png) |

Apple Silicon(M1~M4) 맥북에서 [DJMAX RESPECT V](https://store.steampowered.com/app/960170/DJMAX_RESPECT_V/)를 낮은 지연과 안정적인 판정으로 플레이하기 위한 무료 오픈소스 런처입니다.

> [!IMPORTANT]
> 정품 Steam으로만 실행하며, 게임 원본 파일이나 안티치트는 건드리지 않습니다. macOS 설정과 오픈소스 구동 환경(`Wine`, `DXMT`, `MacCoreASIO`)만 최적화합니다.

---

## 주요 기능

| 항목 | 범용 도구 (CrossOver, Parallels 등) | DJMAX Mac Launcher |
|---|---|---|
| **사운드 지연 (ASIO)** | 키음이 밀리고 곡이 길어지면 싱크가 어긋나기 쉬움 | 전용 **MacCoreASIO** 내장. 인게임 사운드 설정에서 바로 선택 가능 (Discord, YouTube 동시 출력) |
| **프레임과 노트 낙하** | 알림, HDR 전환, BGA 부하로 미세 끊김 발생 | 화면 끊김 원인을 자동 차단해 **240fps / 400fps** 직결 구동. Apple 하드웨어 가속 BGA 지원 |
| **키 입력과 판정** | 한/영 꼬임, 절전 모드, Steam 백그라운드 부하 간섭 | 일반 키와 좌/우 Shift 직결 전달, 영문 입력기 자동 고정, 경량 PID 증분 감시(`< 1ms`)로 Steam 백그라운드 부하 격리 |
| **정밀 영점 조절기** | 이어폰이나 모니터를 바꿀 때마다 감으로 판정 재조정 | 2단계 경계 교정(`B₀` 자동 검증), 다곡 누적 통합 영점, 실 DJMAX RATE(`노멀/하드/맥스`) 분석 및 장치·버퍼별 오디오 지연 자동 환산 |

---

## 플레이 검증

![실제 맥북 인게임 플레이 데모](docs/img/gameplay-demo.gif)

| Cross Destiny (feat. Moreen) (4B SC 5) | BORDERLINE (4B SC 7) |
|---|---|
| ![Cross Destiny 4B SC 5 100.00% PERFECT PLAY](docs/img/result-cross-destiny-pp.jpg) | ![BORDERLINE 4B SC 7 99.99% MAX COMBO](docs/img/result-borderline.jpg) |

| To. Jealousy (feat. uyu) (4B SC 9) | 섈로우 킵 보스 ~RVNBAEK Remix~ (4B SC 11) |
|---|---|
| ![To. Jealousy 4B SC 9 99.96% MAX COMBO](docs/img/result-to-jealousy.jpg) | ![섈로우 킵 보스 ~RVNBAEK Remix~ 4B SC 11 99.96% MAX COMBO](docs/img/result-shallow-keep-boss.jpg) |

| 백야 ~Kapoo Remix~ (4B SC 12) | PARALLAX TRACE (feat. H1AH) (4B SC 12) |
|---|---|
| ![백야 ~Kapoo Remix~ 4B SC 12 99.91% MAX COMBO](docs/img/result-white-night.jpg) | ![PARALLAX TRACE 4B SC 12 99.93% MAX COMBO](docs/img/result-parallax-trace.jpg) |

| INTEGRAL ELEMENT (4B SC 14) |
|:-:|
| <img src="docs/img/result-integral-element.jpg" alt="INTEGRAL ELEMENT 4B SC 14 99.52% MAX COMBO" width="460" /> |

- **검증 기기**: MacBook Pro (M4 Pro, 48GB / macOS 14+, M1~M3 Apple Silicon 지원)
- **내장 화면 (120Hz + 내장 스피커)**: 42분 연속 플레이 평균 **239.8 ~ 240.0 FPS** 유지, 끊김 및 발열 저하 없음
- **외장 모니터 (165Hz + 유선 이어폰)**: `Unlimited` 창모드 약 **400 FPS** 직결 (p99 `3.79ms`), 다곡 누적 영점 조절기로 **`+18`** 적용 (`Cross Destiny SC 5` `100.00% PERFECT PLAY`, `BORDERLINE SC 7` `99.99%`, `섈로우 킵 보스 SC 11` `99.96%`, `PARALLAX TRACE SC 12` `99.93%`, `INTEGRAL ELEMENT SC 14` `99.52% MAX COMBO`)

---

## 설치 방법

**지원 환경**: Apple Silicon Mac (M1~M4), macOS 14.0+, 정품 Steam DJMAX RESPECT V

1. [GitHub Releases](https://github.com/hangyodong123/djmax-respect-v-on-macos/releases/latest)에서 **DJMAX-Launcher-v0.2.7.dmg**를 내려받아 **Applications** 폴더로 옮깁니다.
2. 앱을 열고 화면 순서대로 클릭합니다.
   - **원클릭 엔진 설치** → **원클릭 Steam 설치** → **Steam 열기**로 게임 설치 → **DJMAX RESPECT V 실행**
3. 내장 SSD 용량이 부족하면 런처의 **저장 폴더 변경 (외장 SSD)...** 버튼으로 게임 폴더만 외장 SSD에 연결할 수 있습니다.

**기존 사용자**는 DJMAX와 Wine에서 실행한 Steam을 완전히 종료한 뒤 앱을 교체하세요. 기존 공식 엔진 `v0.2.0`을 사용 중이면 **엔진 업데이트**를 한 번 눌러 주세요. 검증된 엔진을 내려받아 MacCoreASIO 드라이버와 기존 Bottle의 등록된 DLL을 갱신합니다. 게임, Steam, 저장한 영점 설정은 그대로 유지됩니다. 직접 빌드한 드라이버가 감지되면 업데이트를 중단합니다.

[변경 이력](CHANGELOG.md)

> [!NOTE]
> 무료 오픈소스 앱이라 처음 실행 시 macOS 보안 경고가 뜰 수 있습니다. **시스템 설정 > 개인정보 보호 및 보안 > 확인 없이 열기**를 누르거나 터미널에 아래 명령을 한 번 입력해 주세요.
> ```bash
> xattr -cr "/Applications/DJMAX Launcher.app"
> ```

<details>
<summary><b>🛠 소스 코드에서 직접 빌드하기 (개발자용, Homebrew 필요)</b></summary>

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

## 권장 세팅

출력 장치와 모니터 주사율에 따라 프레임 제한과 판정 타이밍이 달라집니다.

| 구분 | 맥북 내장 환경 (내장 120Hz + 내장 스피커 + 외장 키보드) | 데스크 환경 (외장 144Hz↑ 모니터 + 유선 이어폰 + 외장 키보드) |
|---|---|---|
| **오디오 지연** | 약 `18 ~ 27 ms` (`MacCoreASIO 64`) | 약 `4 ~ 5.5 ms` (`MacCoreASIO 64`, 유선 연결 시 대폭 단축) |
| **DISPLAY (F10)** | `Windowed`, 모니터 크기에 맞는 16:9(`1280×720` · `1600×900` · `1920×1080` / 16:10은 `1280×800`), 계단현상 방지 `Off`, **`120 fps`**(저발열) 또는 **`240 fps`**(최소 지연) | `Windowed`, 16:9 창모드, 계단현상 방지 `Off`, **`Unlimited`** 또는 **`240 fps`** |
| **SOUND (F10)** | `[ASIO] DJMAX Mac CoreASIO`, 버퍼 `최소(64)`, 백그라운드 소리 `OFF` | 동일 |
| **CONTROL (F10)** | `입력 확인 빈도 1000 (1ms)`, 진동 `OFF` | 동일 |
| **GAME (F10)** | `BGA OFF` (또는 `ON`), 오프닝 `OFF`, **판정 타이밍 `+2` 부근**(예시), 노트 출력 `0ms` | `BGA OFF` (또는 `ON`), 오프닝 `OFF`, **판정 타이밍 `+18` 부근**(예시), 노트 출력 `0ms` |

> [!TIP]
> 위 판정 타이밍은 측정 환경별 참고 예시이며, 실제 최적값은 이어폰·모니터·개인 타점에 따라 달라집니다. 아래 **정밀 영점 조절기**로 본인 환경의 정확한 영점을 측정해 저장해 두세요.

<details>
<summary><b>📸 인게임 권장 세팅 스크린샷 보기 (DISPLAY / GAME / SOUND / CONTROL)</b></summary>

<br>

| DISPLAY SETTING | GAME SETTING |
|---|---|
| ![DISPLAY SETTING](docs/img/setting-display.jpg) | ![GAME SETTING](docs/img/setting-game.jpg) |

| SOUND SETTING | CONTROL SETTING |
|---|---|
| ![SOUND SETTING](docs/img/setting-sound.jpg) | ![CONTROL SETTING](docs/img/setting-control.jpg) |

</details>

---

## 정밀 영점 조절기

맥북 내장 스피커에서 유선 이어폰이나 외장 모니터로 바꾸면 소리 지연과 주사율이 달라져 기존 판정 타이밍이 어긋납니다. 런처 상단의 **영점 조절** 기능은 게임 위에 오버레이를 띄우지 않고(`Direct` 출력 유지) 백그라운드에서 노트 도달 시각과 키 입력 시각을 비교해 최적의 판정 타이밍을 계산합니다.

> [!NOTE]
> 2단계 경계 교정, 실제 DJMAX RATE(`100%/90%/.../1%/BREAK`) 추천 및 자동 중점 방식은 [DmJudge (디맥냥이)](https://github.com/rne123/DmJudge) 프로젝트의 아이디어를 참고해 원작자 허락을 받아 macOS 네이티브(Swift / `ScreenCaptureKit` / `CGEventTap` / `Vision`)로 구현했습니다.

| 1. macOS 권한 허용 (최초 1회) | 2. 기어 / 판정선 다중 프레임 감지 | 3. 1단계: 기준 눈금(`B₀`) 고정 완료 |
|---|---|---|
| ![권한 허용 안내 화면](docs/img/sync-calibrator-permissions.png) | ![기어 및 판정선 자동 감지 화면](docs/img/sync-calibrator-gear.jpg) | ![1단계 기준 눈금 교정 완료 화면](docs/img/sync-calibrator-baseline.png) |

1. **권한 허용 (최초 1회)**: **영점 조절** 창에서 macOS 권한 2개(`화면 기록`, `입력 모니터링`)를 허용하고 런처를 다시 엽니다.
2. **기어 · 판정선 · 키 설정 (최초 1회)**: 버튼 모드(`4B/5B/6B/8B`)와 레인 키(`DFJK` / `DFKL` 등)를 맞춘 뒤, 곡 플레이 화면(초반 키 가이드가 사라진 뒤)에서 **게임 화면 스냅샷 가져오기 → 기어 + 판정선 자동 감지**를 누릅니다.
   - 5프레임 다중 합의로 기어 경계와 판정선 높이를 안정적으로 감지하며, 키 가이드 등이 겹칠 때는 오인식을 보류해 잘못된 값 확정을 막습니다.
3. **1단계: 기준 눈금(`B₀`) 1회 교정**: 인게임 `FAST/SLOW`를 켠 상태로 쉬운 곡(`MX 10↓`, 사이드 트랙 없는 곡 권장)에서 측정 켜둔 채 **살짝 빠르게 1판(`FAST 20회↑`) + 살짝 늦게 1판(`SLOW 20회↑`)** 연속 플레이 후 종료합니다.
   - **처음(0 기준) 요령**: 아직 본인 적정 판정을 모른다면 1단계 동안만 소리를 끄고(음소거) 눈으로 노란 판정선 위(FAST)·아래(SLOW)를 보고 치면 쉽게 양쪽 표본을 모을 수 있습니다.
   - 최초 1단계 시작 시 OCR 엔진을 사전 워밍업(준비 취소 지원)하며, 양쪽 경계 정밀도(`±3ms` 이내)와 실플레이 캡처 품질이 검증될 때만 `B₀`를 자동 고정합니다. 이후 모니터·해상도·주사율·프레임 제한이 바뀌면 재교정 안내 배너가 표시됩니다.
4. **2단계: 자동 중점 & 다곡 누적 통합 영점**: 인게임 `FAST/SLOW`를 끄고(`OFF` 권장) 손이 편한 주력 곡으로 플레이합니다.
   - 오차가 `±5ms` 이내면 바로 저장하거나, 같은 판정값으로 서로 다른 **2~5곡을 표본에 누적**해 곡별 싱크 편차까지 평균화한 **통합 영점**으로 확정할 수 있습니다. (중복·실수 판은 카드의 `×`로 제외, 캡처 저하·프레임 드랍 표본은 자동 차단)
   - `노멀(±41.7ms)` · `하드(±31.25ms)` · `맥스(±20.83ms)` 판정 모드와 실제 DJMAX RATE 시뮬레이션을 지원하며, 저장된 검증 프로필은 출력 장치나 ASIO 버퍼를 바꿀 때 오디오 지연 차이를 `1ms` 단위로 자동 환산해 줍니다.

---

## 추가 가이드

<details>
<summary><b>🍎 macOS 필수 체크 및 방해 금지 모드 자동화 (1분 설정)</b></summary>

<br>

- **저전력 모드 OFF**: `시스템 설정 > 배터리`에서 켜져 있으면 120Hz 화면이 60Hz로 내려갑니다.
- **고정 키, 느린 키 OFF**: `시스템 설정 > 손쉬운 사용 > 키보드`에서 꺼 두어야 Shift 연타 시 간섭이 없습니다.
- **방해 금지 모드 자동화 (Apple 단축어)**: 게임 중 알림 배너가 뜨면 화면이 순간 끊길 수 있습니다. macOS **단축어** 앱에서 아래 2개를 만들고 런처 고급 설정의 자동화 토글을 켜 두면 게임 실행과 종료에 맞춰 자동 전환됩니다.
  1. `DJMAX 방해금지 켜기` → 액션: **집중 모드 설정** → 방해 금지 모드를 **끌 때까지 켬**
  2. `DJMAX 방해금지 끄기` → 액션: **집중 모드 설정** → 방해 금지 모드를 **끔**

</details>

<details>
<summary><b>⚙️ 개발자용 기술 상세 (Wine 패치 4종, MacCoreASIO, CLI)</b></summary>

<br>

#### 커스텀 CrossOver 26.3.0 Wine 패치 (`scripts/patches/`)
- `01-winecoreaudio-lowlatency-period.patch`: 기본 Wine 오디오 버퍼 하한(`5~10ms`)을 `DJMAX_AUDIO_PERIOD_FRAMES`(`0.67~2.67ms`)로 축소
- `02-kernelbase-steam-inproc-gpu.patch`: `steamwebhelper.exe`에 `--in-process-gpu` 자동 적용 (DXMT Steam 검은 화면 해결)
- `03-mfplat-dxmt-bga-video.patch`: Unity 6 `VideoPlayer` 경로 정리로 Apple VideoToolbox 풀컬러 BGA 지원 (`GPU < 1ms`)
- `04-winemac-raw-key-fastpath.patch`: 일반 키 및 좌/우 Shift 직결, IME 상태 캐싱, 게임 프로세스 내부 `NSActivityLatencyCritical` 적용

#### 오디오, 화면, 프로세스 격리
- **DXMT**: `d3d11.preferredMaxFrameRate=0`, `dxgi.forceSDR=True`로 Metal `Direct` 출력 유지
- **MacCoreASIO (`driver/maccoreasio/`)**: 확장형 락프리 링버퍼(대형 4096프레임 콜백 대응) + 원자 시계(`mach_continuous_time`), 시작 전 사전 충전, 언더런 자동 재동기화
- **WatchdogGuard**: 게임과 `wineserver`는 P-코어 최우선, `steamwebhelper`는 경량 UID/PID 델타 감시(`< 1ms`)로 E-코어 격리, 비정상 종료 시 macOS 설정 자동 복구

#### CLI 진단 명령어 (`djmax-cli`)
```bash
CLI="/Applications/DJMAX Launcher.app/Contents/Resources/djmax-cli"

"$CLI" doctor        # 엔진, CoreAudio 지연, SSD 용량, 손쉬운 사용 키 점검
"$CLI" audio-probe   # 현재 출력 장치의 버퍼 및 스트림 지연(ms) 조회
"$CLI" hud-report    # Metal HUD 로그 프레임 간격(p50/p95/p99/p99.9/최대) 분석
"$CLI" recover       # 비정상 종료 후 macOS 오디오 및 입력기 수동 복구
```

</details>

<details>
<summary><b>❓ FAQ 및 완전 삭제 안내</b></summary>

<br>

- **Q. 왜 전체화면 대신 창모드를 권장하나요?**
  macOS에서는 창모드 + 배경 창 숨기기 + 주사율 제한 해제 조합이 가장 입력 지연이 적고 프레임이 일정했습니다.
- **Q. 오디오 버퍼 32 Samples가 64보다 무조건 좋나요?**
  64와 32의 차이는 0.7ms 미만이라 체감이 거의 없습니다. 안정적인 64를 유지하고, 키음 지연을 줄이려면 **유선 이어폰이나 오디오 인터페이스** 연결을 먼저 추천합니다.
- **Q. 비정상 종료 후 입력기나 오디오가 그대로 남았어요.**
  런처를 다시 열거나 `djmax-cli recover`를 실행하면 원래 설정으로 복구됩니다.

#### 완전 삭제
1. `/Applications/DJMAX Launcher.app` 삭제
2. `~/Library/Application Support/DJMAXMac` 삭제 (외장 SSD에 게임 폴더를 연결했다면 해당 폴더도 정리)

</details>

---

## 버그 제보 및 기여

사용 중 문제가 생기거나 개선 의견이 있다면 [Issues](https://github.com/hangyodong123/djmax-respect-v-on-macos/issues)나 [Pull Requests](https://github.com/hangyodong123/djmax-respect-v-on-macos/pulls)로 남겨 주세요.

---

## 라이선스 및 참고 프로젝트

- 런처 UI, 호스트 최적화 엔진, CLI (`Sources/`, `Tests/`): **MIT License** ([LICENSE](LICENSE))
- Wine 패치 및 `MacCoreASIO` 드라이버 (`scripts/patches/`, `driver/maccoreasio/`): **LGPL-2.1-or-later** ([LICENSE-LGPL-2.1](LICENSE-LGPL-2.1))
- 정밀 영점 조절기 참고 레퍼런스: [DmJudge (디맥냥이)](https://github.com/rne123/DmJudge) (2단계 경계 교정 및 자동 중점 흐름 참고, 원작자 허락 하에 macOS 네이티브 구현)
- 《DJMAX RESPECT V》 게임 본체 및 리소스의 모든 저작권은 NEOWIZ 및 Rocky Studio에 있습니다.
- 이 프로젝트는 비공식 오픈소스이며 NEOWIZ, Rocky Studio, CodeWeavers, Valve, Steinberg와 무관합니다. 본문에 언급된 제품명과 상표는 각 권리자의 자산입니다.
