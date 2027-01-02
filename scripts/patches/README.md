# Custom Wine Patches (CrossOver 26.3.0 Open-Source Base, LGPL-2.1)

이 디렉토리는 `./scripts/build-custom-engine.sh`가 오픈소스 `crossover-sources-26.3.0.tar.gz` (`Wine 11.0` + MSync)를 빌드할 때 적용하는 패치 6개를 보관합니다.

> **원칙:** 게임 실행 파일(`DJMAX RESPECT V.exe`)이나 안티치트 모듈은 일절 수정하지 않으며, 오직 오픈소스 Wine 계층만 최적화합니다.

## 적용 패치 목록

1. **`01-winecoreaudio-lowlatency-period.patch` (`dlls/winecoreaudio.drv/coreaudio.c`)**
   - WASAPI의 최소 주기(5ms)를 환경변수 `DJMAX_AUDIO_PERIOD_FRAMES`(32 / 64 / 128 frames @ 48kHz = 0.67ms ~ 2.67ms)로 낮춥니다. 상위 계층인 `mmdevapi/client.c`의 `get_periods`는 기본 주기를 최소 10ms로 유지합니다. 하드웨어 버퍼와 샘플레이트는 런처에서 원래 설정을 기록한 뒤 조정하고 실제 적용 여부를 확인합니다.

2. **`02-kernelbase-steam-inproc-gpu.patch` (`dlls/kernelbase/process.c`)**
   - DXMT는 별도 GPU 프로세스의 cross-process DXGI 스왑체인을 지원하지 않아 Steam 로그인 창이 검은 화면으로 출력됩니다.
   - `DJMAX_STEAM_INPROC_GPU=1`이 설정된 경우 `CreateProcessInternalW`가 `steamwebhelper.exe` 실행 인자에 `--in-process-gpu --no-sandbox`를 자동 추가해, Steam 원본 파일을 전혀 건드리지 않고 Metal 렌더링을 정상화합니다.

3. **`03-mfplat-dxmt-bga-video.patch` (`dlls/mfplat/main.c`)**
   - Unity 6 `WindowsVideoMedia`가 `MFCreateDXGIDeviceManager`를 통해 DXMT 미구현 API(`IDXGIResource::GetSharedHandle`)를 호출하며 BGA 영상이 검게 나오는 문제를 해결합니다.
   - `WINE_DO_NOT_CREATE_DXGI_DEVICE_MANAGER=1` 활성화 시 `E_NOTIMPL`을 반환해, Unity `VideoPlayer`가 Apple VideoToolbox(`vtdec_hw`) + `winegstreamer` RGB32 텍스처 업로드 경로로 자동 전환되어 풀컬러 BGA를 재생하게 합니다.

4. **`04-winemac-raw-key-fastpath.patch` (`dlls/winemac.drv/cocoa_app.m`, `cocoa_event.m`)**
   - `DJMAX_RAW_KEY_FASTPATH=1` 활성화 시 일반 키 입력(`KeyDown` / `KeyUp`)과 좌·우 Shift 사이드 트랙(`FlagsChanged`)을 `-[NSApplication sendEvent:]` 메뉴·리스폰더 탐색 없이 `WineWindow`로 직결합니다. (`Cmd` 단축키와 한글 IME 입력 시에는 기존 경로 유지)
   - 매 키 입력마다 Wine 입력 스레드를 Cocoa 메인 스레드에 동기 블로킹시키던 `macdrv_using_input_method()`의 `OnMainThread` + `TISCreateInputSourceList` 호출을 입력기 변경 알림 기반 원자 캐시로 대체하고, `WineEventQueue`의 매 키 입력 `NSIndexSet` 객체 할당을 제거합니다.
   - RAW 키 경로를 켜면 PE 실행 파일 이름이 `DJMAX RESPECT V.exe`인 경우에만 `NSActivityUserInitiated | NSActivityLatencyCritical`을 요청합니다. Steam과 오버레이가 게임 이름을 인수로 받아도 요청하지 않습니다. 06 패치도 이 판별 결과를 사용합니다.

