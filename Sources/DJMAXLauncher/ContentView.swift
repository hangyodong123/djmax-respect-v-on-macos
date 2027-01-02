import SwiftUI
import AppKit
import CoreGraphics
import DJMAXCore

@MainActor
final class LauncherViewModel: ObservableObject {
    @Published var hardware: HardwareProfile
    @Published var config: LauncherConfig
    @Published var engineStatus: EngineStatus?
    private var engineInspectionID = UUID()
    @Published var audioTelemetry: AudioDeviceTelemetry?
    @Published var isSteamInstalled: Bool = false
    @Published var isBusy: Bool = false
    @Published var isGameRunning: Bool = false
    @Published private(set) var isPurchaseSession = false
    @Published var launchNotice: String?
    /// True strictly while DJMAX RESPECT V itself has active Watchdog/ASIO audio optimization (NEVER true for Steam-only idle!).
    @Published var isDJMAXAudioActive: Bool = false
    @Published private var monitoredGamePID: pid_t?
    @Published var engineInstallPhase: String?
    @Published var engineInstallFraction: Double?
    @Published var showAdvancedSettings: Bool = false
    @Published var showLaunchReview = false
    private var launchAfterReview = false
    @Published var showInGameGuidePopover: Bool = false
    @Published var showSyncCalibratorSheet: Bool = false
    @Published var syncProfiles: [DeviceSyncProfile] = []
    /// Display hosting the running `DJMAX RESPECT V` window (resolves dual-monitor main-banner mismatch).
    @Published var detectedGameDisplayUID: String?
    @Published var detectedGameDisplayName: String?
    @Published var detectedGameDisplayHz: Int?
    private var displayProbeToken: UInt64 = 0
    /// Frozen launch config snapshot captured when DJMAX starts so mid-game Low Power Mode or PlayMode
    /// toggles never desync the calibrator's active buffer/FPS/backend view from the running Wine process.
    @Published var activeSessionConfig: LauncherConfig?
    @Published var consoleLogs: [String] = []
    private var canRelockInput = false
    private var recordedOutput: UInt32?
    private var sessionLease: LauncherLease?
    private(set) var endingSession = false
    @Published private(set) var pendingRecovery = false
    func endForQuit() async {
        endingSession = true
        await restoreSystemSettings()
        BottleManager.restoreSteamWebHelperPriority()
    }

    func reviewRecovery() {
        guard !ownsSession, !isBusy, let lease = acquireMaintenanceLease() else { return }
        isBusy = true
        Task {
            defer { isBusy = false; withExtendedLifetime(lease) {} }
            await restoreSystemSettings(notify: false)
            guard pendingRecovery, let item = WatchdogGuard.pending() else { return }
            let alert = NSAlert()
            alert.messageText = "복구하지 못한 설정을 현재 상태로 유지할까요?"
            alert.informativeText = item.detail + " 항목을 백업한 뒤 자동 복구 대상에서 제외합니다. "
                + (item.keepAudio ? "오디오 복구 기록은 남겨 둡니다." : "설정값은 바뀌지 않습니다.")
            alert.addButton(withTitle: "기록 유지")
            alert.addButton(withTitle: "백업 후 제외")
            if alert.runModal() == .alertSecondButtonReturn {
                do {
                    let backup = try WatchdogGuard.archivePending(item)
                    pendingRecovery = WatchdogGuard.pending() != nil
                    launchNotice = "복구 기록을 백업했습니다. " + backup.path
                } catch { launchNotice = error.localizedDescription }
            }
        }
    }
    var ownsSession: Bool { sessionLease != nil }
    private var activeActivityToken: NSObjectProtocol?
    private var powerStateObserver: NSObjectProtocol?
    private var screenParamObserver: NSObjectProtocol?
    private var launcherActiveObserver: NSObjectProtocol?
    private var audioDeviceObserver: AudioOutputDeviceObserver?
    private var appActivationObserver: NSObjectProtocol?
    private var gameplayWindows: GameplayWindows?

