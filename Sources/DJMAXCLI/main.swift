import Foundation
import DJMAXCore

@main
struct DJMAXCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let subcommand = args.first ?? "doctor"

        // Read-only diagnostics stay available while a game is running.
        let lease: LauncherLease?
        do {
            lease = ["launch", "recover", "init-bottle", "install-steam"].contains(subcommand)
                ? try LauncherLease.beginSession() : nil
        } catch {
            print("오류: \(error.localizedDescription)")
            exit(1)
        }
        defer { withExtendedLifetime(lease) {} }
        switch subcommand {
        case "doctor":
            runDoctor()
        case "audio-probe":
            runAudioProbe()
        case "init-bottle":
            runInitBottle()
        case "recover":
            let recovery = WatchdogGuard.recoverSession()
            let logs = recovery.logs
            if recovery.state == .clean {
                print("복구할 이전 세션 변경 사항이 없습니다 (정상 상태).")
            } else {
                logs.forEach { print($0) }
                if !recovery.complete { exit(1) }
            }
        case "install-steam":
            await runInstallSteam()
        case "launch":
            let steamOnly = args.contains("--steam-only")
            await runLaunch(steamOnly: steamOnly)
        case "hud-report":
            let latest = LauncherPaths.lastHUDLogURL
            if args.contains("--list") {
                guard args.count == 2 else {
                    print("--list는 다른 분석 옵션과 함께 사용할 수 없습니다.")
                    exit(2)
                }
                let logs = [latest] + HUDLogHistory.previous(for: latest)
                var found = false
                for (index, path) in logs.enumerated() {
                    guard let values = try? path.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                          let date = values.contentModificationDate else { continue }
                    found = true
                    print("[\(index)] \(date.formatted(date: .numeric, time: .standard))  \(values.fileSize ?? 0) bytes  \(path.path)")
                }
                if !found { print("저장된 HUD 기록이 없습니다.") }
                return
            }
            var session: Int?
            var skipLines = 0
            var lastLines: Int? = nil
            var customPath: String? = nil
            var pidFilter: String? = nil
            var refreshHz: Double?
            let tail = Array(args.dropFirst())
            var i = 0
            var seen = Set<String>()
            while i < tail.count {
                guard seen.insert(tail[i]).inserted else {
                    print("같은 HUD 옵션을 여러 번 지정했습니다. \(tail[i])")
                    exit(2)
                }
                if tail[i] == "--minutes" {
                    i += 1
                } else if tail[i] == "--session" {
                    guard i + 1 < tail.count, let index = Int(tail[i + 1]), index >= 0 else {
                        print("--session 뒤에 --list로 확인한 기록 번호를 입력해 주세요.")
                        exit(2)
                    }
                    session = index
                    i += 2
                } else if tail[i] == "--hz" {
                    guard i + 1 < tail.count, let hz = Double(tail[i + 1]), hz.isFinite, (1...1000).contains(hz) else {
                        print("--hz 뒤에 모니터의 고정 주사율을 입력해 주세요. 예: --hz 165")
                        exit(2)
                    }
                    refreshHz = hz
                    i += 2
                } else if tail[i] == "--skip", i + 1 < tail.count, let v = Int(tail[i + 1]), v >= 0 {
                    skipLines = v; i += 2
                } else if tail[i] == "--last", i + 1 < tail.count, let v = Int(tail[i + 1]), v > 0 {
                    lastLines = v; i += 2
                } else if tail[i] == "--file", i + 1 < tail.count,
                          !tail[i + 1].isEmpty, !tail[i + 1].hasPrefix("--") {
                    customPath = tail[i + 1]; i += 2
                } else if tail[i] == "--pid", i + 1 < tail.count,
                          tail[i + 1] == "unknown" || (Int32(tail[i + 1]) ?? 0) > 0 {
                    pidFilter = tail[i + 1]; i += 2
                } else {
                    print("HUD 옵션 또는 값이 잘못되었습니다. \(tail[i])")
                    exit(2)
                }
            }
            if let session {
                let logs = [latest] + HUDLogHistory.previous(for: latest)
                guard customPath == nil, logs.indices.contains(session) else {
                    print("--file과 --session 중 하나만 사용하고 --list에서 기록 번호를 확인해 주세요.")
                    exit(2)
                }
                customPath = logs[session].path
            }
            runHUDReport(
                logPath: customPath ?? latest.path,
                skipLines: skipLines,
                lastLines: lastLines,
                pidFilter: pidFilter,
                refreshHz: refreshHz,
                compareMinutes: args.contains("--minutes")
            )
        default:
            printUsage()
        }
    }

    private static func configuration(hardware: HardwareProfile = HardwareDetector.detectHeadless()) -> LauncherConfig {
        do {
            return (try LauncherPaths.readConfig() ?? LauncherConfig()).forCurrentHardware(hardware)
        } catch {
            print("오류: config.json을 읽을 수 없습니다. 원본을 유지합니다. \(error.localizedDescription)")
            exit(1)
        }
    }

    private static func runDoctor() {
        print("====================================================")
        print("  DJMAX-Mac Low-Latency Environment Doctor")
        print("====================================================")

        let hw = HardwareDetector.detectHeadless()
        let cfg = configuration(hardware: hw).resolvingInstalledEngine()
        print("\n[0] 자동 감지된 맥 하드웨어")
        print("  • 시스템 요약        : \(hw.summaryText)")
        print("  • 저전력 모드        : \(hw.isLowPowerMode ? "ON" : "OFF")")

        let engine = EngineManager.inspectStatus()
        print("\n[1] 구동 엔진 상태")
        print("  • Rosetta 2          : \(engine.rosettaInstalled ? "설치됨 (OK)" : "미설치")")
        print("  • Baseline Wine      : \(engine.baselineWineAvailable ? (engine.baselineWineVersion ?? "설치됨") : "미설치")")
        print("  • DJMAX Custom Wine  : \(engine.patchedWineAvailable ? "설치됨" : "미빌드 (Wi-Fi 소스 빌드 대기)")")
        print("  • DXMT (D3D11->Metal): \(engine.dxmtAvailable ? "\(engine.dxmtVersion ?? "설치됨") (winemetal 통합: \(engine.winemetalIntegrated ? "OK" : "No"))" : "미설치")")

        print("\n[2] CoreAudio 실시간 사운드 파이프라인 측정")
        runAudioProbe()

        print("\n[3] 스토리지 볼륨 및 여유 공간 (디제이맥스 권장 120 GiB)")
        for vol in BottleManager.detectStorageVolumes() {
            let badge = vol.hasEnoughSpaceForDJMAX ? "충분" : "주의(용량 부족)"
            print(String(format: "  • %-26@ : %.1f GiB 여유 [%@] (%@)",
                         vol.name as NSString,
                         vol.availableGiB,
                         badge,
                         vol.path))
        }

        print("\n[4] 현재 런처 설정 프로파일")
        print("  • 플레이 모드        : \(cfg.playMode.title)")
        print("  • 오디오 백엔드      : \(cfg.audioBackend.displayName)")
        print("  • 버퍼 프리셋        : \(cfg.latencyPreset.displayName)")
        let hzLabel = cfg.targetRefreshRate > 0 ? "\(cfg.targetRefreshRate) Hz" : "제한 없음"
        print("  • 주사율 페이싱      : \(hzLabel) (DXMT_CONFIG=\"\(cfg.buildDXMTConfigString())\")")
        print("  • BGA 하드웨어 가속  : \(cfg.hardwareBGADecoding ? "ON (Apple VideoToolbox 저전력)" : "OFF")")
        print("  • Steam 경량 모드    : \(cfg.lightweightSteamMode ? "ON (백그라운드 발열 억제)" : "OFF")")
        print("  • 키보드 입력 소스   : 현재 \(InputOptimizer.currentInputSourceID() ?? "unknown") (게임 시 ABC 자동 잠금: \(cfg.lockASCIIInputSource ? "ON" : "OFF"))")
        let access = InputOptimizer.detectAccessibilityKeyInterference()
        let accessStatus = (access.stickyKeys || access.slowKeys)
            ? "주의 (\(access.stickyKeys ? "고정 키 ON" : "")\(access.stickyKeys && access.slowKeys ? ", " : "")\(access.slowKeys ? "느린 키 ON" : ""))"
            : "정상 (고정 키·느린 키 OFF)"
        print("  • 손쉬운 사용 키 간섭: \(accessStatus)")
    }

    private static func runAudioProbe() {
        do {
            let audio = try AudioOptimizer.probeDefaultOutputDevice()
            print("  • 출력 장치          : \(audio.deviceName) [\(audio.transportType)]")
            print(String(format: "  • 현재 샘플레이트    : %.0f Hz %@", audio.sampleRateHz, audio.isNative48kHz ? "(48kHz 원음 직결 · 리샘플링 0ms)" : "(게임 시 48,000Hz 자동 전환 대상)"))
            print("  • 현재 I/O 버퍼 크기 : \(audio.bufferFrameSize) Samples (지원 범위: \(audio.minBufferFrameSize)~\(audio.maxBufferFrameSize))")
            print(String(format: "  • I/O 버퍼 지연      : %.2f ms", audio.ioBufferLatencyMs))
            print(String(format: "  • 총 하드웨어 출력지연: %.2f ms (장치 %u + 스트림 %u + 안전오프셋 %u + 버퍼 %u frames)",
                         audio.totalEstimatedLatencyMs,
                         audio.deviceLatencyFrames,
                         audio.streamLatencyFrames,
                         audio.safetyOffsetFrames,
                         audio.bufferFrameSize))
            if audio.isBluetooth {
                print("  ⚠️ 경고: 현재 블루투스 오디오 장치입니다! 무선 코덱 지연(80~200ms)이 발생하므로 맥북 내장 스피커나 유선 이어폰/DAC을 사용해 주세요.")
            }
        } catch {
            print("  • 오디오 조회 실패   : \(error.localizedDescription)")
        }
    }

    private static func runInitBottle() {
        let cfg = configuration()
        do {
            let logs = try BottleManager.provisionBottle(config: cfg)
            logs.forEach { print($0) }
        } catch {
            print("오류: \(error.localizedDescription)")
            exit(1)
        }
    }

    private static func runInstallSteam() async {
        let cfg = configuration()
        do {
            let logs = try await BottleManager.downloadAndInstallSteam(config: cfg)
            logs.forEach { print($0) }
        } catch {
            print("오류: \(error.localizedDescription)")
            exit(1)
        }
    }

    private static func runLaunch(steamOnly: Bool) async {
        let cfg = configuration().resolvingInstalledEngine()
        var launchFailed = false
        var recordedOutput: UInt32?
        var activity: NSObjectProtocol?
        if !steamOnly {
            if cfg.engineTrack == .stockBaseline || !cfg.rawKeyFastpath {
                activity = InputOptimizer.beginLatencyCriticalActivity()
            }
            let session = WatchdogGuard.beginSession(config: cfg)
            recordedOutput = session.recordedOutput
            session.logs.forEach { print($0) }
        }

        do {
            let proc = try BottleManager.launchDJMAX(config: cfg, launchSteamOnly: steamOnly, recordedOutput: recordedOutput)
            print("[Launch] 실행됨 (PID \(proc.processIdentifier))...")
            if steamOnly {
                while true {
                    let pair = await BottleManager.steamProcesses()
                    guard proc.isRunning || pair.steam != nil || pair.game != nil else { break }
                    if let directGamePID = pair.game {
                        print("[Launch] Steam 내부 실행 감지 (PID \(directGamePID)) -> 저지연 부스터 적용")
                        WatchdogGuard.applySessionOptimizations(config: cfg).forEach { print($0) }
                        let boost = BottleManager.boostWineGameProcessPriorityDetailed()
                        boost.logs.forEach { print($0) }
                        let isolator = BottleManager.SteamHelperIsolator(initialPIDs: boost.isolatedHelperPIDs)
                        await centerGameIfEnabled(pid: directGamePID, config: cfg)
                        await BottleManager.waitForProcessExit(pid: directGamePID, periodicIntervalSeconds: 20.0) {
                            _ = isolator.isolateNewlySpawned()
                        }
                        WatchdogGuard.recoverIfNeeded().forEach { print($0) }
                        BottleManager.restoreSteamWebHelperPriority()
                        continue
                    }
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
            } else {
                if let pid = await BottleManager.waitForGameStart(launcher: proc) {
                    let boost = BottleManager.boostWineGameProcessPriorityDetailed()
                    boost.logs.forEach { print($0) }
                    let isolator = BottleManager.SteamHelperIsolator(initialPIDs: boost.isolatedHelperPIDs)
                    await centerGameIfEnabled(pid: pid, config: cfg)
                    await BottleManager.waitForProcessExit(pid: pid, periodicIntervalSeconds: 20.0) {
                        _ = isolator.isolateNewlySpawned()
                    }
                } else {
                    launchFailed = true
                    print("DJMAX 실행을 확인하지 못했습니다. Steam 로그인과 업데이트를 확인한 뒤 다시 실행해 주세요.")
                }
            }
        } catch {
            launchFailed = true
            print("오류: \(error.localizedDescription)")
        }

        if !steamOnly {
            let restoreLogs = WatchdogGuard.recoverIfNeeded()
            restoreLogs.forEach { print($0) }
            BottleManager.restoreSteamWebHelperPriority()
            if !launchFailed { BottleManager.cleanupOrphanedWineDevices() }
            if let activity {
                InputOptimizer.endLatencyCriticalActivity(activity)
            }
        }
        if launchFailed { exit(1) }
    }

    private static func centerGameIfEnabled(pid: pid_t, config: LauncherConfig) async {
        guard config.centerGameWindowOnLaunch else { return }
        let startup = await GameWindowPlacement.prepare(pid: pid, config: config)
        if let message = startup.message { print(message) }
    }

    private static func runHUDReport(logPath: String, skipLines: Int, lastLines: Int?, pidFilter: String?, refreshHz: Double?, compareMinutes: Bool) {
        print("====================================================")
        print("  DJMAX Frame Stability Report (Metal HUD stderr)")
        print("====================================================")
        guard FileManager.default.fileExists(atPath: logPath),
              let content = try? String(contentsOfFile: logPath, encoding: .utf8),
              let report = MetalHUDReportParser.parse(
                text: content,
                skipLeadingLines: skipLines,
                takeLastLines: lastLines,
                pidFilter: pidFilter,
                refreshHz: refreshHz,
                compareMinutes: compareMinutes
              ) else {
            print("분석할 유효한 Metal HUD 로그가 없습니다 (\(logPath)).")
            print("사용법: 런처 고급 설정에서 'Metal Performance HUD 오버레이 표시'를 켜고 플레이한 뒤 실행하세요.")
            print("옵션: djmax-cli hud-report [--list] [--session 번호 | --file 경로] [--minutes] [--hz 주사율] [--skip 앞줄제외] [--last 뒤N줄] [--pid PID]")
            exit(1)
        }

        let p999Text = report.intervalP999Ms.map { String(format: "%.2fms", $0) } ?? "표본 부족 (<1000)"

        print("  • 수집 로그 / 표본   : 유효 \(report.validLineCount)/\(report.logLineCount)줄 · 관측 \(report.collectedSamples)개")
        if report.numberingBreaks > 0 {
            print("  • 번호 불연속 경계   : \(report.numberingBreaks)/\(report.comparedBoundaries)곳 (이 중 표본 수의 2배 증가 \(report.doubleStepBoundaries)곳)")
            print("    번호 증가량이 표본 수와 다릅니다. 번호만으로 로그 유실률이나 화면 드롭률을 계산할 수 없습니다.")
        } else if report.comparedBoundaries > 0 {
            print("  • 로그 번호          : 비교 가능한 묶음 경계에서 연속")
        }
        if report.malformedLineCount > 0 || report.sequenceAnomalyCount > 0 || report.hasMixedPIDs {
            var warnings: [String] = []
            if report.malformedLineCount > 0 { warnings.append("손상·헤더전용 줄 \(report.malformedLineCount)개 제외") }
            if report.sequenceAnomalyCount > 0 { warnings.append("시작 번호가 예상보다 작은 경계 \(report.sequenceAnomalyCount)회") }
            if report.hasMixedPIDs { warnings.append("복수 PID 혼입 (\(report.detectedPIDs.joined(separator: ", "))) -> --pid 지정 권장") }
            print("  • 무결성 경고        : \(warnings.joined(separator: " · "))")
        }
        print(String(format: "  • Present 평균 속도  : %.2f FPS", report.averageFPS))
        print(String(format: "  • 프레임 간격 분포   : p50 %.2fms · p95 %.2fms · p99 %.2fms · p99.9 %@ · 최대 %.2fms",
                     report.intervalMedianMs, report.intervalP95Ms, report.intervalP99Ms, p999Text, report.intervalMaxMs))
        print("  • 긴 프레임 이벤트   : >8.33ms \(report.over8_33ms)회 · >12.50ms \(report.over12_50ms)회 · ≥16.67ms \(report.atLeast16_67ms)회 (>16.67ms \(report.over16_67ms)회) · >25.00ms \(report.over25_00ms)회 · >33.33ms \(report.over33_33ms)회")
        let partial = report.numberingBreaks > 0 || report.malformedLineCount > 0
        print("  • ≥16.67ms 최장 연속 : \(report.longestConsecutive16_67ms)표본" + (partial ? " (확인된 범위만 · 불연속 경계 제외)" : ""))
        if report.gpuMedianMs > 0 || report.gpuP99Ms > 0 {
            print(String(format: "  • GPU 렌더 시간      : p50 %.2fms · p99 %.2fms", report.gpuMedianMs, report.gpuP99Ms))
        }
        if let summary = report.refreshSummary {
            print(String(format: "  • 고정 %.2fHz 기준   : 1주기 %.2fms · ≥%.2fms %d회 · ≥%.2fms %d회",
                         summary.hz, summary.onePeriodMs, summary.twoPeriodsMs, summary.atLeastTwo,
                         summary.threePeriodsMs, summary.atLeastThree))
            print("  • 2주기 이상 간격 중 GPU 시간도 1주기 이상인 표본 \(summary.longWithGPUAtLeastOne)회")
            print("    Present 간격 기준입니다. 실제 화면 누락 횟수나 Direct 여부는 이 로그만으로 알 수 없습니다.")
        }
        if compareMinutes {
            if let summary = report.minuteSummary {
                if let group = summary.recurringLongGaps {
                    print(String(format: "  • 25ms 이상 반복 간격 : 매분 00·30초 기준 %.3f~%.3f초 부근에서 %d개 구간",
                                 Double(group.startMs) / 1000, Double(group.endMs) / 1000, group.cycles))
                    print("    30초 단위로 겹쳐 본 종료 시각입니다. 메뉴·로딩 포함, 매번 발생하거나 특정 앱이 원인이라는 의미는 아닙니다.")
                }
                let minute = summary.counts(minuteStart: true)
                let control = summary.counts(minuteStart: false)
                if minute.total > 0 && control.total > 0 {
                    print("  • 100ms 안에 12ms 이상 간격이 나온 구간 수")
                    print("    매분 00초 \(minute.long)/\(minute.total) · 비교 15·30·45초 \(control.long)/\(control.total)")
                    if let period = report.refreshSummary?.onePeriodMs {
                        print(String(format: "  • 같은 구간에서 화면 1주기(%.2fms)와 일치하는 간격이 나온 구간 수", period))
                        print("    매분 00초 \(minute.onePeriod)/\(minute.total) · 비교 15·30·45초 \(control.onePeriod)/\(control.total)")
                        print("    1주기 일치만으로 화면 누락이나 표시 방식 전환이 확인되지는 않습니다.")
                    }
                    print("    HUD 기록 시각으로 역산한 추정치입니다. 메뉴와 로딩을 포함하며 표본이 부족한 구간은 제외합니다.")
                } else {
                    print("  • 분 경계 비교에 필요한 시각 또는 표본이 부족합니다.")
                }
            } else {
                print("  • 분 경계 비교에는 단일 PID가 필요합니다. --pid로 게임을 지정하세요.")
            }
        }
        if report.sessionShaderCompileLines > 0 {
            print("  • 세션 전체 셰이더   : 컴파일·파이프라인 로그 \(report.sessionShaderCompileLines)건 (슬라이스 외 전체 세션 기준)")
        }
    }

    private static func printUsage() {
        print("""
        사용법: djmax-cli <명령>
          doctor          엔진·CoreAudio 레이턴시·SSD 여유 공간·손쉬운 사용 키 통합 진단
          audio-probe     현재 맥북 오디오 출력 지연시간(ms) 정밀 측정
          hud-report      Metal HUD 원본 분석 (--list, --session N 또는 --file PATH, --minutes --hz 165 --skip N --last N --pid PID)
          init-bottle     디제이맥스 전용 Wine Bottle + DXMT + ASIO/창모드 레지스트리 생성
          install-steam   Bottle 내부에 정품 Windows Steam 설치 (Wi-Fi 권장)
          launch          저지연 부스터 적용 후 DJMAX RESPECT V 실행 (--steam-only 지원)
          recover         비정상 종료 후 macOS 오디오/입력기 설정 수동 원복
        """)
    }
}