5. **`05-wineserver-registry-cache.patch` (`server/registry.c`)**
   - Wine 서버 시작 시 기존 `system.reg`를 한 번 변환해 메모리에 보관합니다. 이후 변경된 키와 상위 경로는 원래 방식으로 다시 변환합니다. 이름을 바꾸면 하위 경로도 다시 변환합니다. 한 세션에서 변경되는 키가 많을수록 재사용 범위가 줄어듭니다.
   - 30초 자동 저장, 종료 시 저장, 임시 파일 교체와 파일 형식을 유지합니다. `user.reg`, `userdef.reg` 및 명시적 내보내기는 캐시를 사용하지 않습니다.
   - 이미 있는 키를 열 때 기존 클래스 정보를 보존합니다. 저장 폴더 접근에 일시적으로 실패해도 다음 저장을 예약하며, 쓰기나 파일 길이 변경이 실패하면 변경 표시를 유지합니다.
   - 캐시는 최대 8MiB이며 키마다 위치와 길이 정보를 추가합니다. 새 환경, 링크 파일, 용량 초과, 캐시 준비 실패 또는 실행 중 레지스트리 복원 시 원래 변환 방식을 사용합니다. 새 Wine 서버를 시작할 때 `DJMAX_REGISTRY_CACHE=0`으로 끌 수 있습니다.

6. **`06-winemac-game-menu-bar.patch` (`dlls/winemac.drv/macdrv_main.c`, `macdrv_cocoa.h`, `cocoa_app.m`)**
   - `DJMAX_AUTO_HIDE_MENU_BAR=1`일 때 Wine이 실행한 Windows 이미지의 파일명이 `DJMAX RESPECT V.exe`와 일치하는 프로세스에서만 작동합니다. Steam 인수에 게임 이름이 있더라도 Steam 창 자체에는 적용되지 않습니다.
   - 게임 활성화 시 AppKit의 `AutoHideMenuBar`와 `AutoHideDock`을 함께 사용합니다. 기존 전체 화면이나 메뉴 막대 숨김 정책을 덮어쓰지 않습니다. 포커스 전환과 종료 시 복원은 AppKit이 처리하며 전역 설정 변경과 상시 폴링이 없습니다.
   - 기존 공개 v0.2.7 드라이버에는 이 기능이 없습니다. 런처는 엔진 점검 시 설치된 `winemac.so`의 지원 여부를 확인합니다. 변경한 옵션을 적용하려면 새 Steam 세션이 필요합니다.
   - 검증할 때는 시스템 메뉴 막대가 보이는 창모드에서 옵션을 끈 경우와 켠 경우를 비교합니다. 게임에서 다른 앱으로 전환, 게임 복귀, 종료 순서로 자동 숨김이 게임에만 적용되는지 확인합니다. Steam 결제용 실행과 게임 이름을 인수로 받는 별도 프로그램도 확인합니다.

## 오디오 드라이버 회귀 테스트

프로젝트 루트에서 실행합니다. 실제 오디오 장치는 열지 않습니다. 가상의 CoreAudio 장치를 통해 초기화 실패, 중복 열기, 연속 렌더링, 종료와 장치 변경 알림이 겹치는 상황을 검증합니다.

```bash
clang -O2 -fsanitize=undefined -fno-sanitize-recover=all Tests/Audio/driver-lifecycle.c \
  -framework AudioToolbox -framework CoreAudio -o /tmp/djmax-asio-test
/tmp/djmax-asio-test
```

## 레지스트리 저장 회귀 테스트

macOS에서 MinGW-w64를 설치한 뒤 테스트할 엔진의 경로를 지정합니다. 임시 Wine 환경에서 키를 만들고 별도 세션에서 변경한 뒤 다시 시작해 하위 경로, 한글 키, 기존 키의 클래스, 값 변경, 삭제, 휘발성 키 및 사용자 설정을 확인합니다.

```bash
engine="$HOME/Library/Application Support/DJMAXMac/Engines/wine-djmax-patched"
bash Tests/Wine/registry-cache.sh "$engine"
DJMAX_REGISTRY_CACHE=0 bash Tests/Wine/registry-cache.sh "$engine"
```