    init() {
        let detected = HardwareDetector.detectCurrentMac()
        self.hardware = detected

        do {
            let saved = try LauncherPaths.readConfig()
            self.config = (saved ?? LauncherConfig()).forCurrentHardware(detected)
            if saved == nil { saveConfig() }
        } catch {
            self.config = LauncherConfig().forCurrentHardware(detected)
            launchNotice = "config.json을 읽을 수 없어 원본을 보존했습니다. 임시 기본값을 사용하며 손상된 파일에는 저장하지 않습니다."
            appendLog("[설정] " + (launchNotice ?? ""))
        }
        bindLegacyDisplays()

        appendLog("하드웨어 자동 감지 완료: \(detected.summaryText)")
        refreshTelemetry()

        powerStateObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.hardware = HardwareDetector.detectCurrentMac()
                if self.config.playMode == .autoOptimal {
                    self.config.applyPlayMode(.autoOptimal, hardware: self.hardware)
                    self.saveConfig()
                }
                let hzLabel = self.config.targetRefreshRate > 0 ? "\(self.config.targetRefreshRate)Hz" : "제한 없음"
                let power = self.hardware.isLowPowerMode ? "켬" : "끔"
                let scope = self.activeSessionConfig == nil ? "실행 설정" : "다음 실행 설정"
                self.appendLog("[전원] 저전력 모드 \(power) · \(scope) \(self.config.playMode.title) · \(hzLabel) · \(self.config.latencyPreset.audioPeriodFrames) Samples")
            }
        }

        screenParamObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.clearGameDisplay()
                self.bindLegacyDisplays()
                self.probeRunningGameDisplay()
                let updated = HardwareDetector.detectCurrentMac()
                guard updated.displayName != self.hardware.displayName
                    || updated.displayMaxRefreshHz != self.hardware.displayMaxRefreshHz
                    || updated.displayUID != self.hardware.displayUID else {
                    return
                }
                self.hardware = updated
                if self.config.playMode == .autoOptimal {
                    self.config.applyPlayMode(.autoOptimal, hardware: updated)
                    self.saveConfig()
                }
                self.appendLog("[화면 변경] 디스플레이 감지: \(updated.displayName) (\(updated.displayMaxRefreshHz)Hz)")
            }
        }

        launcherActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.probeRunningGameDisplay()
            }
        }

        audioDeviceObserver = AudioOutputDeviceObserver { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.isDJMAXAudioActive {
                    let effectiveCfg = self.activeSessionConfig ?? self.config.resolvingInstalledEngine()
                    let hotplugLogs = await WatchdogGuard.queued {
                        WatchdogGuard.recordAndOptimizeHotPluggedAudioDevice(config: effectiveCfg)
                    }
                    hotplugLogs.forEach { self.appendLog($0) }
                }
                // Probe AFTER Watchdog hotplug optimization so `audioTelemetry.bufferFrameSize` & `sampleRateHz`
                // reflect the true negotiated CoreAudio HAL parameters instead of stale pre-optimization defaults!
                self.audioTelemetry = try? AudioOptimizer.probeDefaultOutputDevice()
                if let audio = self.audioTelemetry {
                    let suffix = audio.isBluetooth ? " (블루투스 지연 주의)" : String(format: " (%.1fms)", audio.totalEstimatedLatencyMs)
                    self.appendLog("[오디오 변경] 출력 장치 감지: \(audio.deviceName)\(suffix)")
                }
            }
        }
    }

    /// Creates a SwiftUI Binding that only marks `.custom` on direct user interaction,
    /// preventing programmatic preset updates from falsely reverting the selected PlayMode card.
    func customBinding<T>(_ keyPath: WritableKeyPath<LauncherConfig, T>) -> Binding<T> {
        Binding(
            get: { self.config[keyPath: keyPath] },
            set: { newValue in
                self.config[keyPath: keyPath] = newValue
                self.config.playMode = .custom
                self.saveConfig()
            }
        )
    }

    func engineTrackBinding() -> Binding<EngineTrack> {
        Binding(
            get: { self.config.engineTrack },
            set: { newTrack in
                self.config.engineTrack = newTrack
                if newTrack == .stockBaseline {
                    // Baseline engine does not ship MacCoreASIO or the custom low-latency CoreAudio/winemac patches
                    self.config.audioBackend = .tunedCoreAudioWASAPI
                    self.config.rawKeyFastpath = false
                } else {
                    self.config.rawKeyFastpath = true
                }
                self.config.playMode = .custom
                self.saveConfig()
            }
        )
    }

    func directBinding<T>(_ keyPath: WritableKeyPath<LauncherConfig, T>) -> Binding<T> {
        Binding(
            get: { self.config[keyPath: keyPath] },
            set: { newValue in
                self.config[keyPath: keyPath] = newValue
                self.saveConfig()
            }
        )
    }

    func selectPlayMode(_ mode: PlayMode) {
        hardware = HardwareDetector.detectCurrentMac()
        config.applyPlayMode(mode, hardware: hardware)
        saveConfig()
        let hzLabel = config.targetRefreshRate > 0 ? "\(config.targetRefreshRate)Hz" : "제한 없음"
        appendLog("[\(mode.title)] 적용 -> 버퍼 \(config.latencyPreset.audioPeriodFrames) Samples, 주사율 \(hzLabel), \(config.audioBackend == .macCoreASIO ? "MacCoreASIO" : "WASAPI")")
    }

    func markCustomAndSave() {
        config.playMode = .custom
        saveConfig()
    }

    func saveConfig() {
        do {
            try LauncherPaths.saveConfig(config)
        } catch {
            appendLog("[오류] 설정 저장 실패: \(error.localizedDescription)")
        }
    }

    private func bindLegacyDisplays() {
        do {
            try SyncProfileStore.bindLegacyDisplays(HardwareDetector.connectedDisplays())
            syncProfiles = SyncProfileStore.loadProfiles()
        } catch {
            appendLog("[화면] 기존 모니터 설정을 연결하지 못했습니다. \(error.localizedDescription)")
        }
    }

    var activeSyncDisplayUID: String? {
        detectedGameDisplayName == nil ? hardware.displayUID : detectedGameDisplayUID
    }

    var activeSyncDisplayName: String {
        detectedGameDisplayName ?? hardware.displayName
    }

    var activeSyncDisplayRefreshHz: Int {
        detectedGameDisplayHz ?? hardware.displayMaxRefreshHz
    }

    private func clearGameDisplay() {
        displayProbeToken &+= 1
        detectedGameDisplayUID = nil
        detectedGameDisplayName = nil
        detectedGameDisplayHz = nil
    }

    /// Lightweight metadata-only probe of DJMAX's host monitor (zero pixel capture, never triggers OS prompts).
    func probeRunningGameDisplay() {
        displayProbeToken &+= 1
        // The sheet probes its own window and freezes the display while measuring.
        // Do not enumerate ScreenCaptureKit windows a second time behind it.
        guard !showSyncCalibratorSheet else { return }
        let token = displayProbeToken
        Task { [weak self] in
            guard self?.displayProbeToken == token, self?.showSyncCalibratorSheet == false else { return }
            let ctx = await LiveSyncCalibrator.probeGameWindowContext()
            guard let self, self.displayProbeToken == token, !self.showSyncCalibratorSheet else { return }
            if let name = ctx?.displayName, let hz = ctx?.displayRefreshHz {
                self.detectedGameDisplayUID = ctx?.displayUID
                self.detectedGameDisplayName = name
                self.detectedGameDisplayHz = hz
            } else if !self.isGameRunning {
                self.clearGameDisplay()
            }
        }
    }

    var isGameSessionActive: Bool {
        monitoredGamePID != nil || isDJMAXAudioActive || detectedGameDisplayName != nil
    }

    var activeSyncBufferFrames: UInt32 {
        (activeSessionConfig ?? config).latencyPreset.audioPeriodFrames
    }

    var activeSyncTargetRefreshRate: Int {
        (activeSessionConfig ?? config).targetRefreshRate
    }

    var activeSyncAudioBackend: AudioBackendMode {
        if let activeSessionConfig { return activeSessionConfig.audioBackend }
        // Rendering the banner must not recursively search both Wine trees.
        // Launch still resolves the actual binary and freezes the session.
        if config.engineTrack == .djmaxPatched, let status = engineStatus,
           !status.patchedWineAvailable, status.baselineWineAvailable {
            return .tunedCoreAudioWASAPI
        }
        return config.audioBackend
    }

    var currentSyncRecommendation: DeviceSyncRecommendation {
        let audioName = audioTelemetry?.deviceName ?? "기본 오디오 장치"
        let backend = activeSyncAudioBackend
        let bufferFrames = activeSyncBufferFrames
        let useObserved = isGameSessionActive
        let effectiveAudioMs: Double = {
            guard let audio = audioTelemetry else { return 0.0 }
            return SyncProfileStore.effectiveAudioLatencyMs(
                telemetry: audio,
                targetBufferFrames: bufferFrames,
                audioBackend: backend,
                useObservedBuffer: useObserved
            )
        }()
        let legacyAudioMs: Double? = audioTelemetry.map {
            SyncProfileStore.legacyAudioLatencyMs(
                telemetry: $0,
                targetBufferFrames: bufferFrames,
                useObservedBuffer: useObserved
            )
        }
        let observedBufferDiverges: Bool = {
            guard useObserved, let audio = audioTelemetry, audio.bufferFrameSize >= 16 else { return false }
            let minBuf = max(UInt32(16), audio.minBufferFrameSize)
            let maxBuf = max(minBuf, audio.maxBufferFrameSize)
            let clampedReq = min(max(bufferFrames, minBuf), maxBuf)
            return audio.bufferFrameSize != clampedReq
        }()
        return SyncProfileStore.resolveRecommendation(
            profiles: syncProfiles,
            audioDeviceName: audioName,
            audioDeviceUID: audioTelemetry?.deviceUID,
            audioBackend: backend,
            currentAudioLatencyMs: effectiveAudioMs,
            currentLegacyAudioLatencyMs: legacyAudioMs,
            isAudioLatencyKnown: audioTelemetry != nil,
            observedBufferDivergesFromRequested: observedBufferDiverges,
            displayName: activeSyncDisplayName,
            displayRefreshHz: activeSyncDisplayRefreshHz,
            displayUID: activeSyncDisplayUID
        )
    }

    @Published private(set) var availableGiB: Double?
    private var capacityPath: String?
    private var capacityID = UUID()

    func refreshCapacity(force: Bool = false) {
        let path = config.steamLibraryPath
        guard force || path != capacityPath else { return }
        if path != capacityPath { availableGiB = nil }
        capacityPath = path
        let id = UUID()
        capacityID = id
        Task {
            let value = await Task.detached(priority: .utility) { BottleManager.queryAvailableGiB(at: path) }.value
            if capacityID == id, config.steamLibraryPath == path { availableGiB = value }
        }
    }

    func refreshTelemetry(forceEngineInspection: Bool = false) {
        refreshCapacity(force: forceEngineInspection)
        hardware = HardwareDetector.detectCurrentMac()
        audioTelemetry = try? AudioOptimizer.probeDefaultOutputDevice()
        syncProfiles = SyncProfileStore.loadProfiles()
        probeRunningGameDisplay()
        let steamExe = BottleManager.steamExecutableURL(bottleRootPath: config.bottleRootPath)
        isSteamInstalled = FileManager.default.fileExists(atPath: steamExe.path)

        // Launch has already resolved the engine for this session. Avoid repeating the
        // directory walk and possible Wine --version subprocess while the game is active.
        // Device/display refreshes above, explicit refreshes and post-game checks still run.
        guard forceEngineInspection || !isDJMAXAudioActive || !isEngineReady else { return }
        let inspectionID = UUID()
        engineInspectionID = inspectionID
        Task.detached {
            let status = EngineManager.inspectStatus()
            await MainActor.run {
                guard self.engineInspectionID == inspectionID else { return }
                self.engineStatus = status
            }
        }
    }

    /// Hold this through the last disk mutation, including detached setup tasks.
    private func acquireMaintenanceLease() -> LauncherLease? {
        do { return try LauncherLease.beginSession() }
        catch {
            launchNotice = error.localizedDescription
            return nil
        }
    }

    func chooseExternalLibraryFolder() {
        guard !isBusy && !isGameRunning else {
            appendLog("[Storage 안내] 게임 또는 Steam 실행 중에는 라이브러리 경로를 변경할 수 없습니다. 종료 후 다시 시도해 주세요.")
            return
        }
        let panel = NSOpenPanel()
        panel.title = "DJMAX RESPECT V (Steam 라이브러리) 저장 폴더 선택"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let selectedURL = panel.url {
            changeLibraryFolder(to: selectedURL.appendingPathComponent("DJMAXSteamApps", isDirectory: true))
        }
    }

    var internalLibraryFolder: URL {
        BottleManager.internalSteamLibrary(in: URL(fileURLWithPath: config.bottleRootPath, isDirectory: true))
    }

    func resetToInternalLibraryFolder() {
        changeLibraryFolder(to: internalLibraryFolder)
    }

    private func changeLibraryFolder(to target: URL) {
        guard !isBusy && !isGameRunning, let lease = acquireMaintenanceLease() else { return }
        defer { withExtendedLifetime(lease) {} }
        do {
            try BottleManager.requireIdleBottle()
            var updated = config
            updated.steamLibraryPath = target.path
            let message = try BottleManager.configureSteamLibraryStorage(
                bottleURL: URL(fileURLWithPath: config.bottleRootPath, isDirectory: true),
                targetSteamLibraryPath: target.path
            ) { try LauncherPaths.saveConfig(updated) }
            config = updated
            appendLog(message)
            refreshTelemetry()
        } catch {
            appendLog("[Storage 오류] \(error.localizedDescription)")
            launchNotice = error.localizedDescription
        }
    }

    var isEngineReady: Bool {
        engineStatus?.patchedWineAvailable == true || engineStatus?.baselineWineAvailable == true
    }

    /// One-click prebuilt custom engine installer from GitHub Releases (no Homebrew or terminal required).
    func installPrebuiltEngine(upgrade: Bool = false) {
        guard engineStatus != nil, upgrade || !isEngineReady,
              !isBusy && !isGameRunning, let lease = acquireMaintenanceLease() else { return }
        let bottle = upgrade ? URL(fileURLWithPath: config.bottleRootPath, isDirectory: true) : nil
        if !upgrade { saveConfig() }
        isBusy = true
        engineInstallPhase = "저지연 엔진 다운로드 준비 중..."
        engineInstallFraction = 0.02
        appendLog("GitHub 릴리즈에서 커스텀 저지연 엔진(Wine + DXMT + MacCoreASIO) 원클릭 설치 시작...")

        let onProgress: @Sendable (EngineInstallProgress) -> Void = { [weak self] progress in
            Task { @MainActor [weak self] in
                self?.engineInstallPhase = progress.phase
                self?.engineInstallFraction = progress.fraction
            }
        }
        Task { [weak self] in
            defer { withExtendedLifetime(lease) {} }
            do {
                let logs = try await EngineManager.downloadAndInstallPrebuiltEngine(upgradingBottle: bottle, progress: onProgress)
                guard let self else { return }
                logs.forEach { self.appendLog($0) }
            } catch {
                self?.appendLog("[엔진 설치 오류] \(error.localizedDescription)")
            }
            self?.engineInstallPhase = nil
            self?.engineInstallFraction = nil
            self?.engineStatus = nil
            self?.isBusy = false
            self?.refreshTelemetry(forceEngineInspection: true)
        }
    }

    /// One-click initial setup: ensures Bottle is provisioned and installs Steam if missing.
    func setupBottleAndSteam() {
        guard !isBusy && !isGameRunning, let lease = acquireMaintenanceLease() else { return }
        saveConfig()
        isBusy = true
        let snapshot = config
        appendLog("전용 Bottle 최적화 세팅 및 정품 Steam 설치 시작...")

        Task {
            defer { withExtendedLifetime(lease) {} }
            do {
                let bottleLogs = try await Task.detached {
                    try BottleManager.provisionBottle(config: snapshot)
                }.value
                bottleLogs.forEach { appendLog($0) }

                let steamLogs = try await BottleManager.downloadAndInstallSteam(config: snapshot)
                steamLogs.forEach { appendLog($0) }
            } catch {
                appendLog("[오류] \(error.localizedDescription)")
            }
            isBusy = false
            refreshTelemetry(forceEngineInspection: true)
        }
    }

    func initializeBottleOnly() {
        guard !isBusy && !isGameRunning, let lease = acquireMaintenanceLease() else { return }
        saveConfig()
        isBusy = true
        let snapshot = config
        appendLog("Bottle 최적화 레지스트리 및 DXMT 설정 재적용 중...")

        Task.detached {
            defer { withExtendedLifetime(lease) {} }
            do {
                let logs = try BottleManager.provisionBottle(config: snapshot)
                await MainActor.run {
                    logs.forEach { self.appendLog($0) }
                    self.isBusy = false
                    self.refreshTelemetry()
                }
            } catch {
                await MainActor.run {
                    self.appendLog("[오류] \(error.localizedDescription)")
                    self.isBusy = false
                }
            }
        }
    }

    func launchGame(_ mode: SteamLaunchMode) {
        guard !isBusy && !isGameRunning && !ownsSession else { return }
        if mode == .purchase {
            guard !BottleManager.isProcessRunning(matching: "DJMAX RESPECT V.exe"),
                  !BottleManager.isProcessRunning(matching: "steam.exe"),
                  !BottleManager.isProcessRunning(matching: "steamwebhelper.exe") else {
                launchNotice = BottleManagerError.overlaySessionConflict.localizedDescription
                return
            }
        }
        do {
            sessionLease = try LauncherLease.beginSession()
        } catch {
            launchNotice = error.localizedDescription
            return
        }
        if config.shouldReviewApps(for: mode) {
            launchAfterReview = false
            isBusy = true
            showLaunchReview = true
            return
        }
        startSession(mode)
    }

    func approveGameLaunch() {
        guard showLaunchReview else { return }
        launchAfterReview = true
        showLaunchReview = false
    }

    func finishLaunchReview() {
        guard isBusy, ownsSession, !isGameRunning else { return }
        isBusy = false
        defer { launchAfterReview = false }
        guard launchAfterReview else {
            sessionLease = nil
            return
        }
        // An external Steam session may have launched the game while we waited.
        guard !BottleManager.isProcessRunning(matching: "DJMAX RESPECT V.exe") else {
            sessionLease = nil
            launchNotice = LauncherLease.Failure.gameRunning.localizedDescription
            return
        }
        startSession(.game)
    }

    private func applyOptimizations(_ config: LauncherConfig) async {
        let session = await WatchdogGuard.queued { WatchdogGuard.beginSession(config: config) }
        guard !endingSession else { return }
        session.logs.forEach { appendLog($0) }
        recordedOutput = session.recordedOutput
        isDJMAXAudioActive = session.active
        canRelockInput = session.canRelockInput
    }

    func restoreSystemSettings(notify: Bool = true) async {
        // The panel suppresses launcher probes while open. End the game context
        // synchronously before publishing the restored system audio buffer.
        clearGameDisplay()
        monitoredGamePID = nil
        isDJMAXAudioActive = false
        recordedOutput = nil
        canRelockInput = false
        let result = await WatchdogGuard.queued { WatchdogGuard.recoverSession() }
        pendingRecovery = !result.complete
        result.logs.forEach { appendLog($0) }
        if !result.complete {
            let warning = "일부 시스템 설정을 복구하지 못했습니다. 복구 기록을 보존했습니다. 실행 로그를 확인해 주세요."
            appendLog("[복구 경고] " + warning)
            if notify { launchNotice = [launchNotice, warning].compactMap { $0 }.joined(separator: "\n") }
        } else if result.state == .restored {
            appendLog("[복구] 기록된 시스템 설정을 복구했습니다.")
        }
    }

    private func startSession(_ mode: SteamLaunchMode) {
        if mode != .purchase { saveConfig() }
        isPurchaseSession = mode == .purchase
        isGameRunning = true
        // Resolve the real engine track & backend ONCE up front and freeze for BOTH direct and Steam-only launches
        // so mid-session Low Power Mode or PlayMode edits never desync the calibrator from the running Steam/DJMAX env!
        let snapshot = config.resolvingInstalledEngine()
        activeSessionConfig = snapshot

        Task { await prepareAndLaunch(mode, snapshot: snapshot) }
    }

    private func prepareAndLaunch(_ mode: SteamLaunchMode, snapshot: LauncherConfig) async {
        guard !endingSession else { return }
        // Only lock out Korean IME & engage low-latency audio guard during actual DJMAX gameplay,
        // keeping Korean/English typing free when opening Steam just for login or downloading!
        if mode != .steamOnly {
            await applyOptimizations(snapshot)
            guard !endingSession else { return }
            let access = InputOptimizer.detectAccessibilityKeyInterference()
            if access.stickyKeys || access.slowKeys {
                appendLog("[키보드 주의] macOS 손쉬운 사용 \(access.stickyKeys ? "고정 키(Shift 5회)" : "")\(access.stickyKeys && access.slowKeys ? " · " : "")\(access.slowKeys ? "느린 키" : "")가 켜져 있습니다. 사이드 트랙/동시입력 간섭 시 시스템 설정에서 해제해 주세요.")
            }
            refreshTelemetry()
            // Custom patched engine acquires NSActivityLatencyCritical directly inside DJMAX RESPECT V.exe,
            // so only hold a launcher-side activity token when running stock Baseline or fastpath-off.
            if snapshot.engineTrack == .stockBaseline || !snapshot.rawKeyFastpath {
                activeActivityToken = InputOptimizer.beginLatencyCriticalActivity()
            }
        }
        await launchAndMonitor(mode, snapshot: snapshot)
    }

    private func launchAndMonitor(_ mode: SteamLaunchMode, snapshot: LauncherConfig) async {
        do {
            // The lease and frozen session config are already held. Restarting
            // an old background client must not block the main event loop.
            let output = recordedOutput
            let proc = try await Task.detached(priority: .userInitiated) {
                try BottleManager.launchDJMAX(config: snapshot, mode: mode, launcherManagesHotplugAudio: true, recordedOutput: output)
            }.value
            let steamOnly = mode == .steamOnly
            appendLog(steamOnly ? "[Steam] Steam 클라이언트 실행됨 (PID \(proc.processIdentifier))" : "[DJMAX] 저지연 부스터 적용 및 DJMAX RESPECT V 실행됨 (PID \(proc.processIdentifier))")
            if mode == .purchase {
                appendLog("[Steam 결제용 열기] 이번 Steam 세션에만 오버레이를 허용합니다. 게임에서 Shift+Tab으로 확인하세요.")
            }

            await monitorRunningSession(launcherProc: proc, mode: mode, sessionConfig: snapshot)
        } catch {
            appendLog("[실행 오류] \(error.localizedDescription)")
            launchNotice = error.localizedDescription
            isPurchaseSession = false
            await restoreSystemSettings()
            if let token = activeActivityToken {
                InputOptimizer.endLatencyCriticalActivity(token)
                activeActivityToken = nil
            }
            isGameRunning = false
            activeSessionConfig = nil
            sessionLease = nil
            refreshTelemetry()
        }
    }

    private func monitorRunningSession(launcherProc: Process, mode: SteamLaunchMode, sessionConfig: LauncherConfig) async {
        defer { sessionLease = nil }
        // When Steam is already running, `steam.exe -applaunch 960170` hands off via IPC and exits in ~1s.
        // Wait for the actual target process (DJMAX RESPECT V.exe or steam.exe) to finish before restoring IME/QoS!
        var didHideLauncher = false
        var gameStartFailed = false
        let steamOnly = mode == .steamOnly
        var purchaseClient: BottleManager.PurchaseClient?
        if steamOnly {
            var activatedSteam = false
            while true {
                let pair = await BottleManager.steamProcesses()
                guard launcherProc.isRunning || pair.steam != nil || pair.game != nil else { break }
                if !activatedSteam, let steamPID = pair.steam {
                    activateWineProcess(pid: steamPID)
                    activatedSteam = true
                }
                // If the user launches DJMAX directly from inside the Steam UI, automatically apply
                // the full low-latency booster using the frozen Steam session config!
                if let directGamePID = pair.game {
                    monitoredGamePID = directGamePID
                    appendLog("[DJMAX] Steam 내부 실행 감지 (PID \(directGamePID)) -> 저지연 부스터 자동 적용")
                    guard !endingSession else { return }
                    await applyOptimizations(sessionConfig)
                    guard !endingSession else { return }
                    refreshTelemetry()
                    if sessionConfig.engineTrack == .stockBaseline || !sessionConfig.rawKeyFastpath {
                        activeActivityToken = InputOptimizer.beginLatencyCriticalActivity()
                    }
                    let boost = BottleManager.boostWineGameProcessPriorityDetailed()
                    boost.logs.forEach { appendLog($0) }
                    let isolator = BottleManager.SteamHelperIsolator(initialPIDs: boost.isolatedHelperPIDs)
                    let hidForDirectLaunch = await prepareGameWindow(pid: directGamePID, mode: mode, config: sessionConfig)
                    await BottleManager.waitForProcessExit(pid: directGamePID, periodicIntervalSeconds: 20.0) { [weak self] in
                        let newlyIsolated = isolator.isolateNewlySpawned()
                        if !newlyIsolated.isEmpty {
                            Task { @MainActor [weak self] in
                                self?.appendLog("[E-코어 격리] 추가 실행된 steamwebhelper.exe \(newlyIsolated.count)개 백그라운드 격리 완료")
                            }
                        }
                    }
                    stopGameFocusHandling()
                    await restoreSystemSettings()
                    BottleManager.restoreSteamWebHelperPriority()
                    if let token = activeActivityToken {
                        InputOptimizer.endLatencyCriticalActivity(token)
                        activeActivityToken = nil
                    }
                    if hidForDirectLaunch {
                        NSApp.unhide(nil)
                    }
                    refreshTelemetry()
                    appendLog("[DJMAX 종료] Steam에서 실행한 게임이 종료되었습니다.")
                    continue
                }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        } else {
            if let pid = await BottleManager.waitForGameStart(launcher: launcherProc) {
                monitoredGamePID = pid
                purchaseClient = BottleManager.currentPurchaseClient()
                let boost = BottleManager.boostWineGameProcessPriorityDetailed()
                boost.logs.forEach { appendLog($0) }
                let isolator = BottleManager.SteamHelperIsolator(initialPIDs: boost.isolatedHelperPIDs)
                didHideLauncher = await prepareGameWindow(pid: pid, mode: mode, config: sessionConfig)
                // Kernel DispatchSource wait (0% CPU polling); only checks late-spawning Steam helpers every 20s via libproc
                await BottleManager.waitForProcessExit(pid: pid, periodicIntervalSeconds: 20.0) { [weak self] in
                    let newlyIsolated = isolator.isolateNewlySpawned()
                    if !newlyIsolated.isEmpty {
                        Task { @MainActor [weak self] in
                            self?.appendLog("[E-코어 격리] 추가 실행된 steamwebhelper.exe \(newlyIsolated.count)개 백그라운드 격리 완료")
                        }
                    }
                }
                stopGameFocusHandling()
            } else if mode == .purchase {
                launchNotice = "DJMAX 실행을 확인하지 못했습니다. Steam이 열려 있다면 로그인과 업데이트를 확인한 뒤 Steam을 완전히 종료하고 다시 시도해 주세요."
            } else {
                gameStartFailed = true
                launchNotice = "DJMAX 실행을 확인하지 못했습니다. Steam 로그인과 업데이트를 확인한 뒤 다시 실행해 주세요."
            }
        }

        await restoreSystemSettings()
        BottleManager.restoreSteamWebHelperPriority()
        if let token = activeActivityToken {
            InputOptimizer.endLatencyCriticalActivity(token)
            activeActivityToken = nil
        }
        if didHideLauncher {
            NSApp.unhide(nil)
        }
        // Checkout uses visible Steam. Only request a graceful exit from that
        // client. Keep the original hidden-session cleanup for regular play.
        if mode == .purchase {
            if purchaseClient != nil { try? await Task.sleep(for: .seconds(3)) }
            let ended = await BottleManager.finishPurchaseSession(client: purchaseClient, config: sessionConfig)
            if !ended && launchNotice == nil {
                NSApp.unhide(nil)
                launchNotice = "결제용 Steam이 아직 열려 있습니다. Steam 메뉴에서 ‘종료’를 선택한 다음 런처에서 일반 실행해 주세요."
            }
            isPurchaseSession = false
        } else if gameStartFailed {
            appendLog("[실행] 게임 대기를 종료했습니다. 로그인·업데이트 중일 수 있어 Steam은 그대로 둡니다.")
        } else if !steamOnly, BottleManager.hasSilentBackgroundSteam(),
           !BottleManager.isProcessRunning(matching: "DJMAX RESPECT V.exe") {
            let snapshot = sessionConfig
            let originalClient = purchaseClient
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !BottleManager.isProcessRunning(matching: "DJMAX RESPECT V.exe"),
               BottleManager.hasSilentBackgroundSteam() {
                let stopped = await Task.detached {
                    BottleManager.terminateWineSession(config: snapshot, client: originalClient)
                }.value
                appendLog(stopped
                    ? "[Steam 정리] 백그라운드 Steam 세션을 종료했습니다."
                    : "[Steam 정리] 종료를 확인하지 못했습니다. Steam이 남아 있다면 직접 종료해 주세요.")
            }
        } else {
            BottleManager.cleanupOrphanedWineDevices()
        }
        isGameRunning = false
        activeSessionConfig = nil
        refreshTelemetry()
        appendLog(steamOnly ? "[Steam 종료] Steam 세션이 종료되었습니다." : "[세션 종료] 게임 실행 세션이 종료되었습니다.")
    }

    func previewSpecForMode(_ mode: PlayMode) -> String {
        var preview = config
        preview.applyPlayMode(mode, hardware: hardware)
        let frames = preview.latencyPreset.audioPeriodFrames
        let ms = String(format: "%.2fms", (Double(frames) / 48_000.0) * 1000.0)
        let hz = preview.targetRefreshRate > 0 ? "\(preview.targetRefreshRate)Hz" : "무제한"
        return "\(frames) Samples (\(ms)) · \(hz) 직결"
    }

    /// Both launch paths wait for this exact process. Never hide the desktop
    /// merely because Steam started a process that exited before showing a game.
    private func prepareGameWindow(pid: Int32, mode: SteamLaunchMode, config: LauncherConfig) async -> Bool {
        guard pid > 0 else { return false }
        let startup = await GameWindowPlacement.prepare(pid: pid, config: config)
        guard !Task.isCancelled, kill(pid, 0) == 0 || errno != ESRCH else { return false }
        if let message = startup.message { appendLog(message) }
        refreshTelemetry()
        startGameFocusHandling(gamePID: pid, config: config, mode: mode)
        guard startup.ready else {
            appendLog("[화면] 게임 창을 확인하지 못해 다른 앱을 숨기지 않았습니다.")
            return false
        }
        activateWineProcess(pid: pid)
        guard config.hideOtherAppsOnLaunch else { return false }
        hideBackgroundAppsForGameplay()
        NSApp.hide(nil)
        return true
    }

    private func startGameFocusHandling(gamePID: Int32, config: LauncherConfig, mode: SteamLaunchMode) {
        stopGameFocusHandling()
        let windows = GameplayWindows(
            gamePID: gamePID, launcherPID: ProcessInfo.processInfo.processIdentifier, config: config, mode: mode
        )
        gameplayWindows = windows
        // Returning to the game and locking the IME are independent options.
        guard config.lockASCIIInputSource || windows.rehideOnReturn else { return }
        appActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self, weak windows] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated {
                guard let self, let windows, self.gameplayWindows === windows else { return }
                if app.processIdentifier != gamePID {
                    guard windows.rehideOnReturn, app.activationPolicy == .regular else { return }
                    windows.remember(pid: app.processIdentifier, name: app.localizedName, bundle: app.bundleIdentifier) {
                        guard !app.isTerminated, !app.isHidden, !app.isActive, app.activationPolicy == .regular else { return false }
                        return app.hide()
                    }
                    return
                }
                // Let AppKit settle the activation first. Rapid Cmd+Tab or a
                // finished session must never hide the user's new foreground app.
                Task { @MainActor [weak self, weak windows] in
                    guard let self, let windows, self.gameplayWindows === windows,
                          NSWorkspace.shared.frontmostApplication?.processIdentifier == gamePID else { return }
                    if self.canRelockInput, self.config.lockASCIIInputSource, !InputOptimizer.isCurrentInputSourceASCII(),
                       (try? InputOptimizer.lockToASCIIInputSource()) != nil {
                        self.appendLog("[Input] 게임 창 복귀 감지 -> 영문(ABC) 입력기 자동 재고정")
                    }
                    guard self.config.hideOtherAppsOnLaunch, self.config.rehideAppsOnGameReturn else { return }
                    let count = windows.hideOnReturn { NSWorkspace.shared.frontmostApplication?.processIdentifier }
                    if count > 0 { self.appendLog("[화면] 게임 복귀 시 다시 연 앱 \(count)개 숨김") }
                }
            }
        }
    }

    private func stopGameFocusHandling() {
        gameplayWindows = nil
        if let observer = appActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            appActivationObserver = nil
        }
    }

    private func activateWineProcess(pid: Int32) {
        guard let target = NSRunningApplication(processIdentifier: pid) else { return }
        NSApp.yieldActivation(to: target)
        target.activate(options: [.activateAllWindows])
    }

    private func hideBackgroundAppsForGameplay() {
        guard let windows = gameplayWindows else { return }
        var hiddenCount = 0
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular, !app.isTerminated, !app.isHidden,
                  windows.canHide(pid: app.processIdentifier, name: app.localizedName, bundle: app.bundleIdentifier)
            else { continue }
            if app.hide() {
                hiddenCount += 1
            }
        }
        if hiddenCount > 0 {
            appendLog("[화면 최적화] 백그라운드 앱 \(hiddenCount)개 창 숨김 (앱 종료 없음)")
        }
    }

    private func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        consoleLogs.append("[\(formatter.string(from: Date()))] \(message)")
    }
}

