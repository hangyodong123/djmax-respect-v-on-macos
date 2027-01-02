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
| **프레임과 노트 낙하** | 알림, HDR 전환, BGA 부하로 미세 끊김 발생 | 다른 앱 창 숨기기, 방해 금지 모드 자동화, Apple 하드웨어 가속 BGA 지원 |
| **키 입력과 판정** | 한/영 꼬임, 절전 모드, Steam 백그라운드 부하 간섭 | 일반 키와 좌/우 Shift 직결 전달, 영문 입력기 자동 고정, Steam 백그라운드 부하를 저전력 코어(E-코어)로 격리 |
| **정밀 영점 조절기** | 이어폰이나 모니터를 바꿀 때마다 감으로 판정 재조정 | 플레이 중 타점 오차(`ms`)를 측정해 최적 판정값을 추천하고, 새 출력에서 기존 값과 지연 환산값을 비교해 선택 |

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

1. [GitHub Releases](https://github.com/hangyodong123/djmax-respect-v-on-macos/releases/latest)에서 **DJMAX-Launcher-v0.2.11.dmg**를 내려받아 열고 **DJMAX Launcher.app**을 **Applications** 폴더로 옮깁니다.
2. 앱을 열고 화면 순서대로 클릭합니다.
   - **원클릭 엔진 설치** → **원클릭 Steam 설치** → **Steam 열기**로 게임 설치 → **DJMAX RESPECT V 실행**
3. 내장 SSD 용량이 부족하면 런처의 **저장 폴더 변경 (외장 SSD)...** 버튼으로 게임 폴더만 외장 SSD에 연결할 수 있습니다.

> [!TIP]
> **기존 사용자**는 DJMAX, Steam, 런처를 완전히 종료한 뒤 앱을 교체하세요. 기존 전용 엔진이 v0.2.0 또는 v0.2.7이면 새 런처에서 **엔진 업데이트**를 한 번 눌러 v0.2.11로 갱신하세요. 백그라운드에 Steam이 남아 있으면 Steam 메뉴에서 종료하고 다시 시도하세요. 설치된 게임과 영점 설정은 유지됩니다. ([변경 이력](CHANGELOG.md))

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

Steam 설정과 Wine 레지스트리는 런처가 변경하지 않습니다. 일반 플레이와 영점 측정에는 일반 실행을 권장합니다. 오버레이 표시 여부는 Steam과 Wine 환경에 따라 다를 수 있습니다.

<details>
<summary><b>🛠 소스 코드에서 직접 빌드하기 (개발자용, Homebrew 필요)</b></summary>

<br>

```bash
git clone https://github.com/hangyodong123/djmax-respect-v-on-macos.git
cd djmax-respect-v-on-macos
brew install mingw-w64  # 창 중앙 배치 도구 빌드용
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

### 런처 고급 설정 예시

MacBook Pro M4 Pro와 외장 165Hz 모니터에서 실제로 사용하는 설정입니다. 런처에서 **자동 최적 모드**를 선택하고 **고급 설정**을 펼치면 아래 항목을 확인할 수 있습니다. 자동으로 선택되는 버퍼와 프레임 제한은 Mac 기종과 저전력 모드에 따라 달라집니다.

![창 중앙 배치와 앱 정리, 방해 금지 모드를 켜고 MacCoreASIO 64 Samples와 DXMT 제한 없음을 선택한 고급 설정](docs/img/launcher-advanced.png)

| 구분 | 설정 항목 | 사용값 |
|---|---|---|
| 사용자 편의 옵션 | 창 중앙 배치 · 실행 전 종료할 앱 묻기 · 다른 앱 창 숨기기 | **켬** |
| | 게임 복귀 시 다시 연 앱도 숨기기 | **끔** |
| | 게임 중 메뉴 막대 자동 숨기기 | **선택** · 지원 드라이버 필요 |
| | 게임 중 방해 금지 모드 자동화 | **켬** · [단축어 2개 필요](#추가-가이드) |
| 엔진 · 사운드 | 엔진 트랙 | DJMAX Custom Low-Latency |
| | 오디오 백엔드 · 세부 버퍼 | MacCoreASIO 직결 · 초저지연 **64 Samples** |
| | 48,000 Hz 원음 샘플레이트 잠금 | **켬** |
| 키보드 · 렌더링 · 디버그 | 수동 주사율 제한 (DXMT) | **제한 없음** |
| | 영문(ABC) 입력기 잠금 및 키 길게 누르기 차단 · 키 입력 직결 패스트패스 | **켬** |
| | XDR/HDR 합성 우회 · 초기 창모드 고정 · VideoToolbox BGA 가속 · Steam 백그라운드 크로미움 경량화 | **켬** |
| | Metal Performance HUD 표시 | **끔** · 프레임을 진단할 때만 켬 |

### 프레임 드랍으로 노트가 끊겨 보일 때

**매분 00초쯤 노트가 잠깐 끊긴다면** 고급 설정 → 사용자 편의 옵션 → **게임 중 메뉴 막대 자동 숨기기**를 켜 보세요. 시계와 상태 아이콘이 갱신될 때 생길 수 있는 화면 표시 지연을 줄이는 데 도움이 됩니다. [06번 패치](scripts/patches/README.md)가 포함된 전용 엔진에서 사용할 수 있습니다.

**인게임 F10 → DISPLAY → 초당 프레임 제한**에서 같은 곡을 `Unlimited`와 `240 fps`로 비교해 보세요. `240 fps`에서도 끊김이 남거나 노트 잔상이 더 거슬린다면 `Unlimited`를 유지해도 됩니다. 런처의 **수동 주사율 제한 (DXMT)**은 `제한 없음`으로 유지하세요.

아래 항목도 프레임에 영향을 줄 수 있습니다. 한 번에 하나씩 바꾸고 같은 곡에서 비교해 보세요.

- **배터리 위젯 등 바탕화면 위젯**은 주기적으로 정보를 갱신합니다. 자주 갱신되는 위젯을 잠시 제거하고 플레이해 보세요.
- **VPN 앱 등 백그라운드 앱**은 창을 숨겨도 업데이트 확인이나 동기화를 계속할 수 있습니다. 게임 전에 작업을 저장하고 사용하지 않는 앱을 종료하세요. 업무나 보안상 필요한 VPN은 그대로 두세요.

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

오디오 출력이나 모니터를 바꾸면 판정 타이밍이 달라질 수 있습니다. 런처 상단의 **영점 조절** 기능은 게임 위에 오버레이를 띄우지 않고 백그라운드에서 노트 도달 시각과 키 입력 시각을 비교해 최적의 판정 타이밍을 계산합니다.

> [!NOTE]
> 2단계 경계 교정 및 자동 중점 방식은 [DmJudge (디맥냥이)](https://github.com/rne123/DmJudge) 프로젝트의 아이디어를 참고해 원작자 허락을 받아 macOS 네이티브(Swift)로 구현했습니다.

| 1. macOS 권한 허용 (최초 1회) | 2. 기어 / 판정선 자동 감지 | 3. 1단계: 기준 눈금(`B₀`) 고정 완료 |
|---|---|---|
| ![권한 허용 안내 화면](docs/img/sync-calibrator-permissions.png) | ![기어 및 판정선 자동 감지 화면](docs/img/sync-calibrator-gear.jpg) | ![1단계 기준 눈금 교정 완료 화면](docs/img/sync-calibrator-baseline.png) |

> [!TIP]
> **영점 조절 전에 두 옵션을 OFF로 설정하는 것을 권장합니다.** 일시정지 화면이나 키 가이드가 기어와 판정선 인식을 방해할 수 있습니다.
>
> - **인게임 옵션 → 포커스 아웃 시 자동 PAUSE OFF**를 권장합니다. 런처로 전환해도 일시정지 화면이 기어를 가리지 않습니다.
> - **인게임 Custom HUD → 키 가이드 OFF**를 권장합니다. 곡 초반의 키 안내선을 실제 판정선으로 잘못 인식할 가능성이 줄어듭니다.

1. **권한 허용 (최초 1회)**: **영점 조절** 창에서 `화면 기록`과 `입력 모니터링` 권한을 허용하고 런처를 다시 엽니다.
2. **기어 · 판정선 · 키 설정**: 버튼 모드(`4B/5B/6B/8B`)와 키 배열(`DFJK` · `DFKL` 등)을 맞춘 뒤, 곡 플레이 화면에서 **게임 화면 스냅샷 가져오기 → 기어 + 판정선 자동 감지**를 누릅니다. 파란 선이 기어 양쪽 경계에, 노란 선이 실제 판정선에 맞는지 확인합니다.
3. **1단계 — 기준 눈금(`B₀`) 화면별 교정**: 인게임 `FAST/SLOW`를 켠 상태로 쉬운 곡(`MX 10↓`)에서 **살짝 빠르게 1판(`FAST 20회↑`) + 살짝 늦게 1판(`SLOW 20회↑`)** 을 연속 플레이한 뒤 종료합니다.
   - *적정 판정을 아직 모른다면 1단계 동안만 소리를 끄고 노란 판정선 위(FAST)·아래(SLOW)를 보고 치면 쉽게 표본을 모을 수 있습니다.*
4. **2단계 — 자동 중점 & 다곡 통합 영점**: 인게임 `FAST/SLOW`를 끄고 평소 난이도로 플레이합니다. 오차가 `±5ms` 이내면 바로 저장하거나, 서로 다른 **2~5곡을 누적**해 곡별 편차까지 평균화한 통합 영점으로 확정할 수 있습니다.

> **여러 화면을 쓰는 경우**  런처는 macOS가 제공하는 화면 식별자와 최대 주사율을 조합해 판정선 높이와 `B₀`를 따로 저장합니다. 같은 모델도 화면별로 구분하며 이름 옆에 짧은 식별자를 표시합니다. 기존 설정을 옮길 때 같은 이름의 모니터가 여러 대라면 기존에 사용한 한 대만 연결한 뒤 런처를 여세요. 식별자가 없는 어댑터에서는 연결 포트를 바꾸면 새 화면으로 인식될 수 있습니다. 새 화면에서는 판정선을 확인하고 1단계를 진행하세요. **이 화면 눈금 초기화**를 눌러도 다른 화면의 눈금과 저장된 판정값은 유지됩니다.
>
> **현재 값 저장**은 현재 오디오 장치와 화면 조합의 판정값만 저장합니다. 화면을 바꾸면 해당 화면의 눈금과 추천값을 불러옵니다. 게임의 판정 타이밍은 **F10 → GAME**에서 직접 맞춰 주세요.
>
> **새 오디오 출력**을 연결하면 같은 화면의 기존 판정값과 오디오 지연 차이를 반영한 환산값을 비교할 수 있습니다. 다른 화면의 기록 등으로 계산한 임시 값은 직접 확인하세요. 기본 입력값은 기준 프로필의 기존 값입니다. 예를 들어 기존 값이 `+18`이고 예상 지연이 14ms 늘었다면 `+18`과 `+4` 중 고르거나 **직접 측정으로 이동**을 누르세요. 소리 지연만큼 타점이 이동한다고 가정한 환산이므로 두 출력의 실측 영점이 같을 수도 있습니다. 선택은 조절기 입력란에만 반영되며 **현재 값 저장**을 눌러야 저장됩니다. 같은 화면·백엔드·지연 조건으로 돌아오면 저장값을 우선하고, 같은 출력의 버퍼만 바뀌면 기존대로 환산합니다.

---

## 추가 가이드

<details>
<summary><b>🍎 macOS 필수 체크 및 방해 금지 모드 자동화 (1분 설정)</b></summary>

<br>

- **저전력 모드 OFF**: `시스템 설정 > 배터리`에서 켜져 있으면 120Hz 화면이 60Hz로 내려갑니다.
- **고정 키, 느린 키 OFF**: `시스템 설정 > 손쉬운 사용 > 키보드`에서 꺼 두어야 Shift 연타 시 간섭이 없습니다.

#### 런처의 고급 설정 → 사용자 편의 옵션

- **게임 실행 시 창을 화면 중앙에 배치** — 기본값은 켜짐입니다. 창모드로 실행하면 게임 창이 열린 모니터의 중앙에 한 번만 배치합니다. 이후에는 자유롭게 이동할 수 있습니다. 마지막 위치를 유지하려면 실행 전에 이 옵션을 끄세요.
- **게임 실행 전 종료할 앱 묻기** — 기본값은 켜짐입니다. 런처에서 **DJMAX RESPECT V 실행**을 누르면 현재 실행 중인 일반 앱 목록이 열립니다. 매번 선택이 비어 있으며 **그대로 실행**하거나 앱을 골라 **선택 종료 후 실행**을 누를 수 있습니다. 선택한 앱의 모든 창에 영향을 주므로 먼저 작업을 저장하세요. 8초 안에 닫히지 않으면 직접 확인하거나 남은 앱을 두고 실행할 수 있습니다. 강제 종료하지 않으며 게임 시작을 취소해도 이미 종료한 앱은 다시 열리지 않습니다. Steam 열기와 결제용 실행에는 적용되지 않습니다.
- **게임 중 메뉴 막대 자동 숨기기** — 고급 설정 → 사용자 편의 옵션에서 켜면 창모드에서도 DJMAX가 앞에 있는 동안 메뉴 막대와 Dock이 함께 숨겨집니다. 포인터를 화면 가장자리로 가져가면 다시 나타납니다. 다른 앱으로 전환하거나 게임을 종료하면 해당 앱의 표시 방식으로 돌아갑니다. macOS의 메뉴 막대 설정은 그대로 유지합니다. 일반 Steam에서 게임을 나중에 시작해도 적용되며, 결제용 실행은 제외됩니다. 변경 후 기존 Steam 세션을 종료해야 한다는 안내가 나오면 Steam 메뉴에서 종료하고 다시 실행하세요.
  - 기본값은 꺼짐입니다. [06번 패치](scripts/patches/README.md)가 포함된 전용 엔진이 필요합니다. v0.2.11 전용 엔진에 포함되어 있습니다. 구형 공개 엔진 또는 기본 Wine에서는 옵션이 비활성화됩니다.
- **게임 실행 시 다른 앱 창 숨기기** — 이 옵션을 켜면 아래에 **게임 복귀 시 다시 연 앱도 숨기기**가 나타납니다. 두 번째 옵션은 기본값이 꺼짐입니다. Steam을 열기 전에 켜 두면 게임에서 다른 앱으로 전환했다가 돌아올 때 그 앱의 모든 창을 숨깁니다. 다른 모니터의 창도 포함됩니다. Steam 결제용 세션에서는 복귀 시 숨기기를 건너뜁니다. 숨긴 앱에서 실행 중인 빌드, 다운로드, 동영상 등은 계속될 수 있습니다.
- **게임 중 방해 금지 모드 자동화 (Apple 단축어 연동)** — 게임 중 알림 배너로 인한 끊김을 줄이려면 macOS **단축어** 앱에서 아래 두 단축어를 만들고 이 옵션을 켜세요. 게임 실행과 종료에 맞춰 방해 금지 모드가 자동으로 전환됩니다.
  1. `DJMAX 방해금지 켜기` → 액션: **집중 모드 설정** → 방해 금지 모드를 **끌 때까지 켬**
  2. `DJMAX 방해금지 끄기` → 액션: **집중 모드 설정** → 방해 금지 모드를 **끔**

</details>

<details>
<summary><b>⚙️ 개발자용 기술 상세 (Wine 패치, MacCoreASIO, CLI)</b></summary>

<br>

#### 커스텀 CrossOver 26.3.0 Wine 패치 (`scripts/patches/`)
- `01-winecoreaudio-lowlatency-period.patch`는 WASAPI의 최소 주기를 `DJMAX_AUDIO_PERIOD_FRAMES`에 맞춥니다. 48kHz에서 64샘플은 약 1.33ms입니다. Wine의 `mmdevapi` 기본 주기는 10ms이며 MacCoreASIO는 별도 경로를 사용합니다.
- `02-kernelbase-steam-inproc-gpu.patch`: `steamwebhelper.exe`에 `--in-process-gpu` 자동 적용 (DXMT Steam 검은 화면 해결)
- `03-mfplat-dxmt-bga-video.patch`: Unity 6 `VideoPlayer` 경로 정리로 Apple VideoToolbox 풀컬러 BGA 지원 (`GPU < 1ms`)
- `04-winemac-raw-key-fastpath.patch`: 일반 키 및 좌/우 Shift 직결, IME 상태 캐싱, 게임 프로세스 내부 `NSActivityLatencyCritical` 적용
- `05-wineserver-registry-cache.patch`는 v0.2.11 전용 엔진에서 변경되지 않은 `system.reg` 구간을 재사용해 주기적 저장 시간을 줄입니다. [적용 조건과 검증 방법](scripts/patches/README.md)
- `06-winemac-game-menu-bar.patch`는 게임이 활성화된 동안 선택적으로 메뉴 막대와 Dock을 자동으로 숨깁니다. 다른 앱으로 전환하면 macOS가 표시 방식을 복원합니다.

#### 오디오, 화면, 프로세스 격리
- **DXMT**: `d3d11.preferredMaxFrameRate=0`, `dxgi.forceSDR=True` 설정 사용. 실제 출력 방식은 Metal HUD에서 확인
- **MacCoreASIO (`driver/maccoreasio/`)**: 확장형 락프리 링버퍼(대형 4096프레임 콜백 대응) + 원자 시계(`mach_continuous_time`), 시작 전 사전 충전, 언더런 자동 재동기화
- **프로세스 우선순위**를 높이는 대상은 게임입니다. 공유 `wineserver`의 우선순위는 유지하며 20초마다 새 `steamwebhelper`를 확인해 백그라운드 우선순위를 적용합니다.
- **설정 복구**는 게임 종료 시 수행하며 비정상 종료 후에는 다음 실행 시 재시도합니다. 복구가 계속 실패하면 **복구 재시도 및 관리**에서 남은 항목을 확인하고 백업 후 자동 복구 대상에서 제외할 수 있습니다.
- **v0.2.11 전용 엔진**에서는 런처가 원래 오디오 설정을 기록한 뒤 샘플레이트와 버퍼를 조정합니다. **엔진 업데이트**는 기존 Bottle에 설치된 ASIO 드라이버도 함께 갱신합니다. 구형 엔진에서는 원래 버퍼를 기록하지 못했거나 **Steam 열기**로 시작한 경우에 ASIO를 비활성화합니다.

#### CLI 진단 명령어 (`djmax-cli`)

게임 세션은 런처와 CLI 중 한 곳에서 관리합니다. 다른 세션이 실행 중일 때는 중복 실행과 수동 복구를 차단합니다. 읽기 전용 진단은 계속 사용할 수 있습니다.

```bash
CLI="/Applications/DJMAX Launcher.app/Contents/Resources/djmax-cli"

"$CLI" doctor        # 엔진, CoreAudio 지연, SSD 용량, 손쉬운 사용 키 점검
"$CLI" audio-probe   # 현재 출력 장치의 버퍼 및 스트림 지연(ms) 조회
"$CLI" hud-report --list    # 최신 원본은 0번, 이후 번호는 최근 기록 순서
"$CLI" hud-report --session 1 --minutes --hz 165  # 직전 세션의 분 경계 비교
"$CLI" hud-report    # Metal HUD 로그 프레임 간격(p50/p95/p99/p99.9/최대) 분석
"$CLI" hud-report --hz 165  # 고정 165Hz의 2·3주기 이상 Present 간격과 같은 표본의 GPU 시간 확인
"$CLI" recover       # 비정상 종료 후 macOS 오디오 및 입력기 수동 복구
```

HUD를 켜고 새 Steam 세션을 시작하면 직전 원본을 `~/Library/Application Support/DJMAXMac/HUD-History/`로 옮깁니다. 최신 `last-hud-session.log`와 이전 원본 최대 5개를 보관합니다. **HUD 기록 보기**로 Finder에서 확인하세요. Steam을 재사용하면 같은 파일에 이어 쓰며, 게임이 여러 개라면 `--pid 게임PID`로 구분합니다. 원본에는 Wine의 다른 진단 출력과 로컬 경로도 들어갈 수 있으니 공유 전에 확인하세요.

HUD의 번호 증가량은 기록된 표본 수와 다를 수 있습니다. 번호 공백으로 화면 드롭률을 추정하지 마세요. `--minutes`는 25ms 이상 간격의 종료 시각이 서로 다른 30초 구간 세 곳 이상에서 같은 위치(50ms 폭)에 모이면 그 위치와 구간 수도 표시합니다. 메뉴와 로딩이 포함되며 원인 앱은 식별하지 않습니다.

`--minutes`는 HUD 기록 시각과 Present 간격으로 프레임 시각을 역산합니다. 매분 00초와 비교 시점인 15·30·45초 직후 100ms 동안 12ms 이상 간격이 한 번이라도 있는 구간의 비율을 표시합니다. 단일 PID에서 표본 5개 이상이고 첫 25ms와 마지막 25ms에 모두 표본이 있는 구간만 집계합니다. `--hz`를 함께 지정하면 해당 주사율 한 주기와 일치하는 간격(165Hz 기준 6.06ms)이 있는 구간도 비교합니다. 이 수치만으로 화면 누락이나 표시 방식 전환을 단정할 수 없습니다.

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
