**🇰🇷 한국어** | [🇺🇸 English](README_EN.md)

# DJMAX Mac Launcher

![DJMAX Mac Launcher 메인 화면](docs/img/launcher-main.png)

| 정밀 영점 조절기 (다곡 통합 영점 · 장치별 환산) | 타점 오차 및 예상 정확도 분석 |
|---|---|
| ![다곡 통합 영점 화면](docs/img/sync-calibrator-pooled.png) | ![정밀 영점 분석 결과 화면](docs/img/sync-calibrator-result.png) |

Apple Silicon(M1~M4) 맥북에서 [DJMAX RESPECT V](https://store.steampowered.com/app/960170/DJMAX_RESPECT_V/)를 낮은 지연과 안정적인 판정으로 플레이하기 위한 무료 오픈소스 런처입니다.

> [!IMPORTANT]
> 정품 Steam으로만 실행하며, 게임 원본 파일이나 안티치트는 건드리지 않습니다. macOS 설정과 오픈소스 구동 환경(`Wine`, `DXMT`, `MacCoreASIO`)만 최적화합니다.

---

## 주요 기능

| 항목 | 범용 도구 (CrossOver, Parallels 등) | DJMAX Mac Launcher |
|---|---|---|
| **사운드 지연 (ASIO)** | 키음이 밀리고 곡이 길어지면 싱크가 어긋나기 쉬움 | 전용 **MacCoreASIO** 내장. 인게임 사운드 설정에서 바로 선택 가능 (Discord, YouTube 동시 출력) |
| **프레임과 노트 낙하** | 알림, HDR 전환, BGA 부하로 미세 끊김 발생 | 화면 끊김 원인을 자동 차단해 **240fps / 400fps** 직결 구동. Apple 하드웨어 가속 BGA 지원 |
| **키 입력과 판정** | 한/영 꼬임, 절전 모드, Steam 백그라운드 부하 간섭 | 일반 키와 좌/우 Shift 직결 전달, 영문 입력기 자동 고정, Steam 백그라운드 부하를 저전력 코어(E-코어)로 격리 |
| **정밀 영점 조절기** | 이어폰이나 모니터를 바꿀 때마다 감으로 판정 재조정 | 플레이 중 타점 오차(`ms`)를 측정해 최적 판정값을 추천하고, 출력 장치·버퍼 변경 시 영점을 자동 환산 |

---

## 플레이 검증

![실제 맥북 인게임 플레이 데모](docs/img/gameplay-demo.gif)

| Cross Destiny (feat. Moreen) (4B SC 5) | To. Jealousy (feat. uyu) (4B SC 9) |
|---|---|
| ![Cross Destiny 4B SC 5 100.00% PERFECT PLAY](docs/img/result-cross-destiny-pp.jpg) | ![To. Jealousy 4B SC 9 99.96% MAX COMBO](docs/img/result-to-jealousy.jpg) |

| 섈로우 킵 보스 \~RVNBAEK Remix\~ (4B SC 11) | 백야 \~Kapoo Remix\~ (4B SC 12) |
|---|---|
| ![섈로우 킵 보스 RVNBAEK Remix 4B SC 11 99.96% MAX COMBO](docs/img/result-shallow-keep-boss.jpg) | ![백야 Kapoo Remix 4B SC 12 99.91% MAX COMBO](docs/img/result-white-night.jpg) |

| PARALLAX TRACE (feat. H1AH) (4B SC 12) | INTEGRAL ELEMENT (4B SC 14) |
|---|---|
| ![PARALLAX TRACE 4B SC 12 99.93% MAX COMBO](docs/img/result-parallax-trace.jpg) | ![INTEGRAL ELEMENT 4B SC 14 99.52% MAX COMBO](docs/img/result-integral-element.jpg) |

- **검증 환경**: MacBook Pro (M4 Pro / macOS 14+, M1~M4 Apple Silicon 지원)
- **내장 화면 (120Hz + 내장 스피커)**: 42분 연속 플레이 평균 **239.8 ~ 240.0 FPS** 유지, 끊김 및 발열 저하 없음
- **외장 모니터 (165Hz + 유선 이어폰)**: 창모드 `Unlimited` 약 **400 FPS** 직결 (p99 `3.79ms`), 영점 조절기로 측정한 **`+18`** 적용

---

## 설치 방법

**지원 환경**: Apple Silicon Mac (M1~M4), macOS 14.0+, 정품 Steam DJMAX RESPECT V

1. [GitHub Releases](https://github.com/hangyodong123/djmax-respect-v-on-macos/releases/latest)에서 **DJMAX-Launcher-v0.2.9.dmg**를 내려받아 **Applications** 폴더로 옮깁니다.
2. 앱을 열고 화면 순서대로 클릭합니다.
   - **원클릭 엔진 설치** → **원클릭 Steam 설치** → **Steam 열기**로 게임 설치 → **DJMAX RESPECT V 실행**
3. 내장 SSD 용량이 부족하면 런처의 **저장 폴더 변경 (외장 SSD)...** 버튼으로 게임 폴더만 외장 SSD에 연결할 수 있습니다.

> [!TIP]
> **기존 사용자 업데이트**: DJMAX와 Steam을 완전히 종료한 뒤 앱을 교체하고, 런처에 **엔진 업데이트** 버튼이 보이면 한 번 눌러 주세요. 설치된 게임과 영점 설정은 그대로 유지됩니다. ([변경 이력](CHANGELOG.md))

> [!NOTE]
> 무료 오픈소스 앱이라 처음 실행 시 macOS 보안 경고가 뜰 수 있습니다. **시스템 설정 > 개인정보 보호 및 보안 > 확인 없이 열기**를 누르거나 터미널에 아래 명령을 한 번 입력해 주세요.
> ```bash
> xattr -cr "/Applications/DJMAX Launcher.app"
> ```

### 게임 내 악곡 팩 구매

1. 런처의 **Steam 열기**로 Steam 설정 → 게임 중, 라이브러리 → DJMAX RESPECT V → 속성 → 일반에서 게임 내 Steam 오버레이를 허용합니다. Steam 메뉴에서 **종료**를 선택합니다.
2. 런처 하단에서 **Steam 열기** 왼쪽의 **Steam 결제용 열기**를 누르고 확인합니다. 이번 Steam 세션에만 오버레이를 허용합니다. 실행만으로 결제되지는 않습니다.
3. 게임에서 `Shift+Tab`(기본 단축키)으로 오버레이가 열리는지 확인하세요. 구매 승인은 Steam에서 직접 진행합니다.
4. 게임 종료 후 런처가 결제용 Steam에 종료를 요청합니다. Steam이 남아 있으면 직접 종료하세요. 다음 **DJMAX RESPECT V 실행**부터는 오버레이가 다시 차단됩니다.

Steam 설정과 Wine 레지스트리는 런처가 변경하지 않습니다. 일반 플레이와 영점 측정에는 일반 실행을 권장합니다. 오버레이 표시 여부는 Steam과 Wine 환경에 따라 다를 수 있습니다. v0.2.7 엔진을 이미 사용 중이면 앱만 교체하세요.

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

| 구분 | 맥북 내장 환경 (내장 120Hz + 내장 스피커) | 데스크 환경 (외장 144Hz↑ 모니터 + 유선 이어폰) |
|---|---|---|
| **오디오 지연** | 약 `18 ~ 27 ms` (`MacCoreASIO 64`) | 약 `4 ~ 5.5 ms` (`MacCoreASIO 64`) |
| **DISPLAY (F10)** | `Windowed`, 16:9(`1280×720`~`1920×1080`), 계단현상 방지 `Off`, **`120`** 또는 **`240 fps`** | `Windowed`, 16:9 창모드, 계단현상 방지 `Off`, **`Unlimited`** 또는 **`240 fps`** |
| **SOUND (F10)** | `[ASIO] DJMAX Mac CoreASIO`, 버퍼 `최소(64)`, 백그라운드 소리 `OFF` | 동일 |
| **CONTROL (F10)** | `입력 확인 빈도 1000 (1ms)`, 진동 `OFF` | 동일 |
| **GAME (F10)** | `BGA OFF` (또는 `ON`), 오프닝 `OFF`, **판정 타이밍 `+2`** (예시), 노트 출력 `0ms` | `BGA OFF` (또는 `ON`), 오프닝 `OFF`, **판정 타이밍 `+18`** (예시), 노트 출력 `0ms` |

> [!TIP]
> 판정 타이밍은 이어폰·모니터·개인 타점에 따라 달라지므로, 위 수치는 참고용으로 보시고 아래 **정밀 영점 조절기**로 본인 환경에 맞춰 측정해 주세요.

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

맥북 내장 스피커에서 유선 이어폰이나 외장 모니터로 바꾸면 소리 지연과 주사율이 달라져 기존 판정 타이밍이 어긋납니다. 런처 상단의 **영점 조절** 기능은 게임 위에 오버레이를 띄우지 않고 백그라운드에서 노트 도달 시각과 키 입력 시각을 비교해 최적의 판정 타이밍을 계산합니다.

> [!NOTE]
> 2단계 경계 교정 및 자동 중점 방식은 [DmJudge (디맥냥이)](https://github.com/rne123/DmJudge) 프로젝트의 아이디어를 참고해 원작자 허락을 받아 macOS 네이티브(Swift)로 구현했습니다.

| 1. macOS 권한 허용 (최초 1회) | 2. 기어 / 판정선 자동 감지 | 3. 1단계: 기준 눈금(`B₀`) 고정 완료 |
|---|---|---|
| ![권한 허용 안내 화면](docs/img/sync-calibrator-permissions.png) | ![기어 및 판정선 자동 감지 화면](docs/img/sync-calibrator-gear.jpg) | ![1단계 기준 눈금 교정 완료 화면](docs/img/sync-calibrator-baseline.png) |

1. **권한 허용 (최초 1회)**: **영점 조절** 창에서 `화면 기록`과 `입력 모니터링` 권한을 허용하고 런처를 다시 엽니다.
2. **기어 · 판정선 · 키 설정**: 버튼 모드(`4B/5B/6B/8B`)와 키 배열(`DFJK` · `DFKL` 등)을 맞춘 뒤, 곡 플레이 화면에서 **게임 화면 스냅샷 가져오기 → 기어 + 판정선 자동 감지**를 누릅니다. *(초반 키 가이드가 사라진 화면에서 감지하면 정확합니다.)*
3. **1단계 — 기준 눈금(`B₀`) 화면별 교정**: 인게임 `FAST/SLOW`를 켠 상태로 쉬운 곡(`MX 10↓`)에서 **살짝 빠르게 1판(`FAST 20회↑`) + 살짝 늦게 1판(`SLOW 20회↑`)** 을 연속 플레이한 뒤 종료합니다.
   - *적정 판정을 아직 모른다면 1단계 동안만 소리를 끄고 노란 판정선 위(FAST)·아래(SLOW)를 보고 치면 쉽게 표본을 모을 수 있습니다.*
4. **2단계 — 자동 중점 & 다곡 통합 영점**: 인게임 `FAST/SLOW`를 끄고 평소 난이도로 플레이합니다. 오차가 `±5ms` 이내면 바로 저장하거나, 서로 다른 **2~5곡을 누적**해 곡별 편차까지 평균화한 통합 영점으로 확정할 수 있습니다. *(저장 후 출력 장치나 버퍼를 바꾸면 지연 차이를 `1ms` 단위로 자동 환산합니다.)*

> **여러 화면을 쓰는 경우**  런처는 macOS가 제공하는 화면 식별자와 최대 주사율을 조합해 판정선 높이와 `B₀`를 따로 저장합니다. 같은 모델도 화면별로 구분하며 이름 옆에 짧은 식별자를 표시합니다. 기존 설정을 옮길 때 같은 이름의 모니터가 여러 대라면 기존에 사용한 한 대만 연결한 뒤 런처를 여세요. 식별자가 없는 어댑터에서는 연결 포트를 바꾸면 새 화면으로 인식될 수 있습니다. 새 화면에서는 판정선을 확인하고 1단계를 진행하세요. **이 화면 눈금 초기화**를 눌러도 다른 화면의 눈금과 저장된 판정값은 유지됩니다.
>
> **현재 값 저장**은 현재 오디오 장치와 화면 조합의 판정값만 저장합니다. 화면을 바꾸면 해당 화면의 눈금과 추천값을 불러옵니다. 게임의 판정 타이밍은 **F10 → GAME**에서 직접 맞춰 주세요.

---

## 추가 가이드

<details>
<summary><b>🍎 macOS 필수 체크 및 방해 금지 모드 자동화 (1분 설정)</b></summary>

<br>

- **저전력 모드 OFF**: `시스템 설정 > 배터리`에서 켜져 있으면 120Hz 화면이 60Hz로 내려갑니다.
- **고정 키, 느린 키 OFF**: `시스템 설정 > 손쉬운 사용 > 키보드`에서 꺼 두어야 Shift 연타 시 간섭이 없습니다.
- **다른 앱 창 숨기기** — 고급 설정에서 **게임 실행 시 다른 앱 창 숨기기**를 켜면 아래에 **게임 복귀 시 다시 연 앱도 숨기기**가 나타납니다. 두 번째 옵션은 기본값이 꺼짐입니다. Steam을 열기 전에 켜 두면 게임에서 다른 앱으로 전환했다가 돌아올 때 그 앱의 모든 창을 숨깁니다. 다른 모니터의 창도 포함됩니다. Steam 결제용 세션에서는 복귀 시 숨기기를 건너뜁니다. 숨긴 앱에서 실행 중인 빌드, 다운로드, 동영상 등은 계속될 수 있습니다.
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
- **DXMT**: `d3d11.preferredMaxFrameRate=0`, `dxgi.forceSDR=True` 설정 사용. 실제 출력 방식은 Metal HUD에서 확인
- **MacCoreASIO (`driver/maccoreasio/`)**: 확장형 락프리 링버퍼(대형 4096프레임 콜백 대응) + 원자 시계(`mach_continuous_time`), 시작 전 사전 충전, 언더런 자동 재동기화
- **WatchdogGuard**: 게임과 `wineserver`는 P-코어 최우선, `steamwebhelper`는 20초 간격으로 새 프로세스를 확인해 백그라운드 우선순위 적용, 비정상 종료 시 macOS 설정 자동 복구

#### CLI 진단 명령어 (`djmax-cli`)

게임 세션은 런처와 CLI 중 한 곳에서 관리합니다. 다른 세션이 실행 중일 때는 중복 실행과 수동 복구를 차단합니다. 읽기 전용 진단은 계속 사용할 수 있습니다.

```bash
CLI="/Applications/DJMAX Launcher.app/Contents/Resources/djmax-cli"

"$CLI" doctor        # 엔진, CoreAudio 지연, SSD 용량, 손쉬운 사용 키 점검
"$CLI" audio-probe   # 현재 출력 장치의 버퍼 및 스트림 지연(ms) 조회
"$CLI" hud-report    # Metal HUD 로그 프레임 간격(p50/p95/p99/p99.9/최대) 분석
"$CLI" hud-report --hz 165  # 고정 165Hz의 2·3주기 이상 Present 간격과 같은 표본의 GPU 시간 확인
"$CLI" recover       # 비정상 종료 후 macOS 오디오 및 입력기 수동 복구
```

`--hz`에는 모니터의 고정 주사율을 입력합니다. 게임을 종료한 다음 저장된 로그를 읽으므로 플레이 중 작업이 추가되지 않습니다. 게임의 Present 간격이 길어진 횟수와 실제 모니터의 화면 누락 횟수는 다를 수 있습니다. 로그에는 메뉴와 로딩도 포함되며, `Direct` 또는 `Composited` 상태는 플레이 중 HUD 상단에서 별도로 확인하세요.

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