struct ContentView: View {
    @ObservedObject var vm: LauncherViewModel
    @State private var confirmPurchaseLaunch = false

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    detectedHardwareBanner
                    syncRecommendationBanner
                    modeSelectionSection
                    quickSetupOrReadyCard
                    advancedSettingsDisclosure
                }
                .padding(24)
            }

            Divider()
            primaryLaunchBar
        }
        .alert("Steam 실행 안내", isPresented: Binding(
            get: { vm.launchNotice != nil },
            set: { if !$0 { vm.launchNotice = nil } }
        )) {
            Button("확인") { vm.launchNotice = nil }
        } message: {
            Text(vm.launchNotice ?? "")
        }
        .sheet(isPresented: $vm.showLaunchReview, onDismiss: vm.finishLaunchReview) {
            LaunchAppReviewSheet(launch: vm.approveGameLaunch)
        }
        .sheet(isPresented: $vm.showSyncCalibratorSheet, onDismiss: { vm.refreshTelemetry() }) {
            SyncCalibratorView(
                hardware: vm.hardware,
                audioTelemetry: vm.audioTelemetry,
                activeBufferFrames: vm.activeSyncBufferFrames,
                activeTargetRefreshRate: vm.activeSyncTargetRefreshRate,
                activeAudioBackend: vm.activeSyncAudioBackend,
                isGameSessionActive: vm.isGameSessionActive,
                onProfilesChanged: { updated in
                    vm.syncProfiles = updated
                },
                onAudioTelemetryUpdated: { updated in
                    vm.audioTelemetry = updated
                },
                onClose: {
                    vm.showSyncCalibratorSheet = false
                }
            )
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("DJMAX Mac Launcher")
                        .font(.title2.bold())
                    Text("Apple Silicon Dedicated")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.15))
                        .clipShape(Capsule())
                }
                Text("맥북 사양과 주사율을 자동 감지하여 디제이맥스 최적의 싱크·입력 환경을 구성합니다")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if vm.pendingRecovery {
                Button("복구 재시도 및 관리") { vm.reviewRecovery() }
                    .disabled(vm.ownsSession || vm.isBusy)
            }
            Button {
                vm.showSyncCalibratorSheet = true
                vm.refreshTelemetry()
            } label: {
                Label("영점 조절", systemImage: "metronome")
            }
            .help("장치별 영점 프로필 관리 및 실전 노트별 ms 정밀 영점 측정을 엽니다.")

            Button {
                vm.showInGameGuidePopover.toggle()
            } label: {
                Label("인게임 권장 세팅", systemImage: "lightbulb")
            }
            .help("디제이맥스 F10 설정 메뉴에서 맞추면 좋은 화면·사운드·입력 권장 조합을 확인합니다.")
            .popover(isPresented: $vm.showInGameGuidePopover, arrowEdge: .bottom) {
                inGameGuidePopoverView
            }

            Button {
                vm.refreshTelemetry(forceEngineInspection: true)
            } label: {
                Label("새로고침", systemImage: "arrow.clockwise")
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    // MARK: - Detected Hardware Summary

    private var detectedHardwareBanner: some View {
        HStack(spacing: 12) {
            infoChip(
                icon: "cpu.fill",
                title: "감지된 맥 하드웨어",
                value: "\(vm.hardware.chipName) · \(vm.hardware.memoryGB)GB",
                ok: true
            )
            infoChip(
                icon: "display",
                title: "모니터 주사율",
                value: "\(vm.hardware.displayName) (\(vm.hardware.displayMaxRefreshHz)Hz)",
                ok: true
            )
            if let audio = vm.audioTelemetry {
                infoChip(
                    icon: audio.isBluetooth ? "earbuds" : "waveform",
                    title: "오디오 출력 (\(Int(audio.sampleRateHz / 1000))kHz)",
                    value: audio.isBluetooth ? "\(audio.deviceName) (블루투스 지연 주의)" : "\(audio.deviceName) (\(String(format: "%.1fms", audio.totalEstimatedLatencyMs)))",
                    ok: !audio.isBluetooth
                )
            }
        }
    }

    private var syncRecommendationBanner: some View {
        let rec = vm.currentSyncRecommendation
        let choices = vm.audioTelemetry.flatMap { rec.optionsForNewOutput(name: $0.deviceName, uid: $0.deviceUID) }
        let accentColor: Color = {
            switch rec {
            case .exactSaved(let p): return p.isProvisionalTiming ? .orange : .green
            case .convertedFromReference(_, _, _, _, let displayMatched):
                return displayMatched ? .accentColor : .orange
            case .uncalibrated: return .secondary
            }
        }()
        return HStack(spacing: 12) {
            Image(systemName: "metronome.fill")
                .font(.callout)
                .foregroundStyle(accentColor)
            Text(choices?.summary ?? rec.summaryBadgeText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            if let gameDisp = vm.detectedGameDisplayName, gameDisp != vm.hardware.displayName || vm.activeSyncDisplayUID != vm.hardware.displayUID {
                Text("\(MonitorIdentity.label(name: gameDisp, uid: vm.activeSyncDisplayUID)) \(vm.activeSyncDisplayRefreshHz)Hz 기준")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.accentColor.opacity(0.14))
                    .clipShape(Capsule())
            }
            Spacer()
            Button(choices != nil ? "판정값 선택 / 직접 측정" :
                   (rec.suggestedJudgmentTiming == nil ? "정밀 영점 측정 · 등록" : "영점 재측정 / 프로필 관리")) {
                vm.showSyncCalibratorSheet = true
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(accentColor.opacity(0.25), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func infoChip(icon: String, title: String, value: String, ok: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(ok ? Color.accentColor : Color.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - 3 One-Click Mode Cards

    private var modeSelectionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("플레이 모드 선택")
                    .font(.headline)
                if vm.config.playMode == .custom {
                    Text("현재: 사용자 지정 (고급 설정 수동 조작됨)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.14))
                        .clipShape(Capsule())
                }
            }

            HStack(spacing: 14) {
                ForEach(PlayMode.primaryModes) { mode in
                    modeCard(mode)
                }
            }
        }
    }

    private func modeCard(_ mode: PlayMode) -> some View {
        let isSelected = vm.config.playMode == mode
        return Button {
            vm.selectPlayMode(mode)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: mode.iconName)
                        .font(.title2)
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    Spacer()
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary.opacity(0.4))
                }

                Text(mode.title)
                    .font(.headline)
                    .foregroundStyle(.primary)

                if mode == .autoOptimal && vm.hardware.isLowPowerMode {
                    Label("macOS 저전력 모드 켜짐 (60Hz 자동 조정)", systemImage: "battery.25")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }

                Text(mode.descriptionText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                Text(vm.previewSpecForMode(mode))
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(isSelected ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 165, alignment: .topLeading)
            .background(Color(nsColor: .controlBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: isSelected ? 2 : 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .help(modeTooltip(for: mode))
    }

    private func modeTooltip(for mode: PlayMode) -> String {
        switch mode {
        case .autoOptimal:
            return "대부분의 플레이에 권장합니다. 64 Samples(약 3.58ms)와 주사율 제한 해제로 창모드 120fps·240fps에 최적화되어 있습니다."
        case .extremeJudgment:
            return "유선 이어폰·DAC 기록 경신용입니다. 32 Samples(약 2.92ms)로 64 대비 0.66ms 더 낮추지만 CPU 호출이 2배 늘어납니다."
        case .ecoBattery:
            return "배터리·저발열용입니다. 128 Samples와 60Hz 고정으로 전력 소모를 최소화합니다."
        case .custom:
            return "고급 설정에서 세부 값을 직접 조합한 상태입니다."
        }
    }

    // MARK: - In-Game Recommended Settings Popover

    private var inGameGuidePopoverView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("디제이맥스 인게임 권장 세팅 (F10)", systemImage: "slider.horizontal.below.rectangle")
                    .font(.headline)
                Spacer()
                Button("닫기") {
                    vm.showInGameGuidePopover = false
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }

            Text("맥북 내장(120Hz) 및 외장 고주사율 모니터 기준으로 노트 끊김과 입력 지연을 최소화한 조합입니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            guideRow(
                section: "DISPLAY (실측 최적 · 창모드 권장)",
                items: [
                    "디스플레이 모드: Windowed (창모드 · 전체화면 대비 판정 안정적)",
                    "해상도: 모니터 크기에 맞는 16:9 권장 (1280×720 · 1600×900 · 1920×1080 / 16:10은 1280×800)",
                    "초당 프레임 제한 (내장 120Hz): 120 fps (저발열·기본) 또는 240 fps (최소 지연)",
                    "초당 프레임 제한 (외장 144Hz↑): Unlimited와 240 fps 비교 권장. 240 fps에서 잔상이 느껴지면 Unlimited 유지",
                    "런처 수동 주사율: '제한 없음' 유지"
                ]
            )

            guideRow(
                section: "SOUND (가장 중요)",
                items: [
                    "재생 장치: [ASIO] DJMAX Mac CoreASIO",
                    "유선 이어폰 또는 내장 스피커 사용 (블루투스 비권장)"
                ]
            )

            guideRow(
                section: "CONTROL",
                items: [
                    "입력 확인 빈도: 1000 (1ms) 또는 500",
                    "4000 (0.25ms)는 맥북 키보드 체감 이득 없이 발열만 증가"
                ]
            )

            guideRow(
                section: "macOS 집중 모드 (알림 끊김 차단)",
                items: [
                    "고급 설정 → 사용자 편의 옵션에서 ‘게임 중 방해 금지 모드 자동화’를 켜면 게임 실행·종료에 맞춰 자동으로 전환됩니다",
                    "단축어 앱에 '\(InputOptimizer.focusOnShortcutName)'(끔 때까지 켬)와 '\(InputOptimizer.focusOffShortcutName)'(끔) 2개만 만들어 두세요",
                    "단축어를 안 쓰실 때는 플레이 전 상단 제어 센터에서 방해 금지 모드를 직접 켜 두시면 됩니다"
                ]
            )

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text("참고 팁")
                    .font(.caption.bold())
                Text("• 평소엔 '자동 최적 모드(64 Samples)'로 충분하며, 극한 모드(32 Samples)와의 소리 지연 차이는 0.66ms입니다.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("• 런처의 DXMT 제한은 '제한 없음'을 권장합니다. 실제 출력 방식은 Metal HUD 상단에서 확인하세요.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("• 다른 창이나 PiP가 게임을 가리면 출력 방식이 바뀔 수 있습니다. 고급 설정 → 사용자 편의 옵션에서 실행 및 복귀 시 창 숨기기를 선택할 수 있습니다.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("• BGA는 켜도 GPU 부하가 1ms 미만이라 끊김 없이 유지할 수 있습니다.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(width: 410)
    }

    private func guideRow(section: String, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(section)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            ForEach(items, id: \.self) { item in
                Text("• \(item)")
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Storage & Initial Engine / Steam Readiness Card

    private var quickSetupOrReadyCard: some View {
        let availGiB = vm.availableGiB
        let engineReady = vm.isEngineReady
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(systemName: !engineReady ? "shippingbox.and.arrow.backward.fill" : (vm.isSteamInstalled ? "checkmark.seal.fill" : "arrow.down.circle.fill"))
                    .font(.title2)
                    .foregroundStyle(!engineReady ? Color.accentColor : (vm.isSteamInstalled ? .green : .accentColor))

                VStack(alignment: .leading, spacing: 3) {
                    if vm.engineStatus == nil {
                        Text("설치된 엔진 확인 중…")
                            .font(.subheadline.weight(.semibold))
                    } else if !engineReady {
                        Text("1단계 (최초 1회): 디제이맥스 전용 저지연 엔진 설치")
                            .font(.subheadline.weight(.semibold))
                        Text(vm.engineInstallPhase ?? "터미널이나 컴파일 없이 GitHub에서 검증된 엔진(Wine + DXMT + MacCoreASIO)을 바로 받아 설치합니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(vm.isSteamInstalled ? "정품 Steam 연동 준비 완료" : "2단계 (최초 1회): Steam 설치 및 게임 저장 위치 확인")
                            .font(.subheadline.weight(.semibold))
                        if let availGiB {
                            Text(String(format: "게임 저장 위치 여유 공간: %.1f GiB (%@)",
                                    availGiB,
                                    vm.config.steamLibraryPath == vm.internalLibraryFolder.path ? "내장 기본 경로" : vm.config.steamLibraryPath))
                                .font(.caption)
                                .foregroundStyle(availGiB >= 115 ? Color.secondary : Color.orange)
                        } else {
                            Text("여유 공간 확인 중…").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }

                Spacer()

                if vm.engineStatus == nil {
                    ProgressView().controlSize(.small)
                } else if !engineReady {
                    Button("원클릭 엔진 설치") {
                        vm.installPrebuiltEngine()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.isBusy)
                } else {
                    Button("저장 폴더 변경 (외장 SSD)...") {
                        vm.chooseExternalLibraryFolder()
                    }

                    if !vm.isSteamInstalled {
                        Button("원클릭 Steam 설치") {
                            vm.setupBottleAndSteam()
                        }
                        .disabled(vm.isBusy)
                    }
                }
            }

            if vm.engineStatus?.patchedWineAvailable == true,
               PrebuiltEngineRelease.supportsEngineUpdate(from: vm.engineStatus?.prebuiltEngineTag) {
                HStack {
                    Text("전용 엔진 업데이트가 있습니다. DJMAX와 Steam 종료 후 진행해 주세요.")
                        .font(.caption)
                    Spacer()
                    Button("엔진 업데이트") { vm.installPrebuiltEngine(upgrade: true) }
                        .disabled(vm.isBusy || vm.isGameRunning)
                        .help("검증된 엔진을 내려받아 기존 MacCoreASIO 드라이버만 교체합니다. 게임과 영점 설정은 유지됩니다.")
                }
            }

            if let phase = vm.engineInstallPhase {
                VStack(alignment: .leading, spacing: 4) {
                    if let fraction = vm.engineInstallFraction {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                    }
                    Text(phase)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Advanced settings

    private var convenienceSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("사용자 편의 옵션")
                .font(.subheadline.bold())

            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("게임 실행 시 창을 화면 중앙에 배치", isOn: vm.directBinding(\.centerGameWindowOnLaunch))
                        .disabled(vm.isGameRunning)
                        .help("창모드에서 게임 창이 열린 모니터의 중앙으로 한 번만 옮깁니다. 이후에는 자유롭게 이동할 수 있습니다.")

                    Toggle("게임 실행 시 다른 앱 창 숨기기", isOn: vm.directBinding(\.hideOtherAppsOnLaunch))
                        .disabled(vm.isGameRunning)
                        .help("다른 앱의 창을 한 번 숨깁니다. 앱의 백그라운드 작업은 계속될 수 있습니다. Dock이나 Cmd+Tab으로 다시 열 수 있습니다.")

                    if vm.config.hideOtherAppsOnLaunch {
                        Toggle("게임 복귀 시 다시 연 앱도 숨기기", isOn: vm.directBinding(\.rehideAppsOnGameReturn))
                            .padding(.leading, 18)
                            .disabled(vm.isGameRunning)
                            .help("게임을 떠나 사용한 앱만 복귀할 때 숨깁니다. 앱의 모든 창에 적용됩니다. Steam 결제용 세션에서는 동작하지 않습니다.")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 10) {
                    Toggle("게임 실행 전 종료할 앱 묻기", isOn: vm.directBinding(\.askBeforeGameLaunch))
                        .disabled(vm.isBusy || vm.isGameRunning)
                        .help("DJMAX 실행 전에 현재 열려 있는 앱에서 직접 선택합니다. 선택은 저장되지 않으며 Steam만 열거나 결제할 때는 묻지 않습니다.")

                    let menuBarAvailable = vm.config.engineTrack == .djmaxPatched && vm.engineStatus?.supportsGameMenuBar == true
                    Toggle("게임 중 메뉴 막대 자동 숨기기", isOn: Binding(
                        get: { menuBarAvailable && vm.config.autoHideGameMenuBar },
                        set: { if menuBarAvailable { vm.directBinding(\.autoHideGameMenuBar).wrappedValue = $0 } }
                    ))
                        .disabled(vm.isBusy || vm.isGameRunning || !menuBarAvailable)
                        .help("DJMAX가 활성화된 동안 메뉴 막대와 Dock을 자동으로 숨깁니다. 화면 가장자리로 포인터를 옮기면 다시 보입니다. 시스템 설정은 유지됩니다.")
                    if vm.engineStatus != nil && !menuBarAvailable {
                        Text(vm.config.autoHideGameMenuBar
                             ? "저장된 자동 숨김 설정은 지원 엔진에서 다시 적용됩니다."
                             : "메뉴 막대 자동 숨김을 지원하는 전용 엔진이 필요합니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if menuBarAvailable && vm.config.autoHideGameMenuBar {
                        Text("게임이 앞에 있을 때만 적용되며 Dock도 함께 숨겨집니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Toggle("게임 중 방해 금지 모드 자동화 (Apple 단축어 연동)", isOn: vm.directBinding(\.autoFocusModeWithShortcuts))
                        .help("실제 게임 실행·종료에 맞춰 '\(InputOptimizer.focusOnShortcutName)' / '\(InputOptimizer.focusOffShortcutName)' 단축어를 호출합니다. Wine 창으로 전환돼도 집중 모드가 풀리지 않습니다.")

                    if vm.config.autoFocusModeWithShortcuts {
                        HStack(spacing: 8) {
                            Text("‘\(InputOptimizer.focusOnShortcutName)’와 ‘\(InputOptimizer.focusOffShortcutName)’ 필요")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("단축어 앱 열기") {
                                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app"))
                            }
                            .buttonStyle(.link)
                            .font(.caption2)
                        }
                        .padding(.leading, 18)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var advancedSettingsDisclosure: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    vm.showAdvancedSettings.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(vm.showAdvancedSettings ? 90 : 0))
                        .frame(width: 12)
                    Label("고급 설정", systemImage: "gearshape.2")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if vm.showAdvancedSettings {
                VStack(alignment: .leading, spacing: 14) {
                    Divider()
                    convenienceSettings
                    Divider()
                    technicalSettings
                    advancedActionsAndLog
                }
                .padding(.top, 10)
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var technicalSettings: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                Text("엔진 · 사운드 세부 제어")
                    .font(.subheadline.bold())

                Picker("엔진 트랙", selection: vm.engineTrackBinding()) {
                    ForEach(EngineTrack.allCases) { track in
                        Text(track.displayName).tag(track)
                    }
                }

                let isBaseline = vm.config.engineTrack == .stockBaseline

                Picker("오디오 백엔드", selection: vm.customBinding(\.audioBackend)) {
                    ForEach(AudioBackendMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .disabled(isBaseline)

                Picker("세부 버퍼 수치", selection: vm.customBinding(\.latencyPreset)) {
                    ForEach(LatencyPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                .disabled(isBaseline)

                if isBaseline {
                    Label("Baseline 순정 엔진은 MacCoreASIO 및 커스텀 저지연 버퍼 패치를 지원하지 않아 WASAPI 기본값으로 고정됩니다.", systemImage: "info.circle")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Toggle("48,000 Hz 원음 샘플레이트 잠금", isOn: vm.customBinding(\.lockSampleRate48k))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 10) {
                Text("키보드 · 렌더링 · 디버그 토글")
                    .font(.subheadline.bold())

                Picker("수동 주사율 제한 (DXMT)", selection: vm.customBinding(\.targetRefreshRate)) {
                    Text("제한 없음 (권장 · Direct 허용)").tag(0)
                    Text("60 Hz (저발열 · 약수)").tag(60)
                    Text("120 Hz (Composited 주의)").tag(120)
                    Text("144 Hz (외장 144Hz 모니터용)").tag(144)
                    Text("240 Hz (외장 240Hz 모니터용)").tag(240)
                }
                .help("DXMT 프레임 페이싱을 켜면 macOS 하드웨어 직결(Direct)이 풀릴 수 있어, 평소엔 '제한 없음'을 두고 인게임 FPS(120 또는 240 fps)로 조절하는 것을 권장합니다.")

                Toggle("영문(ABC) 입력기 잠금 & 키 길게 누르기 차단 (한글 채팅 시 해제)", isOn: vm.customBinding(\.lockASCIIInputSource))

                Toggle("winemac.drv 키 입력 직결 패스트패스 (지연·타이머 병합 차단)", isOn: vm.customBinding(\.rawKeyFastpath))
                    .disabled(vm.config.engineTrack == .stockBaseline)
                    .help("일반 키와 좌·우 Shift를 NSApplication 메뉴 탐색 없이 직결하고, 게임 내부의 macOS App Nap과 타이머 병합을 해제합니다.")

                Toggle("XDR/HDR 합성 우회 (dxgi.forceSDR)", isOn: vm.customBinding(\.forceSDR))

                Toggle("초기 세팅 시 창모드(Windowed) 안전 고정 (화이트스크린 방지)", isOn: vm.customBinding(\.borderlessWindowed))
                    .help("Bottle 초기화 또는 'Bottle 레지스트리 재적용' 실행 시 안전한 창모드(Windowed)로 고정합니다. 평소 게임 실행 시에는 인게임 화면 설정을 덮어쓰지 않습니다.")

                Toggle("Apple VideoToolbox 하드웨어 BGA 가속", isOn: vm.customBinding(\.hardwareBGADecoding))

                Toggle("Steam 백그라운드 크로미움 경량화", isOn: vm.customBinding(\.lightweightSteamMode))

                HStack {
                    Toggle("Metal Performance HUD 표시", isOn: vm.directBinding(\.showMetalHUD))
                        .help("게임 화면에 FPS와 프레임 시간을 표시하고 분석용 로그를 저장합니다.")
                    Spacer()
                    Button("HUD 기록 보기") {
                        let latest = LauncherPaths.lastHUDLogURL
                        let dir = HUDLogHistory.directory(for: latest)
                        let files = [latest, dir].filter { FileManager.default.fileExists(atPath: $0.path) }
                        if files.isEmpty {
                            NSWorkspace.shared.open(latest.deletingLastPathComponent())
                        } else {
                            NSWorkspace.shared.activateFileViewerSelecting(files)
                        }
                    }
                    .controlSize(.small)
                    .help("최신 원본과 이전 Steam 세션 최대 5개의 HUD-History 폴더를 Finder에 표시합니다.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var advancedActionsAndLog: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button("Bottle 레지스트리 재적용") {
                    vm.initializeBottleOnly()
                }
                .disabled(vm.isBusy || vm.isGameRunning)

                Button("저장 경로 기본값 복원") {
                    vm.resetToInternalLibraryFolder()
                }
                .disabled(vm.isBusy || vm.isGameRunning)

                Spacer()
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(vm.consoleLogs.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(.caption2, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(8)
            }
            .frame(height: 110)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    // MARK: - Bottom Launch Bar

    private var launchButtonTitle: String {
        if vm.engineStatus == nil { return "엔진 확인 중…" }
        if !vm.isEngineReady { return vm.isBusy ? "엔진 설치 중..." : "1단계: 저지연 엔진 설치" }
        if vm.isPurchaseSession { return "Steam 결제용 실행 중" }
        if vm.isGameRunning { return vm.isDJMAXAudioActive ? "플레이 중 (저지연 부스터 ON)" : "Steam 실행 중" }
        return vm.isSteamInstalled ? "DJMAX RESPECT V 실행" : "2단계: Steam 설치 및 시작"
    }

    private var primaryLaunchBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("현재 활성 세팅: \(vm.config.playMode.title)")
                    .font(.caption.weight(.semibold))
                Text(vm.config.engineTrack == .stockBaseline
                    ? "오디오 순정 WASAPI · 화면 \(vm.config.targetRefreshRate > 0 ? "\(vm.config.targetRefreshRate)Hz" : "무제한") · 엔진 Baseline (\(vm.engineStatus?.baselineWineVersion ?? "Wine"))"
                    : "오디오 \(vm.config.latencyPreset.audioPeriodFrames) Samples · 화면 \(vm.config.targetRefreshRate > 0 ? "\(vm.config.targetRefreshRate)Hz" : "무제한") · 엔진 \(vm.engineStatus?.patchedWineAvailable == true ? "DJMAX Custom (CrossOver 26.3 + DXMT)" : (vm.engineStatus?.baselineWineVersion ?? "준비 중"))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if vm.isEngineReady && vm.isSteamInstalled {
                Button {
                    confirmPurchaseLaunch = true
                } label: {
                    Label("Steam 결제용 열기", systemImage: "creditcard")
                        .fixedSize()
                }
                .disabled(vm.isBusy || vm.isGameRunning)
                .help(vm.isGameRunning ? "먼저 DJMAX와 Steam을 완전히 종료해 주세요." : "게임 내 구매를 위해 이번 실행에만 Steam 오버레이를 허용합니다.")
                .alert("Steam 오버레이를 한 번 허용할까요?", isPresented: $confirmPurchaseLaunch) {
                    Button("취소", role: .cancel) {}
                    Button("Steam 결제용 열기") { vm.launchGame(.purchase) }
                } message: {
                    Text("Steam 설정과 DJMAX 속성에서 게임 내 오버레이를 켜 두세요. 게임에서 Shift+Tab으로 확인할 수 있습니다.\n\n실행만으로 결제되지 않습니다. 게임 종료 후 Steam에 종료를 요청하며, 다음 일반 실행부터 오버레이를 다시 차단합니다.")
                }
            }

            Button("Steam 열기") {
                if vm.isSteamInstalled {
                    vm.launchGame(.steamOnly)
                } else {
                    vm.setupBottleAndSteam()
                }
            }
            .fixedSize()
            .disabled(vm.isBusy || vm.isGameRunning || !vm.isEngineReady)
            .help("Steam을 열어 로그인하거나 게임을 다운로드합니다.")

            Button {
                if !vm.isEngineReady {
                    vm.installPrebuiltEngine()
                } else if vm.isSteamInstalled {
                    vm.launchGame(.game)
                } else {
                    vm.setupBottleAndSteam()
                }
            } label: {
                Label(launchButtonTitle, systemImage: !vm.isEngineReady ? "arrow.down.circle.fill" : "play.fill")
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(vm.isBusy || vm.isGameRunning || vm.engineStatus == nil)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }
}
