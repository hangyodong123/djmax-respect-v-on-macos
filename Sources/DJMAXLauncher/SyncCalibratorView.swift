// Two-step boundary zero-point calibration & Auto-Center UX inspired by DmJudge (https://github.com/rne123/DmJudge).
import SwiftUI
import AppKit
import DJMAXCore

struct AutoCenterRoundRecord: Identifiable {
    let id: UUID
    let roundNumber: Int
    let playedTiming: Int
    let errorMs: Double
    let matchedNotes: Int
    let suggestedTiming: Int
    let converged: Bool
    /// Per-note aligned errors normalized to `판정 타이밍 조절 = 0` (`alignedErr - Double(playedTiming)`).
    let normalizedZeroErrorsMs: [Double]
    /// Whether this round was measured with an unverified (legacy or manual-lock) Step-1 `B₀`.
    let isBaselineUnverified: Bool
    /// Whether this round was measured under a display/resolution/FPS environment mismatched with Step-1 `B₀`.
    let isBaselineEnvMismatch: Bool

    init(
        id: UUID = UUID(),
        roundNumber: Int,
        playedTiming: Int,
        errorMs: Double,
        matchedNotes: Int,
        suggestedTiming: Int,
        converged: Bool,
        normalizedZeroErrorsMs: [Double],
        isBaselineUnverified: Bool = false,
        isBaselineEnvMismatch: Bool = false
    ) {
        self.id = id
        self.roundNumber = roundNumber
        self.playedTiming = playedTiming
        self.errorMs = errorMs
        self.matchedNotes = matchedNotes
        self.suggestedTiming = suggestedTiming
        self.converged = converged
        self.normalizedZeroErrorsMs = normalizedZeroErrorsMs
        self.isBaselineUnverified = isBaselineUnverified
        self.isBaselineEnvMismatch = isBaselineEnvMismatch
    }

    var impliedOptimalTiming: Double {
        Double(playedTiming) - errorMs
    }
}

struct SessionEnvironmentSnapshot: Equatable {
    let audioDeviceName: String
    let audioDeviceUID: String?
    let audioBackend: AudioBackendMode
    let bufferFrames: UInt32
    let targetRefreshRate: Int
    let effectiveAudioLatencyMs: Double
    let isAudioLatencyKnown: Bool
    let displayName: String
    let displayRefreshHz: Int
    let displayUID: String?
    let windowWidth: Int?
    let windowHeight: Int?

    var displayKey: String {
        GearLayoutConfig.displayKey(name: displayName, refreshHz: displayRefreshHz, uid: displayUID)
    }

    var calibrationSignature: String {
        let size: (width: Int, height: Int)?
        if let windowWidth, let windowHeight { size = (windowWidth, windowHeight) } else { size = nil }
        return GearLayoutConfig.makeCalibrationEnvSignature(
            displayName: displayName, displayRefreshHz: displayRefreshHz, displayUID: displayUID,
            targetRefreshRate: targetRefreshRate, windowSize: size
        )
    }

    /// Unique environment key separating rounds & reports across audio device, backend, buffer,
    /// effective latency shift (0.5ms bucket), FPS cap, or monitor switches.
    var environmentKey: String {
        let latBucket = isAudioLatencyKnown ? Int((effectiveAudioLatencyMs * 2.0).rounded()) : -1
        return "\(audioDeviceUID ?? audioDeviceName)|\(audioBackend.rawValue)|\(bufferFrames)|lat:\(latBucket)|\(calibrationSignature)"
    }
}

@MainActor
final class SyncCalibratorViewModel: ObservableObject {
    @Published var profiles: [DeviceSyncProfile]
    @Published var layout: GearLayoutConfig {
        didSet {
            // A round is tied to the lanes actually tracked. This includes presets,
            // manual key swaps, the 5B alternate key and a new gear detection.
            guard lastReport != nil || !autoCenterRounds.isEmpty,
                  oldValue.buttonMode != layout.buttonMode ||
                  oldValue.laneKeyCodes != layout.laneKeyCodes ||
                  oldValue.secondaryCenterKeyCode != layout.secondaryCenterKeyCode ||
                  oldValue.gearLeft != layout.gearLeft || oldValue.gearRight != layout.gearRight ||
                  oldValue.gearTop != layout.gearTop || oldValue.judgmentLineY != layout.judgmentLineY
            else { return }
            discardMeasurementResults()
            statusMessage = "레인 키 또는 기어 위치가 바뀌어 이전 측정 결과와 누적 표본을 비웠습니다."
        }
    }
    @Published var currentInGameTiming: Int = 0 {
        didSet { selectedConversion = false }
    }
    private var selectedConversion = false

    func chooseConvertedTiming() {
        guard let choices = outputChoices else { return }
        currentInGameTiming = choices.converted
        selectedConversion = true
    }
    @Published var reportPlayedTiming: Int = 0 {
        didSet {
            if reportPlayedTiming != oldValue {
                refreshLiveRateRecommendation()
                if let r = lastReport, r.isBaselineCalibrationReliable {
                    if saveMeasuredBaseline(r) {
                        currentInGameTiming = reportPlayedTiming
                    } else {
                        lastReport = nil
                        lastReportEnvironment = nil
                    }
                }
                if let r = lastReport, r.sessionMode == .autoCenter {
                    if let curID = currentReportSavedRoundID {
                        autoCenterRounds.removeAll { $0.id == curID }
                        currentReportSavedRoundID = nil
                    }
                    lastSavedConvergedRoundNumber = nil
                    lastSavedDirectTiming = nil
                }
            }
        }
    }
    @Published var isGearSetupExpanded: Bool = true
    @Published var prioritizeGearSetupFirst: Bool = false
    @Published var showGuidePopover: Bool = false
    @Published var activeStep: SyncSessionMode = .calibrateBaseline
    @Published private(set) var autoCenterRounds: [AutoCenterRoundRecord] = [] {
        didSet {
            refreshPooledAutoCenterSummary()
        }
    }
    @Published private(set) var pooledAutoCenterSummary: PooledTimingSummary?
    @Published var snapshot: CapturedGameSnapshot? {
        didSet {
            if let cg = snapshot?.image {
                snapshotImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            } else {
                snapshotImage = nil
            }
        }
    }
    @Published var snapshotImage: NSImage?
    @Published var hasScreenPermission: Bool = false
    @Published var hasInputPermission: Bool = false
    @Published var isPreparing: Bool = false
    @Published var isMeasuring: Bool = false
    @Published var isStopping: Bool = false
    @Published var isAutoDetecting: Bool = false
    @Published var telemetry: LiveSyncTelemetry?
    @Published var lastReport: SyncAnalysisReport? {
        didSet {
            refreshLiveRateRecommendation()
        }
    }
    /// Exact audio+display environment frozen when the active measurement or `lastReport` was captured.
    @Published var activeMeasurementEnvironment: SessionEnvironmentSnapshot?
    @Published var lastReportEnvironment: SessionEnvironmentSnapshot?
    @Published var roundsEnvironment: SessionEnvironmentSnapshot?
    @Published var liveRateRec: TimingRateRecommendation?
    @Published var liveHistogram: [TimingHistogramBin] = []
    @Published var lastSavedConvergedRoundNumber: Int?
    @Published var currentReportSavedRoundID: UUID?
    @Published var lastSavedDirectTiming: Int?
    @Published var observedWindowSize: (width: Int, height: Int)?
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    @Published var listeningLaneIndex: Int?
    @Published var isListeningForSecondaryCenterKey: Bool = false

    @Published var hardware: HardwareProfile
    @Published var audioTelemetry: AudioDeviceTelemetry?
    @Published var activeBufferFrames: UInt32
    @Published var activeTargetRefreshRate: Int
    @Published var activeAudioBackend: AudioBackendMode
    @Published var isGameSessionActive: Bool
    /// Exact display hosting the running `DJMAX RESPECT V` window (resolves dual-monitor mismatches where
    /// the launcher sits on the MacBook screen while DJMAX runs on an external 165Hz monitor).
    @Published var detectedGameDisplayUID: String?
    @Published var detectedGameDisplayName: String?
    @Published var detectedGameDisplayHz: Int?
    @Published var lastCapturedWindowAspect: Double?

    private var calibrator = LiveSyncCalibrator()
    private var measurementToken: UInt64 = 0
    private var activeCalibratorGeneration: UInt64?
    private var pendingCancelTask: Task<Void, Never>?
    private var snapshotTask: Task<Void, Never>?
    private var windowProbeToken: UInt64 = 0
    nonisolated(unsafe) private var keyCaptureMonitor: Any?
    let onAudioTelemetryUpdated: ((AudioDeviceTelemetry?) -> Void)?
    let onProfilesChanged: ([DeviceSyncProfile]) -> Void

    var isBusyMeasuring: Bool {
        isPreparing || isMeasuring || isStopping
    }

    init(
        hardware: HardwareProfile,
        audioTelemetry: AudioDeviceTelemetry?,
        activeBufferFrames: UInt32,
        activeTargetRefreshRate: Int = 0,
        activeAudioBackend: AudioBackendMode = .macCoreASIO,
        isGameSessionActive: Bool = false,
        onAudioTelemetryUpdated: ((AudioDeviceTelemetry?) -> Void)? = nil,
        onProfilesChanged: @escaping ([DeviceSyncProfile]) -> Void
    ) {
        self.hardware = hardware
        self.audioTelemetry = audioTelemetry
        self.activeBufferFrames = activeBufferFrames
        self.activeTargetRefreshRate = activeTargetRefreshRate
        self.activeAudioBackend = activeAudioBackend
        self.isGameSessionActive = isGameSessionActive
        self.onAudioTelemetryUpdated = onAudioTelemetryUpdated
        self.onProfilesChanged = onProfilesChanged
        let loadedProfiles = SyncProfileStore.loadProfiles()
        self.profiles = loadedProfiles
        let initialDisplay = GearLayoutConfig.displayKey(name: hardware.displayName, refreshHz: hardware.displayMaxRefreshHz, uid: hardware.displayUID)
        let loadedLayout = SyncProfileStore.loadGearLayout(forDisplayKey: initialDisplay)
        self.layout = loadedLayout
        self.isGearSetupExpanded = !loadedLayout.hasBeenConfigured
        self.prioritizeGearSetupFirst = !loadedLayout.hasBeenConfigured
        refreshPermissions()

        applyRecommendedTiming()
        self.activeStep = hasLockedZeroBaseline ? .autoCenter : .calibrateBaseline
    }

    /// Probes the running DJMAX window's host monitor & size on sheet open / screen change (zero pixel capture)
    /// so dual-monitor setups immediately load the game monitor's profile and avoid false env-mismatch banners.
    func probeRunningGameWindowContext() {
        guard hasScreenPermission, !isBusyMeasuring else { return }
        windowProbeToken &+= 1
        let token = windowProbeToken
        Task { [weak self] in
            guard self?.windowProbeToken == token, self?.isBusyMeasuring == false else { return }
            let ctx = await LiveSyncCalibrator.probeGameWindowContext()
            guard let self, token == self.windowProbeToken, !self.isBusyMeasuring else { return }
            if let ctx, let name = ctx.displayName, let hz = ctx.displayRefreshHz {
                self.setGameWindowContext(name: name, hz: hz, uid: ctx.displayUID, size: ctx.windowSize)
            } else if !self.isGameSessionActive {
                self.resetGameWindowContext()
            }
        }
    }

    // All display changes (including a moved game on an unchanged desktop)
    // go through the same selection path. Never carry a report to another screen.
    func setGameWindowContext(name: String, hz: Int, uid: String? = nil, size: (width: Int, height: Int)) {
        windowProbeToken &+= 1
        let previous = currentEnvironmentSnapshot
        detectedGameDisplayUID = uid
        detectedGameDisplayName = name
        detectedGameDisplayHz = hz
        observedWindowSize = size
        lastCapturedWindowAspect = Double(size.width) / Double(max(1, size.height))
        reconcileDisplay(previous: previous)
    }

    private func resetGameWindowContext() {
        let previous = currentEnvironmentSnapshot
        clearGameWindowContext()
        reconcileDisplay(previous: previous)
    }

    private func clearGameWindowContext() {
        windowProbeToken &+= 1
        cancelSnapshot()
        stopListeningForLaneKey()
        detectedGameDisplayUID = nil
        detectedGameDisplayName = nil
        detectedGameDisplayHz = nil
        observedWindowSize = nil
        lastCapturedWindowAspect = nil
        snapshot = nil
    }

    func screenConfigurationChanged() {
        // The game may have moved even when the launcher's own NSScreen.main is unchanged.
        let wasMeasuring = isBusyMeasuring
        cleanupBeforeDismiss()
        hardware = HardwareDetector.detectCurrentMac()
        resetGameWindowContext()
        if wasMeasuring {
            discardMeasurementResults()
            statusMessage = nil
            errorMessage = "화면 구성이 변경돼 측정을 중단했습니다. 게임이 표시되는 모니터를 확인한 뒤 다시 시작해 주세요."
        }
        probeRunningGameWindowContext()
    }

    private func reconcileDisplay(previous: SessionEnvironmentSnapshot) {
        let switched = layout.selectedDisplayKey != currentDisplayKey
        let sizeChanged = previous.calibrationSignature != currentEnvironmentSnapshot.calibrationSignature
        guard switched || sizeChanged else { return }
        stopListeningForLaneKey()
        let hadResults = lastReport != nil || !autoCenterRounds.isEmpty
        discardMeasurementResults()
        snapshot = nil
        if switched {
            layout = SyncProfileStore.loadGearLayout(forDisplayKey: currentDisplayKey)
            activeStep = hasLockedZeroBaseline ? .autoCenter : .calibrateBaseline
            isGearSetupExpanded = !layout.hasBeenConfigured
            prioritizeGearSetupFirst = !layout.hasBeenConfigured
            profiles = SyncProfileStore.loadProfiles()
            applyRecommendedTiming()
            statusMessage = nil
        } else if previous.effectiveAudioLatencyMs != currentEffectiveAudioLatencyMs {
            // A window can appear/disappear on the same screen, switching the
            // latency model between the requested and the observed HAL buffer.
            applyRecommendedTiming()
        }
        if hadResults {
            statusMessage = "모니터 또는 창 크기가 바뀌어 이전 측정 결과와 누적 표본을 비웠습니다."
        }
    }

    private func applyRecommendedTiming() {
        let recommendation = currentRecommendation
        let choices = outputChoices
        let timing = choices?.original ?? recommendation.suggestedJudgmentTiming ?? 0
        currentInGameTiming = timing
        if choices == nil, case .convertedFromReference = recommendation { selectedConversion = true }
        reportPlayedTiming = timing
    }

    deinit {
        if let mon = keyCaptureMonitor, Thread.isMainThread {
            NSEvent.removeMonitor(mon)
        }
    }

    var currentEnvironmentSnapshot: SessionEnvironmentSnapshot {
        SessionEnvironmentSnapshot(
            audioDeviceName: currentAudioDeviceName,
            audioDeviceUID: audioTelemetry?.deviceUID,
            audioBackend: activeAudioBackend,
            bufferFrames: activeBufferFrames,
            targetRefreshRate: activeTargetRefreshRate,
            effectiveAudioLatencyMs: currentEffectiveAudioLatencyMs,
            isAudioLatencyKnown: audioTelemetry != nil,
            displayName: activeDisplayName,
            displayRefreshHz: activeDisplayRefreshHz,
            displayUID: activeDisplayUID,
            windowWidth: currentWindowSize?.width,
            windowHeight: currentWindowSize?.height
        )
    }

    func updateEnvironment(
        hardware: HardwareProfile,
        audioTelemetry: AudioDeviceTelemetry?,
        activeBufferFrames: UInt32,
        activeTargetRefreshRate: Int,
        activeAudioBackend: AudioBackendMode,
        isGameSessionActive: Bool = false
    ) {
        let prevEnv = currentEnvironmentSnapshot
        let displayTopologyChanged = hardware.displayName != self.hardware.displayName
            || hardware.displayMaxRefreshHz != self.hardware.displayMaxRefreshHz
            || hardware.displayUID != self.hardware.displayUID
        let gameEnded = self.isGameSessionActive && !isGameSessionActive
        if displayTopologyChanged || gameEnded {
            clearGameWindowContext()
        }
        self.hardware = hardware
        self.audioTelemetry = audioTelemetry
        self.activeBufferFrames = activeBufferFrames
        self.activeTargetRefreshRate = activeTargetRefreshRate
        self.activeAudioBackend = activeAudioBackend
        self.isGameSessionActive = isGameSessionActive

        let newEnv = currentEnvironmentSnapshot
        if gameEnded || prevEnv.environmentKey != newEnv.environmentKey {
            let wasMeasuring = isBusyMeasuring
            let hadResults = lastReport != nil || !autoCenterRounds.isEmpty
            if wasMeasuring { cleanupBeforeDismiss() }
            if layout.selectedDisplayKey != currentDisplayKey {
                reconcileDisplay(previous: prevEnv)
            } else {
                discardMeasurementResults()
                applyRecommendedTiming()
            }
            if gameEnded {
                errorMessage = nil
                statusMessage = wasMeasuring
                    ? "게임이 종료되어 측정을 중단했습니다. 진행 중인 결과는 저장하지 않았습니다."
                    : "게임이 종료되어 다음 실행에 사용할 화면과 오디오 설정을 표시합니다."
            } else if wasMeasuring {
                statusMessage = nil
                errorMessage = "측정 중 오디오 장치·버퍼 또는 모니터가 변경되어 측정을 중단했습니다. 장치를 고정한 뒤 다시 측정해 주세요."
            } else if hadResults {
                statusMessage = "장치가 '\(newEnv.audioDeviceName) + \(newEnv.displayName) (\(newEnv.displayRefreshHz)Hz)'로 변경되어 이전 측정 결과와 누적 표본을 비웠습니다."
            }
        }
        if displayTopologyChanged && !gameEnded {
            probeRunningGameWindowContext()
        }
    }

    var hasLockedZeroBaseline: Bool {
        layout.calibratedCaptureZeroBiasMs != nil && layout.calibratedDisplayKey == currentDisplayKey
    }

    var isCurrentBaselineVerified: Bool {
        guard hasLockedZeroBaseline else { return false }
        guard layout.calibratedZeroBiasManualLock != true else { return false }
        guard let ci = layout.calibratedCaptureZeroBiasCIHalfWidthMs, (0...3.0).contains(ci) else { return false }
        return baselineEnvironmentMismatchReason == nil
    }

    var hasUnverifiedPooledRounds: Bool {
        !isCurrentBaselineVerified || autoCenterRounds.contains { $0.isBaselineUnverified || $0.isBaselineEnvMismatch }
    }

    var currentWindowSize: (width: Int, height: Int)? {
        if let ws = observedWindowSize { return ws }
        if let cap = snapshot { return (cap.windowWidth, cap.windowHeight) }
        return nil
    }

    var isLastRoundConverged: Bool {
        autoCenterRounds.last?.converged == true
    }

    var nextRoundNumber: Int {
        (autoCenterRounds.map(\.roundNumber).max() ?? 0) + 1
    }

    func refreshPooledAutoCenterSummary() {
        let samples = autoCenterRounds.map {
            PooledRoundSample(
                playedTiming: $0.playedTiming,
                errorMs: $0.errorMs,
                matchedNotes: $0.matchedNotes,
                normalizedZeroErrorsMs: $0.normalizedZeroErrorsMs
            )
        }
        pooledAutoCenterSummary = SyncEstimator.summarizePooledRounds(
            samples,
            halfWindowMs: layout.activeJudgmentWindow.halfWindowMs
        )
    }

    private func normalizedZeroErrors(from report: SyncAnalysisReport) -> [Double] {
        // `report.alignedErrorsMs` is aligned at `report.currentInGameTiming`.
        // Shifting by `reportPlayedTiming - report.currentInGameTiming` aligns to `reportPlayedTiming`,
        // then subtracting `reportPlayedTiming` yields exact `판정 타이밍 조절 = 0` errors.
        let shiftToZero = report.zeroBiasLockedFromLabels
            ? -Double(reportPlayedTiming)
            : -Double(report.currentInGameTiming)
        return report.alignedErrorsMs.map { $0 + shiftToZero }
    }

    func setJudgmentWindow(_ window: SyncJudgmentWindow) {
        guard !isBusyMeasuring else { return }
        layout.judgmentWindow = window
        lastSavedConvergedRoundNumber = nil
        lastSavedDirectTiming = nil
        saveLayout()
        refreshLiveRateRecommendation()
        refreshPooledAutoCenterSummary()
    }

    func effectiveJudgmentWindow(for report: SyncAnalysisReport) -> SyncJudgmentWindow {
        // Step 1 ML calibration is tied to the exact judgment window played during that session;
        // Step 2 RATE simulation can be re-evaluated live under Normal / Hard / Max.
        report.sessionMode == .autoCenter ? layout.activeJudgmentWindow : report.judgmentWindow
    }

    func refreshLiveRateRecommendation() {
        guard let r = lastReport, !r.alignedErrorsMs.isEmpty else {
            liveRateRec = nil
            liveHistogram = []
            return
        }
        let shift = r.zeroBiasLockedFromLabels ? 0.0 : Double(reportPlayedTiming - r.currentInGameTiming)
        let activeWin = effectiveJudgmentWindow(for: r)
        liveRateRec = SyncEstimator.recommendTiming(
            alignedErrorsMs: r.alignedErrorsMs,
            timingShiftMs: shift,
            playedTiming: reportPlayedTiming,
            halfWindowMs: activeWin.halfWindowMs
        )
        liveHistogram = SyncEstimator.buildHistogram(r.alignedErrorsMs, shiftMs: shift)
    }

    func selectStep(_ step: SyncSessionMode) {
        guard !isBusyMeasuring else { return }
        if step == .autoCenter {
            if let rep = lastReport, rep.isBaselineCalibrationReliable {
                confirmSolvedBaselineAndProceed(fromReport: rep)
                return
            }
            if !hasLockedZeroBaseline {
                errorMessage = "먼저 1단계에서 기준 눈금(B₀)을 1회 맞춰 주세요."
                return
            }
        }
        activeStep = step
        lastReport = nil
        lastReportEnvironment = nil
        lastSavedConvergedRoundNumber = nil
        currentReportSavedRoundID = nil
        lastSavedDirectTiming = nil
        errorMessage = nil
        statusMessage = nil
    }

    func invalidateZeroBaselineForGeometryChange() {
        layout.clearCalibrationPreservingJudgmentLine()
        discardMeasurementResults()
        activeStep = .calibrateBaseline
    }

    func handleJudgmentLineChanged(_ newY: Double) {
        guard !isBusyMeasuring, !isAutoDetecting else { return }
        if hasLockedZeroBaseline && layout.calibratedJudgmentLineY == nil {
            layout.calibratedJudgmentLineY = layout.judgmentLineY
        }
        let baselineY = layout.calibratedJudgmentLineY ?? layout.judgmentLineY
        if abs(newY - baselineY) >= 0.002 && (hasLockedZeroBaseline || lastReport != nil) {
            invalidateZeroBaselineForGeometryChange()
        }
        layout.judgmentLineY = newY
        layout.isJudgmentLineConfirmed = true
        layout.isConfigured = true
    }

    func adjacentBracketTarget(playedTiming: Int, errorMs: Double) -> Int? {
        // Exclude the round already recorded for the currently open report card so saving a bracket-converged
        // result does not compare the report against itself and snap out of the converged state.
        let prev: AutoCenterRoundRecord? = {
            if let curID = currentReportSavedRoundID, autoCenterRounds.last?.id == curID {
                return autoCenterRounds.dropLast().last
            }
            return autoCenterRounds.last
        }()
        guard let prev else { return nil }
        guard abs(prev.playedTiming - playedTiming) == 1 else { return nil }
        guard prev.errorMs * errorMs < 0 else { return nil }
        // Monotonicity guard: increasing in-game timing (+1) must shift error toward positive (+SLOW),
        // and decreasing (-1) must shift error toward negative (-FAST). Reject contradictory swings.
        guard Double(playedTiming - prev.playedTiming) * (errorMs - prev.errorMs) > 0 else { return nil }
        guard abs(prev.errorMs) <= 2.5, abs(errorMs) <= 1.5 else { return nil }
        return abs(errorMs) <= abs(prev.errorMs) ? playedTiming : prev.playedTiming
    }

    var activeDisplayName: String {
        detectedGameDisplayName ?? hardware.displayName
    }

    var activeDisplayRefreshHz: Int {
        detectedGameDisplayHz ?? hardware.displayMaxRefreshHz
    }

    var activeDisplayUID: String? {
        detectedGameDisplayName == nil ? hardware.displayUID : detectedGameDisplayUID
    }

    var activeDisplayLabel: String {
        MonitorIdentity.label(name: activeDisplayName, uid: activeDisplayUID)
    }

    var currentDisplayKey: String {
        GearLayoutConfig.displayKey(name: activeDisplayName, refreshHz: activeDisplayRefreshHz, uid: activeDisplayUID)
    }

    var baselineEnvironmentMismatchReason: String? {
        guard hasLockedZeroBaseline else { return nil }
        if let sigReason = GearLayoutConfig.calibrationEnvMismatchReason(
            savedSignature: layout.calibratedEnvSignature,
            displayName: activeDisplayName,
            displayRefreshHz: activeDisplayRefreshHz,
            displayUID: activeDisplayUID,
            targetRefreshRate: activeTargetRefreshRate,
            windowSize: currentWindowSize
        ) {
            return "화면 환경 변경 감지(\(sigReason)): 캡처 지연이 달라졌을 수 있어 1단계 기준 눈금(B₀) 재교정을 권장합니다."
        }
        if let savedDisp = layout.calibratedDisplayKey, savedDisp != currentDisplayKey {
            return "현재 모니터(\(activeDisplayName) \(activeDisplayRefreshHz)Hz)가 기준 눈금(B₀) 교정 당시와 다릅니다. 정확도를 위해 1단계 재교정을 권장합니다."
        }
        if let savedAspect = layout.calibratedWindowAspect,
           let curAspect = lastCapturedWindowAspect,
           abs(curAspect - savedAspect) / max(0.1, savedAspect) >= 0.03 {
            return "게임 창 비율이 기준 눈금(B₀) 교정 당시와 달라졌습니다. 기어 영역과 판정선을 다시 확인하고 1단계 재교정을 권장합니다."
        }
        return nil
    }

    var currentAudioDeviceName: String {
        audioTelemetry?.deviceName ?? "기본 오디오 장치"
    }

    var useObservedAudioBuffer: Bool {
        isGameSessionActive || isBusyMeasuring || detectedGameDisplayName != nil
    }

    var observedBufferDivergesFromRequested: Bool {
        guard useObservedAudioBuffer, let audio = audioTelemetry, audio.bufferFrameSize >= 16 else { return false }
        let minBuf = max(UInt32(16), audio.minBufferFrameSize)
        let maxBuf = max(minBuf, audio.maxBufferFrameSize)
        let clampedReq = min(max(activeBufferFrames, minBuf), maxBuf)
        return audio.bufferFrameSize != clampedReq
    }

    var currentEffectiveAudioLatencyMs: Double {
        guard let audio = audioTelemetry else { return 0.0 }
        return SyncProfileStore.effectiveAudioLatencyMs(
            telemetry: audio,
            targetBufferFrames: activeBufferFrames,
            audioBackend: activeAudioBackend,
            useObservedBuffer: useObservedAudioBuffer
        )
    }

    var currentLegacyAudioLatencyMs: Double? {
        audioTelemetry.map {
            SyncProfileStore.legacyAudioLatencyMs(
                telemetry: $0,
                targetBufferFrames: activeBufferFrames,
                useObservedBuffer: useObservedAudioBuffer
            )
        }
    }

    var currentRecommendation: DeviceSyncRecommendation {
        SyncProfileStore.resolveRecommendation(
            profiles: profiles,
            audioDeviceName: currentAudioDeviceName,
            audioDeviceUID: audioTelemetry?.deviceUID,
            audioBackend: activeAudioBackend,
            currentAudioLatencyMs: currentEffectiveAudioLatencyMs,
            currentLegacyAudioLatencyMs: currentLegacyAudioLatencyMs,
            isAudioLatencyKnown: audioTelemetry != nil,
            observedBufferDivergesFromRequested: observedBufferDivergesFromRequested,
            displayName: activeDisplayName,
            displayRefreshHz: activeDisplayRefreshHz,
            displayUID: activeDisplayUID
        )
    }

    var outputChoices: AudioTimingChoices? {
        guard let audioTelemetry else { return nil }
        return currentRecommendation.optionsForNewOutput(name: audioTelemetry.deviceName, uid: audioTelemetry.deviceUID)
    }

    func existingProfile(for env: SessionEnvironmentSnapshot) -> DeviceSyncProfile? {
        SyncProfileStore.exactProfile(
            profiles: profiles, audioDeviceName: env.audioDeviceName, audioDeviceUID: env.audioDeviceUID,
            audioBackend: env.audioBackend, displayName: env.displayName, displayRefreshHz: env.displayRefreshHz,
            displayUID: env.displayUID
        )
    }

    var hasAllRequiredPermissions: Bool {
        hasScreenPermission && hasInputPermission
    }

    func refreshPermissions() {
        hasScreenPermission = LiveSyncCalibrator.hasScreenRecordingPermission()
        hasInputPermission = LiveSyncCalibrator.hasInputMonitoringPermission()
    }

    func setButtonMode(_ mode: SyncButtonMode) {
        guard !isBusyMeasuring, !isAutoDetecting, mode != layout.buttonMode else { return }
        stopListeningForLaneKey()
        layout.buttonMode = mode
        layout.laneKeyCodes = mode.defaultKeyCodes
        layout.secondaryCenterKeyCode = mode.defaultSecondaryCenterKeyCode
        saveLayout()
    }

    @discardableResult
    func saveLayout() -> Bool {
        do {
            try SyncProfileStore.saveGearLayout(layout)
            return true
        } catch {
            errorMessage = "기어·눈금 설정 저장 실패: \(error.localizedDescription)"
            return false
        }
    }

    func beginListeningForLaneKey(_ laneIndex: Int) {
        guard !isBusyMeasuring, !isAutoDetecting else { return }
        stopListeningForLaneKey()
        listeningLaneIndex = laneIndex
        keyCaptureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, let targetLane = self.listeningLaneIndex else { return event }
            if self.isBusyMeasuring {
                self.stopListeningForLaneKey()
                return event
            }
            if event.type == .keyDown && event.keyCode == 53 { // Esc cancels
                self.stopListeningForLaneKey()
                return nil
            }
            if event.type == .flagsChanged && event.keyCode != 56 && event.keyCode != 60 {
                return event
            }
            if targetLane < self.layout.laneKeyCodes.count {
                let previousCode = self.layout.laneKeyCodes[targetLane]
                if let duplicateIdx = self.layout.laneKeyCodes.firstIndex(of: event.keyCode), duplicateIdx != targetLane {
                    self.layout.laneKeyCodes[duplicateIdx] = previousCode
                }
                if self.layout.secondaryCenterKeyCode == event.keyCode {
                    self.layout.secondaryCenterKeyCode = previousCode
                }
                self.layout.laneKeyCodes[targetLane] = event.keyCode
                self.saveLayout()
            }
            self.stopListeningForLaneKey()
            return nil
        }
    }

    func beginListeningForSecondaryCenterKey() {
        guard !isBusyMeasuring, !isAutoDetecting, layout.buttonMode == .fiveB else { return }
        stopListeningForLaneKey()
        isListeningForSecondaryCenterKey = true
        keyCaptureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, self.isListeningForSecondaryCenterKey else { return event }
            if self.isBusyMeasuring {
                self.stopListeningForLaneKey()
                return event
            }
            if event.type == .keyDown && event.keyCode == 53 { // Esc cancels
                self.stopListeningForLaneKey()
                return nil
            }
            if event.type == .keyDown && event.keyCode == 51 { // Backspace clears secondary key
                self.layout.secondaryCenterKeyCode = nil
                self.saveLayout()
                self.stopListeningForLaneKey()
                return nil
            }
            if event.type == .flagsChanged && event.keyCode != 56 && event.keyCode != 60 {
                return event
            }
            if let duplicateIdx = self.layout.laneKeyCodes.firstIndex(of: event.keyCode) {
                if let prevAlt = self.layout.secondaryCenterKeyCode {
                    self.layout.laneKeyCodes[duplicateIdx] = prevAlt
                } else {
                    self.errorMessage = "이미 L\(duplicateIdx + 1)에 지정된 키입니다. 다른 키를 눌러 주세요."
                    self.stopListeningForLaneKey()
                    return nil
                }
            }
            self.layout.secondaryCenterKeyCode = event.keyCode
            self.errorMessage = nil
            self.saveLayout()
            self.stopListeningForLaneKey()
            return nil
        }
    }

    func stopListeningForLaneKey() {
        if let mon = keyCaptureMonitor {
            NSEvent.removeMonitor(mon)
            keyCaptureMonitor = nil
        }
        listeningLaneIndex = nil
        isListeningForSecondaryCenterKey = false
    }

    private func cancelSnapshot() {
        snapshotTask?.cancel()
        snapshotTask = nil
        isAutoDetecting = false
    }

    func captureSnapshot() {
        guard !isBusyMeasuring, !isAutoDetecting else { return }
        cancelSnapshot()
        errorMessage = nil
        statusMessage = "DJMAX 게임 화면을 캡처하는 중..."
        snapshotTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                let cap = try await LiveSyncCalibrator.captureGameSnapshot()
                guard !Task.isCancelled, !self.isBusyMeasuring else { return }
                guard let name = cap.displayName, let hz = cap.displayRefreshHz else {
                    throw LiveSyncError.captureFailed("게임이 표시되는 모니터를 확인하지 못했습니다.")
                }
                self.setGameWindowContext(name: name, hz: hz, uid: cap.displayUID, size: (cap.windowWidth, cap.windowHeight))
                self.snapshot = cap
                self.refreshPermissions()
                self.statusMessage = "스냅샷 캡처 완료 (\(cap.windowWidth) × \(cap.windowHeight)). 노란 판정선과 파란 기어 영역을 맞춰 주세요."
            } catch {
                guard !Task.isCancelled, !self.isBusyMeasuring else { return }
                self.refreshPermissions()
                self.errorMessage = error.localizedDescription
                self.statusMessage = nil
            }
        }
    }

    func autoDetectGearBounds() {
        guard !isBusyMeasuring && !isAutoDetecting else { return }
        guard snapshot?.image != nil || hasScreenPermission else {
            errorMessage = "먼저 '게임 화면 스냅샷 가져오기'를 눌러 주세요."
            return
        }
        cancelSnapshot()
        stopListeningForLaneKey()
        isAutoDetecting = true
        let initialButtonMode = layout.buttonMode
        errorMessage = nil
        statusMessage = "여러 프레임을 연속 분석해 안정적인 기어와 판정선 위치를 찾는 중..."

        let fallbackImg = snapshot?.image
        snapshotTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled {
                    self.isAutoDetecting = false
                }
            }

            var detected: (left: Double, right: Double, judgmentLineY: Double?, agreedFrames: Int, judgmentLineAgreedFrames: Int)?
            var didAttemptLiveBurst = false
            if self.hasScreenPermission {
                didAttemptLiveBurst = true
                do {
                    let burst = try await LiveSyncCalibrator.captureMultiFrameConsensusSnapshot(frameCount: 5)
                    guard !Task.isCancelled, !self.isBusyMeasuring else { return }
                    let cap = burst.snapshot
                    guard let name = cap.displayName, let hz = cap.displayRefreshHz else {
                        self.statusMessage = nil
                        self.errorMessage = "게임 모니터를 확인하지 못했습니다. 다시 감지해 주세요."
                        return
                    }
                    self.setGameWindowContext(name: name, hz: hz, uid: cap.displayUID, size: (cap.windowWidth, cap.windowHeight))
                    self.snapshot = cap
                    detected = burst.consensus
                } catch {
                    guard !Task.isCancelled else { return }
                    self.errorMessage = error.localizedDescription
                    self.statusMessage = nil
                    return
                }
            }
            guard !Task.isCancelled, !self.isBusyMeasuring, self.layout.buttonMode == initialButtonMode else {
                return
            }
            // Only fall back to a cached single snapshot when live multi-frame capture could not run at all
            // (never bypass a failed live burst with an older cached frame!).
            if !didAttemptLiveBurst, detected == nil, let img = fallbackImg,
               let single = LiveSyncCalibrator.autoDetectGearGeometry(from: img) {
                // Cached images can suggest X bounds, never confirm Y.
                detected = (single.left, single.right, nil, 1, 0)
            }

            guard let geom = detected else {
                self.errorMessage = "어두운 기어 영역을 자동으로 찾지 못했습니다. 곡 플레이 화면에서 스냅샷을 찍거나 아래 슬라이더로 직접 맞춰 주세요."
                self.statusMessage = nil
                return
            }

            // Guard against suspiciously truncated gear width or single-lane inward jump when a configured gear exists
            // (e.g. bright long note on Lane 1 shrinking 4B width to ~73% while right edge stays anchored!)
            let newWidth = geom.right - geom.left
            let existingWidth = self.layout.gearRight - self.layout.gearLeft
            let laneW = existingWidth / Double(max(4, self.layout.buttonMode.laneCount))
            let leftOneSidedShrink = (geom.left - self.layout.gearLeft) >= laneW * 0.65
                && abs(geom.right - self.layout.gearRight) <= 0.025
            let rightOneSidedShrink = (self.layout.gearRight - geom.right) >= laneW * 0.65
                && abs(geom.left - self.layout.gearLeft) <= 0.025
            if self.layout.hasBeenConfigured && existingWidth >= 0.20
                && (newWidth < existingWidth * 0.80 || leftOneSidedShrink || rightOneSidedShrink) {
                self.errorMessage = String(
                    format: "자동 감지된 기어 폭(%.1f%%)이 기존 설정(%.1f%%)보다 1레인 이상 좁아져 적용을 보류했습니다. 노트·이펙트가 적은 화면에서 다시 시도하거나 슬라이더로 확인해 주세요.",
                    newWidth * 100, existingWidth * 100
                )
                self.statusMessage = nil
                return
            }

            let wasConfigured = self.layout.hasBeenConfigured
            let hadConfirmedJudgmentLine = self.layout.hasConfirmedJudgmentLine
            self.layout.gearLeft = geom.left
            self.layout.gearRight = geom.right

            // Protect an already-verified B_0 from accidental wipes on minor/unexpected judgment-line jumps:
            // keep the existing judgmentLineY when B_0 is locked and the shift exceeds 0.2%, instructing the user clearly.
            var protectedBaselineNote: String?
            if let jy = geom.judgmentLineY {
                let baselineY = self.layout.calibratedJudgmentLineY ?? self.layout.judgmentLineY
                if self.hasLockedZeroBaseline && abs(jy - baselineY) >= 0.002 {
                    protectedBaselineNote = String(
                        format: "기존 기준 눈금(B₀) 보호를 위해 판정선(%.1f%%)은 유지했습니다(감지값 %.1f%%). 기어 스킨·해상도를 바꿨다면 [이 화면 눈금 초기화] 후 다시 맞춰 주세요.",
                        self.layout.judgmentLineY * 100, jy * 100
                    )
                } else {
                    self.handleJudgmentLineChanged(jy)
                }
                self.layout.isJudgmentLineConfirmed = true
                self.layout.isConfigured = true
            } else if hadConfirmedJudgmentLine {
                // Preserve previously confirmed judgment line & B₀ intact when re-detection cannot confirm Y
                self.layout.isJudgmentLineConfirmed = true
                self.layout.isConfigured = true
            } else {
                // First-time setup with unconfirmed Y (e.g. key-guide banner competing with judgment bar):
                // explicitly record `isJudgmentLineConfirmed = false` and do NOT mark `isConfigured = true`!
                self.layout.isJudgmentLineConfirmed = false
            }
            guard self.saveLayout() else {
                self.statusMessage = nil
                return
            }
            self.errorMessage = nil

            let xFrameTag = geom.agreedFrames >= 2 ? " (기어 \(geom.agreedFrames)프레임 합의)" : ""
            let xyFrameTag = geom.agreedFrames >= 2
                ? " (기어 \(geom.agreedFrames)·판정선 \(geom.judgmentLineAgreedFrames)프레임 합의)"
                : ""
            let firstTimeCheckNote = wasConfigured ? "" : " 최초 설정 시 아래 미리보기에서 파란 테두리가 모든 레인을 감싸는지 확인해 주세요."
            if let note = protectedBaselineNote {
                self.statusMessage = String(
                    format: "기어(%.1f%% ~ %.1f%%) 자동 감지 완료%@. %@",
                    geom.left * 100, geom.right * 100, xFrameTag, note
                )
            } else if let jy = geom.judgmentLineY {
                self.statusMessage = String(
                    format: "기어(%.1f%% ~ %.1f%%) + 노란 판정선(%.1f%%) 자동 감지 완료%@!%@",
                    geom.left * 100, geom.right * 100, jy * 100, xyFrameTag, firstTimeCheckNote
                )
            } else if hadConfirmedJudgmentLine {
                self.statusMessage = String(
                    format: "기어 좌우 영역 자동 감지 완료 (%.1f%% ~ %.1f%%)%@. 판정선 합의가 부족해 기존 확정 판정선(%.1f%%)을 유지했습니다.",
                    geom.left * 100, geom.right * 100, xFrameTag, self.layout.judgmentLineY * 100
                )
            } else {
                self.statusMessage = String(
                    format: "기어 좌우 영역만 자동 감지 완료 (%.1f%% ~ %.1f%%)%@. 키 가이드·이펙트가 사라진 뒤 다시 감지하거나 아래 '노란 판정선 높이' 슬라이더로 확정해 주세요.",
                    geom.left * 100, geom.right * 100, xFrameTag
                )
            }
        }
    }

    func applyFourBKeyPreset(_ keyCodes: [UInt16], label: String) {
        guard !isBusyMeasuring, !isAutoDetecting else { return }
        stopListeningForLaneKey()
        layout.buttonMode = .fourB
        layout.laneKeyCodes = keyCodes
        layout.secondaryCenterKeyCode = nil
        guard saveLayout() else { return }
        statusMessage = "4B 레인 키를 '\(label)' 배열로 변경했습니다."
    }

    func proposedBaseline(for report: SyncAnalysisReport) -> Double {
        let bias = report.zeroBiasLockedFromLabels ? report.captureZeroBiasMs : -report.rawTrimmedMeanErrorMs
        return bias - Double(reportPlayedTiming)
    }

    // Automatic save, timing correction and explicit confirmation must all
    // write the environment that produced the measurement, never the new host.
    private func saveMeasuredBaseline(_ report: SyncAnalysisReport, allowTemporary: Bool = false) -> Bool {
        guard report.sessionMode == .calibrateBaseline, report.isBaselineCalibrationReliable || allowTemporary,
              let env = lastReportEnvironment, env.displayKey == layout.selectedDisplayKey,
              env.calibrationSignature == currentEnvironmentSnapshot.calibrationSignature else {
            statusMessage = nil
            errorMessage = "측정 당시의 모니터·주사율·창 크기를 확인할 수 없어 기준 눈금을 변경하지 않았습니다. 다시 측정해 주세요."
            return false
        }
        var updated = layout
        updated.calibratedCaptureZeroBiasMs = proposedBaseline(for: report)
        updated.calibratedCaptureZeroBiasCIHalfWidthMs = report.zeroBiasLockedFromLabels ? report.zeroBiasCIHalfWidthMs : nil
        updated.calibratedZeroBiasManualLock = !report.isBaselineCalibrationReliable
        updated.calibratedJudgmentLineY = layout.judgmentLineY
        updated.calibratedDisplayKey = env.displayKey
        updated.calibratedWindowAspect = lastCapturedWindowAspect
        updated.calibratedEnvSignature = env.calibrationSignature
        updated.isJudgmentLineConfirmed = true
        updated.isConfigured = true
        do {
            try SyncProfileStore.saveGearLayout(updated)
            layout = updated
            return true
        } catch {
            statusMessage = nil
            errorMessage = "기준 눈금 저장 실패: \(error.localizedDescription)"
            return false
        }
    }

    func confirmSolvedBaselineAndProceed(fromReport report: SyncAnalysisReport, allowTemporary: Bool = false) {
        guard report.sessionMode == .calibrateBaseline,
              report.matchedNotes >= 20, report.silentLaneIndices.isEmpty else {
            errorMessage = "1단계에서 모든 레인에 충분한 노트가 매칭된 뒤 기준 눈금을 잠글 수 있습니다."
            return
        }
        guard report.isBaselineCalibrationReliable || allowTemporary else {
            errorMessage = "기준 눈금을 변경하지 않았습니다. 임시값을 사용하려면 교체를 확인해 주세요."
            return
        }
        let biasAtZero = proposedBaseline(for: report)
        guard saveMeasuredBaseline(report, allowTemporary: allowTemporary) else { return }
        currentInGameTiming = reportPlayedTiming
        discardMeasurementResults()
        activeStep = .autoCenter
        errorMessage = nil
        statusMessage = report.isBaselineCalibrationReliable
            ? String(format: "기준 눈금(B₀ %+.1fms)을 고정했습니다. 인게임 FAST/SLOW를 끄고 2단계를 시작해 주세요.", biasAtZero)
            : String(format: "임시 B₀ %+.1fms를 저장했습니다. 2단계 결과도 임시로 표시됩니다. 안정된 환경에서 1단계를 다시 측정해 주세요.", biasAtZero)
    }

    func clearZeroBaseline() {
        guard !isBusyMeasuring, !isAutoDetecting, hasLockedZeroBaseline else { return }
        var clearedLayout = layout
        clearedLayout.clearCalibrationPreservingJudgmentLine()

        // Persist cleared layout FIRST so disk write failures never leave UI pretending B₀ was cleared!
        do {
            try SyncProfileStore.saveGearLayout(clearedLayout)
        } catch {
            statusMessage = nil
            errorMessage = "기준 눈금(B₀) 초기화 저장 실패: \(error.localizedDescription)"
            return
        }

        layout = clearedLayout
        activeStep = .calibrateBaseline
        discardMeasurementResults()

        // Profiles describe past measurements. Only the per-display layout
        // supplies B₀ for the next session, regardless of the connected output.
        errorMessage = nil
        statusMessage = "\(activeDisplayName) \(activeDisplayRefreshHz)Hz의 기준 눈금(B₀)만 초기화했습니다. 1단계에서 쉬운 곡으로 빠르게/늦게 쳐서 새로 맞춰 주세요."
    }

    @discardableResult
    private func upsertCurrentReportRound(
        errorMs: Double,
        suggestedTiming: Int,
        converged: Bool,
        fromReport report: SyncAnalysisReport
    ) -> AutoCenterRoundRecord? {
        guard canUseAutoCenterReport(report) else { return nil }
        let reportEnv = lastReportEnvironment ?? currentEnvironmentSnapshot
        if let existingRoundsEnv = roundsEnvironment, existingRoundsEnv.environmentKey != reportEnv.environmentKey {
            autoCenterRounds.removeAll()
            currentReportSavedRoundID = nil
        }
        roundsEnvironment = reportEnv
        if let existingID = currentReportSavedRoundID,
           let idx = autoCenterRounds.firstIndex(where: { $0.id == existingID }) {
            let existing = autoCenterRounds[idx]
            let updated = AutoCenterRoundRecord(
                id: existing.id,
                roundNumber: existing.roundNumber,
                playedTiming: reportPlayedTiming,
                errorMs: errorMs,
                matchedNotes: report.matchedNotes,
                suggestedTiming: suggestedTiming,
                converged: converged,
                normalizedZeroErrorsMs: normalizedZeroErrors(from: report),
                isBaselineUnverified: report.isBaselineUnverifiedWarning,
                isBaselineEnvMismatch: report.isBaselineEnvMismatchWarning
            )
            autoCenterRounds[idx] = updated
            return updated
        }
        let round = AutoCenterRoundRecord(
            roundNumber: nextRoundNumber,
            playedTiming: reportPlayedTiming,
            errorMs: errorMs,
            matchedNotes: report.matchedNotes,
            suggestedTiming: suggestedTiming,
            converged: converged,
            normalizedZeroErrorsMs: normalizedZeroErrors(from: report),
            isBaselineUnverified: report.isBaselineUnverifiedWarning,
            isBaselineEnvMismatch: report.isBaselineEnvMismatchWarning
        )
        autoCenterRounds.append(round)
        currentReportSavedRoundID = round.id
        return round
    }

    func applyAutoCenterAdjustment(newTiming: Int, errorMs: Double, fromReport report: SyncAnalysisReport) {
        guard let round = upsertCurrentReportRound(
            errorMs: errorMs,
            suggestedTiming: newTiming,
            converged: abs(errorMs) <= 1.0,
            fromReport: report
        ) else { return }
        lastSavedConvergedRoundNumber = nil
        currentReportSavedRoundID = nil
        lastSavedDirectTiming = nil
        currentInGameTiming = newTiming
        reportPlayedTiming = newTiming
        lastReport = nil
        errorMessage = nil
        let sign = newTiming > 0 ? "+\(newTiming)" : "\(newTiming)"
        statusMessage = "게임 설정을 \(sign)으로 바꾼 것을 반영했습니다. 이제 '자동 중점 \(round.roundNumber + 1)라운드 시작'을 누르고 편하게 1곡 치세요!"
    }

    func addAutoCenterSampleKeepingTiming(errorMs: Double, suggestedTiming: Int, fromReport report: SyncAnalysisReport) {
        guard let round = upsertCurrentReportRound(
            errorMs: errorMs,
            suggestedTiming: suggestedTiming,
            converged: abs(errorMs) <= 1.0,
            fromReport: report
        ) else { return }
        lastSavedConvergedRoundNumber = nil
        currentReportSavedRoundID = nil
        lastSavedDirectTiming = nil
        currentInGameTiming = reportPlayedTiming
        lastReport = nil
        errorMessage = nil
        let sign = reportPlayedTiming > 0 ? "+\(reportPlayedTiming)" : "\(reportPlayedTiming)"
        statusMessage = "\(round.roundNumber)R 표본(\(report.matchedNotes)노트)을 누적 기록에 추가했습니다. 판정(\(sign)) 그대로 다른 곡을 1~2곡 더 측정하면 통합 영점이 자동 계산됩니다."
    }

    func recordFinalAutoCenterConvergence(timing: Int, errorMs: Double, fromReport report: SyncAnalysisReport) {
        guard saveCurrentDeviceProfile(timing: timing, fromReport: report, clearReportOnSuccess: false) else {
            return
        }
        guard let round = upsertCurrentReportRound(
            errorMs: errorMs,
            suggestedTiming: timing,
            converged: true,
            fromReport: report
        ) else { return }
        lastSavedConvergedRoundNumber = round.roundNumber
    }

    func removeAutoCenterRound(id: UUID) {
        guard !isBusyMeasuring else { return }
        if id == currentReportSavedRoundID {
            currentReportSavedRoundID = nil
            lastSavedConvergedRoundNumber = nil
        } else if let removed = autoCenterRounds.first(where: { $0.id == id }),
                  removed.roundNumber == lastSavedConvergedRoundNumber {
            lastSavedConvergedRoundNumber = nil
        }
        autoCenterRounds.removeAll { $0.id == id }
    }

    private func canUseAutoCenterReport(_ report: SyncAnalysisReport) -> Bool {
        guard hasLockedZeroBaseline, lastReportEnvironment?.environmentKey == currentEnvironmentSnapshot.environmentKey else {
            errorMessage = "측정 환경이 변경되었습니다. 현재 출력과 화면에서 다시 측정해 주세요."
            return false
        }
        guard report.isEligibleForAutoCenter else {
            errorMessage = (report.captureQualityIssue?.explanation ?? "측정 품질이 충분하지 않습니다.") + " 이번 라운드를 제외했습니다. 다시 측정해 주세요."
            return false
        }
        return true
    }

    func savePooledAutoCenterTiming(_ summary: PooledTimingSummary) {
        guard confirmCurrentOutput() else { return }
        guard summary == pooledAutoCenterSummary, hasLockedZeroBaseline,
              roundsEnvironment?.environmentKey == currentEnvironmentSnapshot.environmentKey else {
            errorMessage = "표본 기록이 변경되었습니다. 통합 영점을 다시 확인해 주세요."
            return
        }
        let targetEnv = roundsEnvironment ?? currentEnvironmentSnapshot
        let existing = existingProfile(for: targetEnv)
        let savedLatencyMs: Double
        if targetEnv.isAudioLatencyKnown {
            savedLatencyMs = targetEnv.effectiveAudioLatencyMs
        } else if let prev = existing?.measuredAudioLatencyMs {
            savedLatencyMs = prev
        } else {
            errorMessage = "현재 오디오 출력 장치를 감지할 수 없어 프로필을 저장할 수 없습니다. 오디오 연결을 확인한 뒤 다시 시도해 주세요."
            return
        }
        let biasAtZero = layout.calibratedCaptureZeroBiasMs ?? existing?.captureZeroBiasMs ?? 0.0
        let residualMean = Double(summary.recommendedTiming) - summary.weightedOptimalTiming
        let baselineVerified = !hasUnverifiedPooledRounds
        let profile = DeviceSyncProfile(
            audioDeviceName: targetEnv.audioDeviceName,
            audioDeviceUID: targetEnv.audioDeviceUID,
            audioBackend: targetEnv.audioBackend.rawValue,
            latencyModelVersion: 2,
            displayName: targetEnv.displayName,
            displayRefreshHz: targetEnv.displayRefreshHz,
            displayUID: targetEnv.displayUID,
            measuredAudioLatencyMs: savedLatencyMs,
            judgmentTiming: summary.recommendedTiming,
            noteOutputTimingMs: 0,
            captureZeroBiasMs: biasAtZero,
            isBaselineVerified: baselineVerified,
            timingSource: .measured,
            lastMeasuredMeanMs: residualMean,
            lastMeasuredJitterMs: summary.robustJitterMs ?? lastReport?.robustJitterMs ?? existing?.lastMeasuredJitterMs,
            lastSampleCount: summary.totalMatchedNotes,
            updatedAt: Date()
        )
        do {
            profiles = try SyncProfileStore.upsertProfile(profile)
            if targetEnv.environmentKey == currentEnvironmentSnapshot.environmentKey {
                currentInGameTiming = summary.recommendedTiming
            }
            onProfilesChanged(profiles)
            onAudioTelemetryUpdated?(audioTelemetry)
            let sign = summary.recommendedTiming > 0 ? "+\(summary.recommendedTiming)" : "\(summary.recommendedTiming)"
            errorMessage = nil
            if baselineVerified {
                statusMessage = "누적 \(summary.roundCount)판(총 \(summary.totalMatchedNotes)노트) 통합 영점(\(sign))을 '\(targetEnv.audioDeviceName) + \(targetEnv.displayName) (\(targetEnv.displayRefreshHz)Hz)'에 저장했습니다. 인게임 F10 판정 타이밍도 \(sign)으로 맞춰 주세요!"
            } else {
                statusMessage = "누적 \(summary.roundCount)판(총 \(summary.totalMatchedNotes)노트) 임시 통합 영점(\(sign))을 저장했습니다. 미검증 기준 눈금(B₀) 표본이 포함되어 있어 1단계 재교정 후 확정을 권장합니다."
            }
        } catch {
            errorMessage = "통합 영점 저장 실패: \(error.localizedDescription)"
        }
    }

    func clearAutoCenterRounds() {
        guard !isBusyMeasuring else { return }
        discardMeasurementResults()
    }

    private func discardMeasurementResults() {
        autoCenterRounds.removeAll()
        roundsEnvironment = nil
        lastSavedConvergedRoundNumber = nil
        currentReportSavedRoundID = nil
        lastSavedDirectTiming = nil
        lastReport = nil
        lastReportEnvironment = nil
    }

    func startMeasurement() {
        guard !isBusyMeasuring && !isAutoDetecting else { return }
        guard layout.selectedDisplayKey == currentDisplayKey else {
            reconcileDisplay(previous: currentEnvironmentSnapshot)
            return
        }
        guard layout.hasConfirmedJudgmentLine else {
            isGearSetupExpanded = true
            prioritizeGearSetupFirst = true
            statusMessage = nil
            errorMessage = "노란 판정선 높이가 아직 확정되지 않았습니다. 곡 플레이 중(키 가이드가 사라진 뒤) '기어 + 판정선 자동 감지'를 다시 누르거나 아래 '노란 판정선 높이' 슬라이더를 맞춰 주세요."
            return
        }
        if activeStep == .autoCenter && !hasLockedZeroBaseline {
            errorMessage = "먼저 1단계에서 기준 눈금(B₀)을 1회 맞춰 주세요."
            activeStep = .calibrateBaseline
            return
        }
        cancelSnapshot()
        stopListeningForLaneKey()
        guard confirmCurrentOutput(forMeasurement: true) else { return }
        guard saveLayout() else { return }
        windowProbeToken &+= 1
        if layout.hasBeenConfigured {
            prioritizeGearSetupFirst = false
            isGearSetupExpanded = false
        }
        errorMessage = nil
        lastReport = nil
        lastReportEnvironment = nil
        lastSavedConvergedRoundNumber = nil
        currentReportSavedRoundID = nil
        lastSavedDirectTiming = nil
        let isBaseline = (activeStep == .calibrateBaseline)
        statusMessage = (isBaseline && !LiveSyncCalibrator.isVisionOCRWarmedUp)
            ? "1단계 OCR 엔진 초기화 중... (최초 1회, 준비 취소 가능)"
            : "DJMAX 게임 창과 캡처 스트림을 준비 중..."
        isPreparing = true
        isMeasuring = true
        activeMeasurementEnvironment = currentEnvironmentSnapshot
        measurementToken &+= 1
        let token = measurementToken

        let activeLayout = layout
        let onPhase: @Sendable (String) -> Void = { [weak self] phaseMsg in
            Task { @MainActor [weak self] in
                guard let self, self.measurementToken == token, self.isPreparing else { return }
                self.statusMessage = phaseMsg
            }
        }
        let onTel: @Sendable (LiveSyncTelemetry) -> Void = { [weak self] t in
            Task { @MainActor [weak self] in
                guard let self, self.measurementToken == token, self.isMeasuring else { return }
                self.telemetry = t
            }
        }
        let onErr: @Sendable (String) -> Void = { [weak self] msg in
            Task { @MainActor [weak self] in
                guard let self, self.measurementToken == token, self.isMeasuring else { return }
                self.measurementToken &+= 1
                self.activeCalibratorGeneration = nil
                self.isPreparing = false
                self.isMeasuring = false
                self.isStopping = false
                self.telemetry = nil
                self.activeMeasurementEnvironment = nil
                self.statusMessage = nil
                self.errorMessage = msg
            }
        }

        let onCtx: @MainActor @Sendable (String?, Int?, String?, Double) throws -> Void = { [weak self] dispName, dispHz, uid, aspect in
            guard let self, self.measurementToken == token else { throw CancellationError() }
            guard let name = dispName, let hz = dispHz else {
                throw LiveSyncError.captureFailed("게임이 표시되는 모니터를 확인하지 못했습니다.")
            }
            let previous = self.currentEnvironmentSnapshot
            self.detectedGameDisplayUID = uid
            self.detectedGameDisplayName = name
            self.detectedGameDisplayHz = hz
            self.lastCapturedWindowAspect = aspect
            if self.currentDisplayKey != activeLayout.selectedDisplayKey {
                self.observedWindowSize = nil
                self.reconcileDisplay(previous: previous)
                throw LiveSyncError.captureFailed("게임 창이 다른 모니터에서 감지되어 해당 화면의 눈금을 불러왔습니다. 설정을 확인하고 다시 시작해 주세요.")
            }
        }

        // A cancelled start or stop can still be awaiting ScreenCaptureKit.
        // Give each attempt its own tracker, event tap and capture buffers.
        let session = LiveSyncCalibrator()
        calibrator = session
        let priorCancel = pendingCancelTask
        Task { [weak self] in
            guard let self else { return }
            if let priorCancel {
                await priorCancel.value
            }
            guard self.measurementToken == token else { return }
            do {
                try await session.start(
                    layout: activeLayout,
                    enableVisionOCR: isBaseline,
                    onPreparationPhaseChanged: onPhase,
                    onGameWindowContext: onCtx,
                    onStreamError: onErr,
                    onTelemetry: onTel
                )
                guard self.measurementToken == token else {
                    await session.cancel()
                    return
                }
                self.activeCalibratorGeneration = session.currentSessionGeneration
                self.isPreparing = false
                if let ws = session.capturedWindowSize {
                    let previous = self.currentEnvironmentSnapshot
                    self.observedWindowSize = ws
                    self.reconcileDisplay(previous: previous)
                }
                self.activeMeasurementEnvironment = self.currentEnvironmentSnapshot
                self.statusMessage = isBaseline
                    ? "1단계 시작! 쉬운 곡(MX 10↓)에서 MAX 100%·90%가 섞이도록 살짝 빠르게 1판(FAST 20↑) + 늦게 1판(SLOW 20↑) 연속 쳐 주세요."
                    : (self.isLastRoundConverged
                        ? "추가 검증 라운드 시작! 인게임 FAST/SLOW를 끄고 평소 손 박자대로 1~3곡 치세요."
                        : "자동 중점 \(self.nextRoundNumber)라운드 시작! 인게임 FAST/SLOW를 끄고 평소 손 박자대로 1곡 편하게 치세요.")
                self.refreshPermissions()
            } catch {
                guard self.measurementToken == token, self.isMeasuring else { return }
                // Fully reset ALL measurement flags AND advance `measurementToken` so stale async callbacks
                // from a timed-out/failed start can NEVER collide with a subsequent retry.
                self.measurementToken &+= 1
                self.activeCalibratorGeneration = nil
                self.isPreparing = false
                self.isMeasuring = false
                self.isStopping = false
                self.telemetry = nil
                self.activeMeasurementEnvironment = nil
                self.refreshPermissions()
                self.errorMessage = error.localizedDescription
                self.statusMessage = nil
            }
        }
    }

    func cancelPreparingMeasurement() {
        guard isPreparing && !isStopping else { return }
        measurementToken &+= 1
        activeCalibratorGeneration = nil
        isPreparing = false
        isMeasuring = false
        isStopping = false
        telemetry = nil
        activeMeasurementEnvironment = nil
        errorMessage = nil
        statusMessage = "측정 준비를 취소했습니다."
        let prevCancel = pendingCancelTask
        let cal = calibrator
        pendingCancelTask = Task {
            await prevCancel?.value
            await cal.cancel()
        }
    }

    func stopAndAnalyze() {
        guard isMeasuring && !isPreparing && !isStopping else { return }
        isStopping = true
        let token = measurementToken
        let expectedCalGen = activeCalibratorGeneration
        statusMessage = "수집된 노트 도달 시각과 키 입력 타임스탬프를 분석 중..."
        let mode = activeStep
        let timing = currentInGameTiming
        let lockedB0: Double? = (mode == .autoCenter) ? layout.calibratedCaptureZeroBiasMs : nil
        let storedB0CI: Double? = (mode == .autoCenter) ? layout.calibratedCaptureZeroBiasCIHalfWidthMs : nil
        let storedB0Manual: Bool = (mode == .autoCenter) ? (layout.calibratedZeroBiasManualLock ?? false) : false
        let storedB0UnverifiedLegacy: Bool = (mode == .autoCenter)
            ? (layout.calibratedCaptureZeroBiasMs != nil && layout.calibratedCaptureZeroBiasCIHalfWidthMs == nil && !storedB0Manual)
            : false
        let storedB0EnvMismatch: Bool = (mode == .autoCenter) ? (baselineEnvironmentMismatchReason != nil) : false
        let frozenEnv = activeMeasurementEnvironment ?? currentEnvironmentSnapshot
        let session = calibrator

        Task { [weak self] in
            guard let self, self.measurementToken == token else { return }
            // Stop collecting keys and frames immediately, even if enumerating
            // windows takes time. Both results are required before saving.
            async let windowAtStop = LiveSyncCalibrator.probeGameWindowContext()
            let report = await session.stopAndAnalyze(
                mode: mode,
                currentInGameTiming: timing,
                fallbackZeroBiasAtTimingZeroMs: lockedB0,
                baselineCIHalfWidthMs: storedB0CI,
                baselineWasManualLock: storedB0Manual,
                baselineIsUnverifiedLegacy: storedB0UnverifiedLegacy,
                baselineEnvMismatch: storedB0EnvMismatch,
                expectedGeneration: expectedCalGen
            )
            let postCtx = await windowAtStop
            guard self.measurementToken == token else { return }
            self.activeCalibratorGeneration = nil
            self.isPreparing = false
            self.isMeasuring = false
            self.isStopping = false
            self.telemetry = nil
            self.activeMeasurementEnvironment = nil

            // Guard against mid-measurement audio device switch, CoreAudio HAL buffer re-negotiation (e.g. 64 -> 256),
            // or post-measurement audio probe failure so we NEVER save a measurement under stale latency!
            let postAudio = try? AudioOptimizer.probeDefaultOutputDevice()
            guard self.reconcileStoppedOutput(postAudio, frozen: frozenEnv) else { return }

            // Never stamp an earlier measurement with a newly detected screen or resolution.
            guard let context = postCtx, let name = context.displayName, let hz = context.displayRefreshHz else {
                self.statusMessage = nil
                self.errorMessage = "종료 시 게임 화면을 확인하지 못해 측정값을 저장하지 않았습니다. 게임 창을 열어 둔 채 다시 측정해 주세요."
                return
            }
            self.setGameWindowContext(name: name, hz: hz, uid: context.displayUID, size: context.windowSize)
            guard frozenEnv.calibrationSignature == self.currentEnvironmentSnapshot.calibrationSignature,
                  frozenEnv.displayKey == self.layout.selectedDisplayKey else {
                self.discardMeasurementResults()
                self.statusMessage = nil
                self.errorMessage = "측정 중 모니터·주사율 또는 창 크기가 변경되어 결과를 폐기했습니다. 게임 창을 고정하고 다시 측정해 주세요."
                return
            }

            self.currentReportSavedRoundID = nil
            self.lastSavedConvergedRoundNumber = nil
            self.lastSavedDirectTiming = nil
            self.reportPlayedTiming = timing
            self.lastReportEnvironment = frozenEnv
            self.lastReport = report

            if mode == .calibrateBaseline && report.isBaselineCalibrationReliable {
                guard self.saveMeasuredBaseline(report) else {
                    // Never show a green "locked" badge for a failed disk write.
                    self.lastReport = nil
                    self.lastReportEnvironment = nil
                    return
                }
                self.autoCenterRounds.removeAll()
                self.roundsEnvironment = nil
            }
            self.statusMessage = report.matchedNotes > 0
                ? "분석 완료! 총 \(report.matchedNotes)개 노트를 정밀 매칭했습니다."
                : nil
            if report.matchedNotes == 0 {
                self.errorMessage = report.diagnosisText
            }
        }
    }

    // HAL can report the new device here before the parent receives its notification.
    // Update the input field and its source before publishing the device back to the parent.
    func reconcileStoppedOutput(_ output: AudioDeviceTelemetry?, frozen: SessionEnvironmentSnapshot) -> Bool {
        let previous = currentEnvironmentSnapshot
        updateEnvironment(hardware: hardware, audioTelemetry: output, activeBufferFrames: activeBufferFrames,
                          activeTargetRefreshRate: activeTargetRefreshRate, activeAudioBackend: activeAudioBackend,
                          isGameSessionActive: isGameSessionActive)
        onAudioTelemetryUpdated?(output)
        let current = currentEnvironmentSnapshot
        let observedMs = output.map {
            SyncProfileStore.effectiveAudioLatencyMs(telemetry: $0, targetBufferFrames: activeBufferFrames,
                                                     audioBackend: activeAudioBackend, useObservedBuffer: true)
        }
        let changed = previous.environmentKey != current.environmentKey
            || frozen.environmentKey != current.environmentKey
            || frozen.audioDeviceName != current.audioDeviceName
            || (frozen.isAudioLatencyKnown && abs((observedMs ?? 0) - frozen.effectiveAudioLatencyMs) >= 0.5)
        guard changed else { return true }
        discardMeasurementResults()
        applyRecommendedTiming()
        statusMessage = nil
        errorMessage = output == nil
            ? "측정 종료 시 오디오 출력을 확인하지 못해 결과를 폐기했습니다. 연결 상태를 확인해 주세요."
            : "측정 도중 오디오 장치나 버퍼가 변경되어 결과를 폐기했습니다. 현재 출력의 판정값을 확인하고 다시 측정해 주세요."
        return false
    }

    /// The system output can change before the parent view receives its device
    /// notification. Never carry a selected timing into a different profile.
    private func confirmCurrentOutput(forMeasurement: Bool = false) -> Bool {
        guard let fresh = try? AudioOptimizer.probeDefaultOutputDevice() else {
            // A screen/input-only calibration can still run without an audio profile.
            if forMeasurement && audioTelemetry == nil { return true }
            errorMessage = "오디오 출력을 확인할 수 없습니다. 연결을 확인한 뒤 다시 시도해 주세요."
            return false
        }
        let previous = currentEnvironmentSnapshot
        updateEnvironment(hardware: hardware, audioTelemetry: fresh, activeBufferFrames: activeBufferFrames,
                          activeTargetRefreshRate: activeTargetRefreshRate, activeAudioBackend: activeAudioBackend,
                          isGameSessionActive: isGameSessionActive)
        onAudioTelemetryUpdated?(fresh)
        if previous.environmentKey != currentEnvironmentSnapshot.environmentKey {
            errorMessage = "오디오 출력 또는 지연이 바뀌었습니다. 새 장치의 판정값을 확인한 뒤 다시 시도해 주세요."
            return false
        }
        return true
    }

    func profileForSave(timing: Int, report: SyncAnalysisReport?, targetEnv: SessionEnvironmentSnapshot) -> DeviceSyncProfile {
        // Use the same v1/v2 latency comparison as the recommendation banner.
        // Re-saving a value must never attach a new calibration to old samples.
        let previous: DeviceSyncProfile?
        if report == nil, case .exactSaved(let saved) = currentRecommendation,
           saved.judgmentTiming == timing {
            previous = saved
        } else {
            previous = nil
        }
        let baselineVerified: Bool?
        let source: DeviceSyncProfile.TimingSource?
        let mean: Double?
        if let report {
            source = .measured
            baselineVerified = !report.isBaselineUnverifiedWarning
                && !report.isBaselineEnvMismatchWarning && isCurrentBaselineVerified
            let shift = report.zeroBiasLockedFromLabels ? 0.0 : Double(reportPlayedTiming - report.currentInGameTiming)
            mean = report.effectiveMeanErrorMs + shift
        } else if let previous {
            source = previous.timingSource
            baselineVerified = previous.isBaselineVerified
            mean = previous.lastMeasuredMeanMs
        } else {
            source = selectedConversion ? .converted : .manual
            baselineVerified = hasLockedZeroBaseline ? isCurrentBaselineVerified : nil
            mean = nil
        }

        let previousLatency = previous.flatMap { $0.latencyModelVersion == 2 ? $0.measuredAudioLatencyMs : nil }
        return DeviceSyncProfile(
            audioDeviceName: targetEnv.audioDeviceName,
            audioDeviceUID: targetEnv.audioDeviceUID,
            audioBackend: targetEnv.audioBackend.rawValue,
            latencyModelVersion: 2,
            displayName: targetEnv.displayName,
            displayRefreshHz: targetEnv.displayRefreshHz,
            displayUID: targetEnv.displayUID,
            measuredAudioLatencyMs: previousLatency ?? targetEnv.effectiveAudioLatencyMs,
            judgmentTiming: timing,
            noteOutputTimingMs: previous?.noteOutputTimingMs ?? 0,
            captureZeroBiasMs: report?.captureZeroBiasAtTimingZeroMs ?? previous?.captureZeroBiasMs
                ?? layout.calibratedCaptureZeroBiasMs ?? 0,
            isBaselineVerified: baselineVerified,
            timingSource: source,
            lastMeasuredMeanMs: mean,
            lastMeasuredJitterMs: report?.robustJitterMs ?? previous?.lastMeasuredJitterMs,
            lastSampleCount: report?.matchedNotes ?? previous?.lastSampleCount,
            updatedAt: Date()
        )
    }

    @discardableResult
    func saveCurrentDeviceProfile(
        timing: Int,
        fromReport report: SyncAnalysisReport? = nil,
        clearReportOnSuccess: Bool = false
    ) -> Bool {
        guard layout.selectedDisplayKey == currentDisplayKey else { return false }
        guard confirmCurrentOutput() else { return false }
        if let report, !canUseAutoCenterReport(report) { return false }
        if report == nil, timing != currentInGameTiming { return false }
        let targetEnv = (report != nil ? lastReportEnvironment : nil) ?? currentEnvironmentSnapshot
        guard targetEnv.isAudioLatencyKnown else {
            errorMessage = "현재 오디오 출력 장치를 감지할 수 없어 프로필을 저장할 수 없습니다. 오디오 연결을 확인한 뒤 다시 시도해 주세요."
            return false
        }
        let profile = profileForSave(timing: timing, report: report, targetEnv: targetEnv)
        do {
            profiles = try SyncProfileStore.upsertProfile(profile)
            if targetEnv.environmentKey == currentEnvironmentSnapshot.environmentKey {
                currentInGameTiming = timing
            }
            onProfilesChanged(profiles)
            onAudioTelemetryUpdated?(audioTelemetry)
            if clearReportOnSuccess {
                lastReport = nil
                lastReportEnvironment = nil
                currentReportSavedRoundID = nil
            }
            let sign = timing > 0 ? "+\(timing)" : "\(timing)"
            errorMessage = nil
            let verifiedSuffix = (profile.isBaselineVerified == false) ? " (미검증 B₀ · 1단계 재교정 권장)" : ""
            if report != nil && timing != reportPlayedTiming {
                statusMessage = "'\(targetEnv.audioDeviceName) + \(targetEnv.displayName) (\(targetEnv.displayRefreshHz)Hz)' 영점(\(sign))을 저장했습니다\(verifiedSuffix). 인게임 F10 판정 타이밍도 \(sign)으로 바꿔 주세요!"
            } else {
                statusMessage = "'\(targetEnv.audioDeviceName) + \(targetEnv.displayName) (\(targetEnv.displayRefreshHz)Hz)' 영점(\(sign))을 저장했습니다\(verifiedSuffix)."
            }
            return true
        } catch {
            errorMessage = "프로필 저장 실패: \(error.localizedDescription)"
            return false
        }
    }

    func deleteProfile(_ profile: DeviceSyncProfile) {
        guard !isBusyMeasuring else { return }
        do {
            profiles = try SyncProfileStore.deleteProfile(profile)
        } catch {
            errorMessage = "프로필을 삭제하지 못했습니다. \(error.localizedDescription)"
            return
        }
        onProfilesChanged(profiles)
    }

    func cleanupBeforeDismiss() {
        windowProbeToken &+= 1
        cancelSnapshot()
        stopListeningForLaneKey()
        if isBusyMeasuring {
            measurementToken &+= 1
            let capturedGen = activeCalibratorGeneration
            activeCalibratorGeneration = nil
            isPreparing = false
            isMeasuring = false
            isStopping = false
            telemetry = nil
            activeMeasurementEnvironment = nil
            let prevCancel = pendingCancelTask
            let cal = calibrator
            pendingCancelTask = Task {
                await prevCancel?.value
                await cal.cancel(expectedGeneration: capturedGen)
            }
        }
    }
}

struct SyncCalibratorView: View {
    private struct EnvSyncKey: Equatable {
        let displayName: String
        let displayHz: Int
        let displayUID: String?
        let audioDeviceName: String?
        let audioDeviceUID: String?
        let audioLatencyMs: Double?
        let observedBufferFrameSize: UInt32?
        let streamLatencyFrames: UInt32?
        let bufferFrames: UInt32
        let targetRefreshRate: Int
        let audioBackend: AudioBackendMode
        let isGameSessionActive: Bool
    }

    @StateObject private var vm: SyncCalibratorViewModel
    @State private var confirmingTemporaryBaseline = false
    let hardware: HardwareProfile
    let audioTelemetry: AudioDeviceTelemetry?
    let activeBufferFrames: UInt32
    let activeTargetRefreshRate: Int
    let activeAudioBackend: AudioBackendMode
    let isGameSessionActive: Bool
    let onClose: () -> Void

    init(
        hardware: HardwareProfile,
        audioTelemetry: AudioDeviceTelemetry?,
        activeBufferFrames: UInt32,
        activeTargetRefreshRate: Int = 0,
        activeAudioBackend: AudioBackendMode = .macCoreASIO,
        isGameSessionActive: Bool = false,
        onProfilesChanged: @escaping ([DeviceSyncProfile]) -> Void,
        onAudioTelemetryUpdated: ((AudioDeviceTelemetry?) -> Void)? = nil,
        onClose: @escaping () -> Void
    ) {
        self.hardware = hardware
        self.audioTelemetry = audioTelemetry
        self.activeBufferFrames = activeBufferFrames
        self.activeTargetRefreshRate = activeTargetRefreshRate
        self.activeAudioBackend = activeAudioBackend
        self.isGameSessionActive = isGameSessionActive
        self.onClose = onClose
        _vm = StateObject(wrappedValue: SyncCalibratorViewModel(
            hardware: hardware,
            audioTelemetry: audioTelemetry,
            activeBufferFrames: activeBufferFrames,
            activeTargetRefreshRate: activeTargetRefreshRate,
            activeAudioBackend: activeAudioBackend,
            isGameSessionActive: isGameSessionActive,
            onAudioTelemetryUpdated: onAudioTelemetryUpdated,
            onProfilesChanged: onProfilesChanged
        ))
    }

    private var envSyncKey: EnvSyncKey {
        EnvSyncKey(
            displayName: hardware.displayName,
            displayHz: hardware.displayMaxRefreshHz,
            displayUID: hardware.displayUID,
            audioDeviceName: audioTelemetry?.deviceName,
            audioDeviceUID: audioTelemetry?.deviceUID,
            audioLatencyMs: audioTelemetry?.totalEstimatedLatencyMs,
            observedBufferFrameSize: audioTelemetry?.bufferFrameSize,
            streamLatencyFrames: audioTelemetry?.streamLatencyFrames,
            bufferFrames: activeBufferFrames,
            targetRefreshRate: activeTargetRefreshRate,
            audioBackend: activeAudioBackend,
            isGameSessionActive: isGameSessionActive
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label("정밀 영점 조절 · 장치별 싱크 프로필", systemImage: "metronome.fill")
                        .font(.title3.bold())
                    Text("화면의 노트 도달 시각과 키 입력 시각(ms)을 비교해 최적의 인게임 판정 숫자를 찾아 드립니다 (오버레이 없음 · Direct 유지)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    vm.showGuidePopover.toggle()
                } label: {
                    Label("사용 가이드", systemImage: "questionmark.circle")
                }
                .help("처음 사용하는 분을 위한 3단계 영점 측정 요약 가이드를 엽니다.")
                .popover(isPresented: $vm.showGuidePopover, arrowEdge: .bottom) {
                    syncCalibratorGuidePopover
                }
                Button("닫기") {
                    vm.cleanupBeforeDismiss()
                    onClose()
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        deviceProfileSection(scroll: scroll)
                        VStack(alignment: .leading, spacing: 18) {
                            if vm.hasAllRequiredPermissions {
                                if vm.prioritizeGearSetupFirst {
                                    gearSetupSection
                                }
                                liveMeasurementSection
                                if let report = vm.lastReport {
                                    analysisReportSection(report)
                                }
                                if !vm.prioritizeGearSetupFirst {
                                    gearSetupSection
                                }
                            } else {
                                permissionGateSection
                            }
                        }
                        .id("measurement")
                    }
                    .padding(20)
                }
            }
        }
        .frame(width: 820, height: 700)
        .task {
            vm.probeRunningGameWindowContext()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            vm.refreshPermissions()
            vm.probeRunningGameWindowContext()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            vm.screenConfigurationChanged()
        }
        .onChange(of: envSyncKey) { _, _ in
            vm.updateEnvironment(
                hardware: hardware,
                audioTelemetry: audioTelemetry,
                activeBufferFrames: activeBufferFrames,
                activeTargetRefreshRate: activeTargetRefreshRate,
                activeAudioBackend: activeAudioBackend,
                isGameSessionActive: isGameSessionActive
            )
        }
        .onDisappear {
            vm.cleanupBeforeDismiss()
        }
    }

    // MARK: - 0. First-Time User Quick Guide Popover

    private var syncCalibratorGuidePopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("영점 조절 3단계 가이드", systemImage: "book.pages")
                    .font(.headline)
                Spacer()
                Button("닫기") {
                    vm.showGuidePopover = false
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }

            Text("모니터·주사율별로 판정선을 확인하고 1단계를 마치면, 같은 화면에서는 바로 2단계로 시작할 수 있습니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                guideStepCard(
                    badge: "준비",
                    badgeColor: .secondary,
                    title: "기어 · 판정선 · 레인 키 맞추기",
                    detail: "기어와 판정선 인식을 위해 ‘포커스 아웃 시 자동 PAUSE’와 Custom HUD의 ‘키 가이드’를 OFF로 권장합니다. 곡 플레이 중 [스냅샷 가져오기] → [자동 감지]를 누르고 키 배열을 확인하세요."
                )
                guideStepCard(
                    badge: "1단계",
                    badgeColor: .orange,
                    title: "모니터·주사율별 기준 눈금(B₀) 교정",
                    detail: "FAST/SLOW ON · 쉬운 곡(MX 10↓)에서 MAX 100%·90%가 섞이도록 살짝 빠르게 1판 + 늦게 1판 연속 플레이. 처음(0)이면 1단계만 음소거 후 노란선 위·아래를 보고 치세요."
                )
                guideStepCard(
                    badge: "2단계",
                    badgeColor: .accentColor,
                    title: "자동 중점으로 내 영점 확정 (실전)",
                    detail: "인게임 FAST/SLOW를 끄고(OFF 권장), 주력곡 1~3곡을 평소대로 치세요. ±5ms 이내면 바로 저장하거나 [표본 추가] 후 통합 영점으로 확정합니다."
                )
            }

            Divider()

            VStack(alignment: .leading, spacing: 5) {
                Text("꼭 알아두세요")
                    .font(.caption.bold())
                Label("런처 숫자를 바꿔도 게임 설정은 자동 변경되지 않습니다. 찾은 숫자를 인게임 F10 > 판정 타이밍 조절에 직접 입력해 주세요.", systemImage: "slider.horizontal.3")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Label("FADE IN 이펙터는 반드시 꺼 주세요. 노트가 가려지면 정확한 추적이 어렵습니다.", systemImage: "eye.slash")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Label("새 오디오 출력에서는 기존 값과 지연 환산값 중 선택할 수 있습니다. F10 판정과 맞춘 뒤 2단계로 확인하세요.", systemImage: "headphones")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(width: 420)
    }

    private func guideStepCard(badge: String, badgeColor: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(badge)
                .font(.caption2.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(badgeColor)
                .clipShape(Capsule())
                .frame(width: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - 1. Device Sync Profile & 1ms Auto-Conversion

    private func outputChoiceSection(_ choices: AudioTimingChoices, scroll: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("이 출력에 저장된 판정값이 없습니다. \(choices.source) 기준으로 시작값을 선택하세요.")
                .font(.caption.weight(.semibold))
            HStack {
                Button("기존 값 \(formatSigned(choices.original))") {
                    vm.currentInGameTiming = choices.original
                }
                Button("오디오 환산값 \(formatSigned(choices.converted))") {
                    vm.chooseConvertedTiming()
                }
                Button("직접 측정으로 이동") {
                    withAnimation { scroll.scrollTo("measurement", anchor: .top) }
                }
            }
            .controlSize(.small)
            .disabled(vm.isBusyMeasuring)
            if choices.isProvisional {
                Text("다른 화면이나 미검증·환산 기록을 기준으로 한 임시 값입니다. 직접 측정을 권장합니다.")
                    .font(.caption).foregroundStyle(.orange)
            }
            Text("선택한 값은 위 입력란에만 반영됩니다. 인게임 F10 판정과 맞춘 뒤 ‘현재 값 저장’을 눌러 주세요.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func deviceProfileSection(scroll: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("현재 연결된 장치 · 영점 선택", systemImage: "headphones")
                    .font(.headline)
                Spacer()
                let bufferPillText: String = {
                    guard let audio = vm.audioTelemetry else { return "오디오 지연 감지 불가" }
                    if vm.useObservedAudioBuffer && audio.bufferFrameSize >= 16 && audio.bufferFrameSize != vm.activeBufferFrames {
                        return String(
                            format: "실효 오디오 지연 %.1fms (요청 %d / 실제 %d Samples)",
                            vm.currentEffectiveAudioLatencyMs,
                            vm.activeBufferFrames,
                            audio.bufferFrameSize
                        )
                    }
                    return String(format: "실효 오디오 지연 %.1fms (@ %d Samples)", vm.currentEffectiveAudioLatencyMs, vm.activeBufferFrames)
                }()
                Text(bufferPillText)
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((vm.observedBufferDivergesFromRequested ? Color.orange : Color.accentColor).opacity(0.14))
                    .clipShape(Capsule())
                    .help("현재 오디오 장치의 하드웨어 지연 + ASIO 버퍼(Samples) 합계입니다. 장치가 요청과 다른 버퍼를 강제하면 실제 적용값을 함께 표시합니다.")
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("\(vm.currentAudioDeviceName) + \(vm.activeDisplayLabel) (\(vm.activeDisplayRefreshHz)Hz)")
                            .font(.subheadline.weight(.semibold))
                        if let gameDisp = vm.detectedGameDisplayName, gameDisp != vm.hardware.displayName || vm.activeDisplayUID != vm.hardware.displayUID {
                            Text("게임 창 기준")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.14))
                                .clipShape(Capsule())
                        }
                    }
                    Text(vm.outputChoices?.summary ?? vm.currentRecommendation.summaryBadgeText)
                        .font(.caption)
                        .foregroundStyle(recommendationColor)
                }
                Spacer()
                HStack(spacing: 8) {
                    Text("현재 인게임 판정:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Stepper(value: $vm.currentInGameTiming, in: -100...100) {
                        Text(formatSigned(vm.currentInGameTiming))
                            .font(.callout.monospacedDigit().bold())
                            .frame(width: 44, alignment: .trailing)
                    }
                    .disabled(vm.isBusyMeasuring)
                    .help("인게임 F10 '판정 타이밍 조절'과 똑같이 맞추세요. 런처에서 숫자를 바꿔도 게임 설정은 자동 변경되지 않습니다.")
                    Button("현재 값 저장") {
                        vm.saveCurrentDeviceProfile(timing: vm.currentInGameTiming)
                    }
                    .controlSize(.small)
                    .disabled(vm.isBusyMeasuring)
                    .help("현재 오디오와 모니터 조합의 판정값만 저장합니다. 기준 눈금(B₀)은 바뀌지 않습니다.")
                }
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))

            if let choices = vm.outputChoices {
                outputChoiceSection(choices, scroll: scroll)
            }
            if !vm.hasAllRequiredPermissions, let error = vm.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }

            if !vm.profiles.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("저장된 장치별 영점 프로필 (\(vm.profiles.count)개)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(vm.profiles) { p in
                        HStack(spacing: 10) {
                            Text("\(p.audioDeviceName) + \(MonitorIdentity.label(name: p.displayName, uid: p.displayUID)) (\(p.displayRefreshHz)Hz)")
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                            Text(String(format: "오디오 %.1fms", p.measuredAudioLatencyMs))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if let jitter = p.lastMeasuredJitterMs {
                                Text(String(format: "흔들림 ±%.1fms", jitter))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Text(p.timingSource == .converted ? "환산 판정 \(formatSigned(p.judgmentTiming))" : p.isBaselineVerified == false ? "임시 판정 \(formatSigned(p.judgmentTiming))" : "판정 \(formatSigned(p.judgmentTiming))")
                                .font(.caption.monospacedDigit().bold())
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background((p.isProvisionalTiming ? Color.orange : Color.green).opacity(0.16))
                                .clipShape(Capsule())
                            Button {
                                vm.deleteProfile(p)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .disabled(vm.isBusyMeasuring)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
    }

    private var recommendationColor: Color {
        switch vm.currentRecommendation {
        case .exactSaved(let p): return p.isProvisionalTiming ? .orange : .green
        case .convertedFromReference(_, _, _, _, let displayMatched):
            return displayMatched ? .accentColor : .orange
        case .uncalibrated: return .orange
        }
    }

    // MARK: - 1.5. Permission Setup Gate (Shown until both permissions are granted)

    private var permissionGateSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lock.shield.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text("정밀 영점 측정을 사용하려면 macOS 권한 2개를 먼저 허용해 주세요")
                        .font(.headline)
                    Text("두 권한이 모두 허용되면 '게임 화면 스냅샷 가져오기', '기어 설정', '실전 1곡 정밀 측정' 메뉴가 자동으로 열립니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(spacing: 10) {
                permissionGateRow(
                    step: "1",
                    title: "화면 기록 (Screen Recording)",
                    detail: "DJMAX RESPECT V 창에서 내려오는 노트 위치와 FAST/SLOW 판정 글자만 읽습니다.",
                    granted: vm.hasScreenPermission
                ) {
                    LiveSyncCalibrator.requestScreenRecordingPermission()
                    LiveSyncCalibrator.openScreenRecordingSettings()
                }

                permissionGateRow(
                    step: "2",
                    title: "입력 모니터링 (Input Monitoring)",
                    detail: "게임이 활성화된 동안 레인 키를 누른 시각(ms)만 측정합니다. 기록은 외부로 전송되지 않습니다.",
                    granted: vm.hasInputPermission
                ) {
                    LiveSyncCalibrator.requestInputMonitoringPermission()
                    LiveSyncCalibrator.openInputMonitoringSettings()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Label("macOS 정책상 스위치를 켠 뒤 DJMAX Launcher를 한 번 껐다가 다시 열어야 권한이 적용됩니다.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        vm.refreshPermissions()
                    } label: {
                        Label("권한 다시 확인", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                Text("팁: 앱 업데이트 후 스위치가 이미 켜져 있는데도 '허용 필요'로 뜨면, 시스템 설정 목록에서 DJMAX Launcher를 '-' 버튼으로 삭제한 뒤 '+'로 다시 추가해 주세요.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.orange.opacity(0.45), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func permissionGateRow(
        step: String,
        title: String,
        detail: String,
        granted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill((granted ? Color.green : Color.orange).opacity(0.18))
                    .frame(width: 28, height: 28)
                if granted {
                    Image(systemName: "checkmark")
                        .font(.caption.bold())
                        .foregroundStyle(.green)
                } else {
                    Text(step)
                        .font(.caption.bold())
                        .foregroundStyle(.orange)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(granted ? "허용됨" : "허용 필요")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(granted ? .green : .orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background((granted ? Color.green : Color.orange).opacity(0.14))
                        .clipShape(Capsule())
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !granted {
                Button("권한 설정 열기", action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - 2. Live Precision Measurement Controls

    private var liveMeasurementSection: some View {
        let isBaselineStep = (vm.activeStep == .calibrateBaseline)
        let targetBoundarySamples = 20

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("정밀 영점 조절", systemImage: "waveform.path.ecg")
                    .font(.headline)
                Spacer()
                HStack(spacing: 6) {
                    Text("판정 모드:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("", selection: Binding(
                        get: { vm.layout.activeJudgmentWindow },
                        set: { vm.setJudgmentWindow($0) }
                    )) {
                        ForEach(SyncJudgmentWindow.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(width: 118)
                    .disabled(vm.isBusyMeasuring)
                    .help("인게임에서 플레이하는 판정 난이도(프리스타일 기본 = 노멀)에 맞추세요. 1단계 교정 경계와 예상 정확도(RATE) 계산에 사용됩니다.")
                }

                HStack(spacing: 6) {
                    Text("현재 인게임 판정:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Stepper(value: $vm.currentInGameTiming, in: -100...100) {
                        Text(formatSigned(vm.currentInGameTiming))
                            .font(.callout.monospacedDigit().bold())
                            .frame(width: 44, alignment: .trailing)
                    }
                    .disabled(vm.isBusyMeasuring)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .help("인게임 F10 '판정 타이밍 조절'과 똑같이 맞추세요. 런처에서 숫자를 바꿔도 게임 안 설정은 자동 변경되지 않습니다.")

                permissionPill("화면 기록", granted: vm.hasScreenPermission) {
                    LiveSyncCalibrator.requestScreenRecordingPermission()
                    LiveSyncCalibrator.openScreenRecordingSettings()
                }
                permissionPill("입력 모니터링", granted: vm.hasInputPermission) {
                    LiveSyncCalibrator.requestInputMonitoringPermission()
                    LiveSyncCalibrator.openInputMonitoringSettings()
                }
                Button {
                    vm.refreshPermissions()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("권한 상태를 다시 확인합니다")
            }

            // 2-Step Mode Selector Bar
            HStack(spacing: 8) {
                stepSelectorButton(
                    stepNumber: "1단계",
                    title: "기준 눈금(B₀) 1회 교정",
                    badgeText: vm.hasLockedZeroBaseline
                        ? String(format: "고정됨 (%+.1fms)", vm.layout.calibratedCaptureZeroBiasMs ?? 0)
                        : "먼저 필요",
                    badgeColor: vm.hasLockedZeroBaseline ? .green : .orange,
                    isSelected: isBaselineStep,
                    isDisabled: vm.isBusyMeasuring
                ) {
                    vm.selectStep(.calibrateBaseline)
                }
                .help("모니터와 주사율별로 기준 눈금과 판정선 높이를 따로 저장합니다. 게임이 표시되는 화면에 맞춰 기존 눈금을 불러옵니다.")

                Image(systemName: "chevron.right")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)

                stepSelectorButton(
                    stepNumber: "2단계",
                    title: "자동 중점 (오토 저지)",
                    badgeText: vm.hasLockedZeroBaseline ? "FAST/SLOW OFF 권장" : "1단계 후 활성",
                    badgeColor: vm.hasLockedZeroBaseline ? Color.accentColor : .secondary,
                    isSelected: !isBaselineStep,
                    isDisabled: vm.isBusyMeasuring || !vm.hasLockedZeroBaseline
                ) {
                    vm.selectStep(.autoCenter)
                }
                .help("고정된 기준 눈금(B₀)으로 평소 박자대로 쳐서 최적 판정값을 찾습니다. 눈의 무의식 보정을 막기 위해 인게임 FAST/SLOW를 끄는 걸 권장합니다.")

                Spacer()

                if vm.hasLockedZeroBaseline && !vm.isBusyMeasuring {
                    Button("이 화면 눈금 초기화") {
                        vm.clearZeroBaseline()
                    }
                    .buttonStyle(.link)
                    .font(.caption2)
                    .help("현재 모니터와 주사율의 기준 눈금만 지웁니다. 다른 화면의 기준 눈금과 저장된 판정 타이밍은 유지됩니다.")
                }
            }

            if !vm.isBusyMeasuring {
                Text("\(vm.activeDisplayLabel) · \(vm.activeDisplayRefreshHz)Hz  ·  " + (vm.hasLockedZeroBaseline
                    ? "이 화면에 저장된 기준 눈금을 사용합니다."
                    : "이 화면의 기준 눈금이 없습니다. 1단계 교정은 다른 화면의 눈금에 영향을 주지 않습니다."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if isBaselineStep, vm.audioTelemetry?.isBluetooth == true, !vm.isMeasuring {
                HStack(spacing: 8) {
                    Image(systemName: "earbuds")
                        .foregroundStyle(.orange)
                    Text("블루투스 지연 감지: 1단계는 음소거 후 눈으로 교정하거나 유선 이어폰·스피커 사용을 권장합니다.")
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(9)
                .background(Color.orange.opacity(0.11))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.orange.opacity(0.35), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            if !isBaselineStep, let mismatchWarning = vm.baselineEnvironmentMismatchReason, !vm.isMeasuring {
                HStack(spacing: 10) {
                    Image(systemName: "display.trianglebadge.exclamationmark")
                        .foregroundStyle(.orange)
                    Text(mismatchWarning)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("1단계로 이동") {
                        vm.selectStep(.calibrateBaseline)
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .disabled(vm.isBusyMeasuring)
                }
                .padding(10)
                .background(Color.orange.opacity(0.11))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.orange.opacity(0.35), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 12) {
                if !vm.isMeasuring {
                    Button {
                        vm.startMeasurement()
                    } label: {
                        Label(
                            isBaselineStep
                                ? "1단계: 기준 눈금 교정 시작"
                                : (vm.isLastRoundConverged
                                    ? "추가 검증 라운드 시작"
                                    : "자동 중점 \(vm.nextRoundNumber)라운드 시작"),
                            systemImage: "record.circle"
                        )
                        .font(.headline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isBaselineStep ? .orange : .accentColor)
                    .controlSize(.large)
                    .disabled(vm.isStopping || vm.isAutoDetecting)
                } else if vm.isPreparing {
                    HStack(spacing: 8) {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text(isBaselineStep && !LiveSyncCalibrator.isVisionOCRWarmedUp
                                ? "OCR 준비 중..."
                                : "캡처 준비 중...")
                                .font(.headline)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.secondary.opacity(0.16))
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                        Button("준비 취소") {
                            vm.cancelPreparingMeasurement()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }
                } else {
                    Button {
                        vm.stopAndAnalyze()
                    } label: {
                        Label(
                            vm.isStopping
                                ? "분석 중..."
                                : (isBaselineStep ? "교정 종료 및 눈금 저장" : "측정 종료 및 영점 계산"),
                            systemImage: "stop.circle.fill"
                        )
                        .font(.headline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.large)
                    .disabled(vm.isStopping)
                }

                VStack(alignment: .leading, spacing: 4) {
                    if let tel = vm.telemetry, vm.isMeasuring {
                        HStack(spacing: 12) {
                            Text(String(format: "⏱ %.0f초", tel.elapsedSec))
                            Text("노트 감지: \(tel.detectedArrivals)개")
                            Text("키 입력: \(tel.recordedKeyPresses)회")
                        }
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Color.accentColor)

                        if tel.detectedArrivals >= 20 && tel.recordedKeyPresses == 0 {
                            Label("노트는 감지되는데 키 입력이 0회입니다! 게임 창을 클릭했는지, 아래 '레인 키' 설정이 실제 키와 같은지 확인해 주세요.", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        if isBaselineStep {
                            let fOk = tel.observedFastLabels >= targetBoundarySamples
                            let sOk = tel.observedSlowLabels >= targetBoundarySamples
                            HStack(spacing: 12) {
                                boundarySampleProgress(
                                    label: "FAST 표본",
                                    count: tel.observedFastLabels,
                                    target: targetBoundarySamples,
                                    tint: fOk ? .green : .cyan
                                )
                                boundarySampleProgress(
                                    label: "SLOW 표본",
                                    count: tel.observedSlowLabels,
                                    target: targetBoundarySamples,
                                    tint: sOk ? .green : .orange
                                )
                            }
                            if fOk && sOk {
                                Text("양쪽 경계 표본이 충분히 모였습니다! 이제 '교정 종료 및 눈금 저장'을 누르세요.")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.green)
                            } else if fOk {
                                Text("FAST 충분! 다음 곡에서 노란선을 살짝 지난 뒤 눌러 SLOW를 채우세요.")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.orange)
                            } else if sOk {
                                Text("SLOW 충분! 다음 곡에서 노란선 직전에 눌러 FAST를 채우세요.")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.cyan)
                            } else {
                                Text("MAX 100%·90%(FAST/SLOW)가 섞이도록 살짝 빠르게 1판 + 늦게 1판 치세요.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text(verbatim: "고정된 기준 눈금(B₀)으로 측정 중입니다. 주력 난이도 곡을 1곡(빠른 확인) 또는 2~3곡 연속(평균) 친 뒤 종료를 누르세요.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if isBaselineStep {
                        Text(verbatim: "1. 인게임 FAST/SLOW 켜고(ON), 쉬운 곡(MX 10↓ · 사이드 트랙 없는 곡 권장)을 고르세요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(verbatim: "2. MAX 100%·90%(FAST/SLOW)가 섞일 정도로만 살짝 빠르게 1판 + 늦게 1판 연속 친 뒤 종료하세요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Label("처음(0)이면 1단계만 음소거 후 노란선 위(FAST)·아래(SLOW)를 보고 치세요. (기존 판정이 있으면 소리 ON)", systemImage: "speaker.slash")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(verbatim: "1. 인게임 FAST/SLOW를 끄고(OFF 권장), 손이 편한 주력 난이도(99%+ 나오는 곡)로 치세요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(verbatim: "2. 오차가 ±5ms 안쪽이면 바로 저장하거나, 판정 유지한 채 서로 다른 2~3곡을 표본에 추가해 통합 영점으로 확정하세요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(verbatim: "3. 초기 오차가 크면(5ms 초과) 게임 설정을 추천값으로 1회 바꾼 뒤 다시 1곡 확인하는 것을 권장합니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

            // Round Convergence Strip (visual sample cards with per-round removal & multi-song pooled summary)
            if !vm.autoCenterRounds.isEmpty && !isBaselineStep {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("측정 표본 기록 (\(vm.autoCenterRounds.count)판 · 중복/망한 판은 ×로 제외 가능)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("기록 초기화") {
                            vm.clearAutoCenterRounds()
                        }
                        .buttonStyle(.link)
                        .font(.caption2)
                        .disabled(vm.isBusyMeasuring)
                    }
                    let roundColumns = Array(repeating: GridItem(.flexible(minimum: 140), spacing: 8), count: 4)
                    LazyVGrid(columns: roundColumns, alignment: .leading, spacing: 8) {
                        ForEach(vm.autoCenterRounds) { round in
                            let isWithin5 = abs(round.errorMs) <= 5.0
                            ZStack(alignment: .topTrailing) {
                                VStack(spacing: 2) {
                                    HStack(spacing: 3) {
                                        Text("\(round.roundNumber)R · \(round.matchedNotes)노트")
                                            .font(.system(size: 9))
                                            .foregroundStyle(.secondary)
                                        if round.converged {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 9))
                                                .foregroundStyle(.green)
                                        }
                                    }
                                    Text(String(format: "적정 %+.1f", round.impliedOptimalTiming))
                                        .font(.callout.monospacedDigit().bold())
                                        .foregroundStyle(round.converged ? .green : (isWithin5 ? .primary : .orange))
                                    Text("설정 \(formatSigned(round.playedTiming)) · \(String(format: "%.1fms %@", abs(round.errorMs), round.errorMs < 0 ? "빠름" : "늦음"))")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(round.converged ? .green : (round.errorMs < 0 ? .cyan : .orange))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.leading, 10)
                                .padding(.trailing, 18)
                                .padding(.vertical, 7)

                                if !vm.isBusyMeasuring {
                                    Button {
                                        vm.removeAutoCenterRound(id: round.id)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary.opacity(0.75))
                                    }
                                    .buttonStyle(.plain)
                                    .padding(4)
                                    .help("이 라운드 표본을 기록 및 통합 평균에서 제외합니다")
                                }
                            }
                            .background(Color(nsColor: .textBackgroundColor))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(round.converged ? Color.green : Color.secondary.opacity(0.25), lineWidth: round.converged ? 1.5 : 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }

                    if let pooled = vm.pooledAutoCenterSummary {
                        let isUnverified = vm.hasUnverifiedPooledRounds
                        let hasEnoughSamples = !isUnverified && (pooled.totalMatchedNotes >= 2000 || pooled.roundCount >= 3)
                        let pooledTint: Color = isUnverified ? .orange : .green
                        HStack(spacing: 12) {
                            Image(systemName: isUnverified ? "exclamationmark.triangle.fill" : "sum")
                                .font(.callout.bold())
                                .foregroundStyle(pooledTint)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(isUnverified ? "누적 \(pooled.roundCount)판 임시 통합 영점:" : "누적 \(pooled.roundCount)판 통합 영점:")
                                        .font(.caption.weight(.semibold))
                                    Text(formatSigned(pooled.recommendedTiming))
                                        .font(.headline.monospacedDigit().bold())
                                        .foregroundStyle(pooledTint)
                                    Text(String(format: "(총 %d노트 · 가중 평균 %+.1f)", pooled.totalMatchedNotes, pooled.weightedOptimalTiming))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    if isUnverified {
                                        Text("미검증 B₀ 포함 · 1단계 재교정 권장")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.orange)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Color.orange.opacity(0.16))
                                            .clipShape(Capsule())
                                    } else if hasEnoughSamples {
                                        Text("충분한 표본 · 저장 권장")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.green)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Color.green.opacity(0.16))
                                            .clipShape(Capsule())
                                    }
                                }
                                Text(isUnverified
                                     ? String(
                                        format: "곡별 적정 범위 %+.1f ~ %+.1f (편차 %.1fms) — 같은 기준 눈금(B₀) 오차는 여러 판을 합쳐도 사라지지 않으므로 1단계 재교정을 권장합니다.",
                                        pooled.minImpliedTiming, pooled.maxImpliedTiming, pooled.spreadMs
                                     )
                                     : String(
                                        format: "곡별 적정 범위 %+.1f ~ %+.1f (편차 %.1fms) — 동일 곡을 여러 번 쳤다면 중복 카드를 ×로 뺀 뒤 저장하세요.",
                                        pooled.minImpliedTiming, pooled.maxImpliedTiming, pooled.spreadMs
                                     ))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }
                            Spacer()
                            HStack(spacing: 6) {
                                if isUnverified {
                                    Button("1단계 재교정") {
                                        vm.selectStep(.calibrateBaseline)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(vm.isBusyMeasuring)
                                }
                                Button {
                                    vm.savePooledAutoCenterTiming(pooled)
                                } label: {
                                    Label(
                                        isUnverified
                                            ? "임시 영점 \(formatSigned(pooled.recommendedTiming)) 저장"
                                            : "통합 영점 \(formatSigned(pooled.recommendedTiming)) 저장",
                                        systemImage: isUnverified ? "exclamationmark.circle" : "checkmark.seal.fill"
                                    )
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(pooledTint)
                                .controlSize(.small)
                                .disabled(vm.isBusyMeasuring)
                                .help(isUnverified
                                      ? "미검증 B₀ 상태의 임시 값으로 저장합니다. 1단계 재교정 후 다시 저장하면 확정 영점이 됩니다."
                                      : "누적된 여러 곡의 노트를 모두 합쳐 계산한 최종 영점을 현재 장치 프로필에 저장합니다.")
                            }
                        }
                        .padding(10)
                        .background(pooledTint.opacity(0.10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(pooledTint.opacity(0.35), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

            if let msg = vm.statusMessage {
                Label(msg, systemImage: "info.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let err = vm.errorMessage {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func stepSelectorButton(
        stepNumber: String,
        title: String,
        badgeText: String,
        badgeColor: Color,
        isSelected: Bool,
        isDisabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(stepNumber)
                    .font(.caption2.bold())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.2))
                    .foregroundStyle(isSelected ? .white : .primary)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                Text(title)
                    .font(.caption.weight(.semibold))
                Text(badgeText)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(badgeColor.opacity(0.14))
                    .clipShape(Capsule())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isSelected ? Color.accentColor.opacity(0.12) : Color(nsColor: .textBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.22), lineWidth: isSelected ? 1.5 : 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .opacity(isDisabled ? 0.55 : 1.0)
        .disabled(isDisabled)
    }

    private func boundarySampleProgress(label: String, count: Int, target: Int, tint: Color) -> some View {
        let ratio = min(1.0, Double(count) / Double(max(1, target)))
        return HStack(spacing: 6) {
            Text("\(label) \(count)/\(target)")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(tint)
            ProgressView(value: ratio)
                .tint(tint)
                .frame(width: 72)
            if count >= target {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.green)
            }
        }
    }

    private func permissionPill(_ title: String, granted: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                Text(granted ? "\(title) OK" : "\(title) 허용 필요")
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(granted ? .green : .orange)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background((granted ? Color.green : Color.orange).opacity(0.14))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 3. Precision Analysis Report

    @ViewBuilder
    private func baselineActions(_ report: SyncAnalysisReport) -> some View {
        if report.isBaselineCalibrationReliable {
            Button {
                vm.confirmSolvedBaselineAndProceed(fromReport: report)
            } label: {
                Label("2단계 자동 중점으로 이동", systemImage: "arrow.right.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .controlSize(.large)
        } else {
            let previous = vm.layout.calibratedCaptureZeroBiasMs
            let proposed = vm.proposedBaseline(for: report)
            let title = previous == nil ? "임시 B₀ 저장" : "임시 B₀로 교체"
            VStack(alignment: .trailing, spacing: 6) {
                if let previous {
                    Button(String(format: "기존 B₀(%+.1fms)로 2단계 진행", previous)) {
                        vm.selectStep(.autoCenter)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button(title) { confirmingTemporaryBaseline = true }
                    .tint(.orange)
                    .disabled(report.matchedNotes < 20 || !report.silentLaneIndices.isEmpty)
                    .alert("임시 기준 눈금을 저장할까요?", isPresented: $confirmingTemporaryBaseline) {
                        Button(title, role: .destructive) {
                            vm.confirmSolvedBaselineAndProceed(fromReport: report, allowTemporary: true)
                        }
                        Button("취소", role: .cancel) {}
                    } message: {
                        let change = previous.map { String(format: "기존 B₀ %+.1fms → ", $0) } ?? ""
                        let assumption = report.zeroBiasLockedFromLabels ? "" : "이번 플레이가 정확히 정중앙이었다고 가정합니다. "
                        Text(change + String(format: "임시 B₀ %+.1fms\n", proposed) + assumption + "2단계 결과도 임시로 표시됩니다. 안정된 환경에서 재측정을 권장합니다.")
                    }
            }
        }
    }

    private func analysisReportSection(_ r: SyncAnalysisReport) -> some View {
        // Single source of truth for live error, real DJMAX RATE recommendation, and margins across the ENTIRE card!
        let activeWindow = vm.effectiveJudgmentWindow(for: r)
        let timingCorrectionShift = r.zeroBiasLockedFromLabels
            ? 0.0
            : Double(vm.reportPlayedTiming - r.currentInGameTiming)
        let adjustedError = r.effectiveMeanErrorMs + timingCorrectionShift
        let liveRec = vm.liveRateRec ?? TimingRateRecommendation(
            recommendedTiming: max(-100, min(100, vm.reportPlayedTiming + Int((-adjustedError).rounded()))),
            delta: Int((-adjustedError).rounded()),
            currentRatePct: r.currentMax100RatioPct,
            bestRatePct: r.projectedMax100RatioPct,
            marginEarlyMs: r.marginEarlyMs,
            marginLateMs: r.marginLateMs
        )
        let acTarget = liveRec.recommendedTiming
        let acDelta = liveRec.delta
        let isHitTimingCeiling = (acDelta == 0) && (
            (vm.reportPlayedTiming == 100 && adjustedError < -2.0) ||
            (vm.reportPlayedTiming == -100 && adjustedError > 2.0)
        )
        let isWithin1Ms = abs(adjustedError) <= 1.0 && abs(acDelta) <= 1 && !isHitTimingCeiling
        let isRateOptimalAtCurrent = (acDelta == 0) && !isHitTimingCeiling
        let bracketTarget = (r.sessionMode == .autoCenter && !isHitTimingCeiling)
            ? vm.adjacentBracketTarget(playedTiming: vm.reportPlayedTiming, errorMs: adjustedError)
            : nil
        let isAutoCenterConverged = isWithin1Ms || isRateOptimalAtCurrent || (bracketTarget != nil)
        let isNearLinearZone = abs(adjustedError) <= 5.0
        let finalConvergedTiming = (isWithin1Ms || isRateOptimalAtCurrent) ? vm.reportPlayedTiming : (bracketTarget ?? vm.reportPlayedTiming)
        let isSevereLowMatch = r.isSevereMatchFailure
        let displayedMatchRatioPct = (r.detectedArrivals >= 40 ? min(r.matchRatio, r.arrivalMatchRatio) : r.matchRatio) * 100.0
        let isAutoCenterQualityOK = r.isEligibleForAutoCenter
        let twoSidedOK = r.isBaselineCalibrationReliable
        let hasBothLabels = r.zeroBiasLockedFromLabels && r.matchedFastLabelHits >= 8 && r.matchedSlowLabelHits >= 8

        let unifiedBottomDiagnosis: String = {
            if !r.silentLaneIndices.isEmpty || !r.blindLaneIndices.isEmpty || r.isSevereDetectionFailure || !r.hasCalibratedZeroBias {
                return r.diagnosisText
            }
            if r.sessionMode == .calibrateBaseline {
                let liveB0 = r.captureZeroBiasMs - Double(vm.reportPlayedTiming)
                if twoSidedOK {
                    let ciStr = r.zeroBiasCIHalfWidthMs.map { String(format: "±%.1fms", $0) } ?? "-"
                    return String(
                        format: "양쪽 경계(매칭 FAST %d회 / SLOW %d회, %@)로 기준 눈금 B₀(%+.1fms, 정밀도 %@)을 고정했습니다. 이제 2단계 자동 중점으로 넘어가세요!",
                        r.matchedFastLabelHits, r.matchedSlowLabelHits, r.judgmentWindow.displayName, liveB0, ciStr
                    )
                }
                return r.diagnosisText
            }
            if r.captureQualityIssue != nil { return r.diagnosisText }
            if !isAutoCenterQualityOK {
                return "표본이 부족하거나(\(r.matchedNotes)노트) 흔들림이 큽니다(±\(String(format: "%.1f", r.robustJitterMs))ms). 1곡을 끝까지 다시 쳐 주세요."
            }
            if isHitTimingCeiling {
                return String(
                    format: "인게임 판정 타이밍 한계(%@)에 도달했지만 아직 평균 %+.1fms 차이가 남아 있습니다. 오디오 출력 장치(블루투스/ASIO 버퍼)나 시스템 지연을 점검해 주세요.",
                    formatSigned(vm.reportPlayedTiming), adjustedError
                )
            }
            if isWithin1Ms {
                return String(
                    format: "1ms 안으로 들어왔습니다! (%+.1fms) 지금 값(%@)을 확정 저장하세요. 타점 흔들림은 ±%.1fms입니다.",
                    adjustedError, formatSigned(vm.reportPlayedTiming), r.robustJitterMs
                )
            }
            if isRateOptimalAtCurrent {
                return String(
                    format: "현재 값(%@)이 예상 정확도 최고점입니다 (평균 %+.1fms, 흔들림 ±%.1fms). 지금 값을 확정 저장하세요.",
                    formatSigned(vm.reportPlayedTiming), adjustedError, r.robustJitterMs
                )
            }
            if let bt = bracketTarget {
                return String(
                    format: "인접한 두 값 사이에서 0ms 정중앙을 통과했습니다! 더 가까운 값(%@)으로 확정 저장하세요. (이번 오차 %+.1fms, 흔들림 ±%.1fms)",
                    formatSigned(bt), adjustedError, r.robustJitterMs
                )
            }
            let dirWord = adjustedError < 0 ? "빠르게(FAST)" : "느리게(SLOW)"
            if isNearLinearZone {
                return String(
                    format: "평균 %.1fms %@ 치고 있어 추천 영점은 %@입니다. 바로 저장하거나 판정 유지한 채 다른 곡을 추가해 통합 평균을 내세요. (흔들림 ±%.1fms)",
                    abs(adjustedError), dirWord, formatSigned(acTarget), r.robustJitterMs
                )
            }
            let moveWord = acDelta > 0 ? "올린" : "내린"
            return String(
                format: "평균 %.1fms %@ 치고 있습니다. 게임 판정 타이밍을 %@ → %@ (%+d)으로 %@ 뒤 [게임에서 바꿨어요]를 눌러 1곡 재확인하세요. (흔들림 ±%.1fms)",
                abs(adjustedError), dirWord, formatSigned(vm.reportPlayedTiming), formatSigned(acTarget), acDelta, moveWord, r.robustJitterMs
            )
        }()

        let confidenceColor: Color = r.confidence == .high ? .green : (r.confidence == .medium ? .accentColor : .orange)
        let activeHistogram = vm.liveHistogram.isEmpty ? r.histogram : vm.liveHistogram

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(
                    r.sessionMode == .calibrateBaseline ? "1단계: 기준 눈금(B₀) 교정 결과" : "2단계: 자동 중점 분석 결과",
                    systemImage: "chart.bar.xaxis"
                )
                .font(.headline)
                Spacer()
                Text("신뢰도: \(r.confidence.displayName)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(confidenceColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(confidenceColor.opacity(0.14))
                    .clipShape(Capsule())
            }

            // Report matching and capture issues before offering actions for this round.
            if r.isLowDetectionWarning && !r.isSevereDetectionFailure && r.silentLaneIndices.isEmpty && r.blindLaneIndices.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "eye.trianglebadge.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text("감지율이 다소 낮습니다 (감지 \(r.detectedArrivals)개 / 키 입력 \(r.totalKeyPresses)회). 롱노트가 많은 곡이면 정상일 수 있으나, FADE IN 이펙터가 꺼져 있는지 확인해 주세요.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(9)
                .background(Color.orange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if r.isLowMatchRateWarning && r.matchedNotes > 0 && !r.isSevereDetectionFailure && r.silentLaneIndices.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(String(format: "실제 매칭률이 낮습니다 (매칭 %d개 · 입력 %.0f%% / 감지 %.0f%%). 기어·판정선 위치나 초기 판정 설정이 크게 어긋났을 수 있어 신뢰도를 낮췄습니다.", r.matchedNotes, r.matchRatio * 100.0, r.arrivalMatchRatio * 100.0))
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(9)
                .background(Color.orange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if r.isBaselineEnvMismatchWarning {
                HStack(spacing: 8) {
                    Image(systemName: "display.trianglebadge.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text("측정 당시 모니터·해상도·프레임 제한이 B₀ 교정 시점과 달라 신뢰도를 '보통'으로 제한했습니다. 정확한 확정을 위해 1단계 재교정을 권장합니다.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("1단계 재교정") {
                        vm.selectStep(.calibrateBaseline)
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                    .disabled(vm.isBusyMeasuring)
                }
                .padding(9)
                .background(Color.orange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if r.isBaselineUnverifiedWarning {
                HStack(spacing: 8) {
                    Image(systemName: "scope")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text("구버전 또는 수동 잠금 기준 눈금(B₀)으로 계산되어 오차 범위가 미검증 상태입니다. 1단계에서 B₀를 1회 재교정하면 신뢰도가 '높음'으로 올라갑니다.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("1단계 재교정") {
                        vm.selectStep(.calibrateBaseline)
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                    .disabled(vm.isBusyMeasuring)
                }
                .padding(9)
                .background(Color.orange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if r.isHighSpeedLowFPSWarning {
                HStack(spacing: 8) {
                    Image(systemName: "speedometer")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(String(format: "현재 캡처 프레임(%.0ffps) 대비 노트 스크롤 속도가 빨라 고배속 구간 누락 위험이 있습니다. 신뢰도를 높이려면 120Hz 캡처 또는 배속 소폭 하향을 권장합니다.", r.captureAverageFPS ?? 60.0))
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(9)
                .background(Color.orange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if r.isChatterSensitiveWarning {
                HStack(spacing: 8) {
                    Image(systemName: "keyboard.badge.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text("채터링 필터링 여부에 따라 추천값이 2ms 이상 달라집니다 (제외 \(r.chatterCount)회). 연타가 적은 대조곡으로 1판 더 확인한 뒤 확정해 주세요.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(9)
                .background(Color.orange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if r.captureQualityIssue == .insufficientSamples {
                let reference = r.sessionAverageFPS.map { String(format: " 대기 시간을 포함한 전체 평균은 %.0ffps입니다.", $0) } ?? ""
                Text("실제 플레이 구간의 캡처 속도를 확인하기에 표본이 부족합니다." + reference)
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if let fps = r.captureAverageFPS, fps < SyncCaptureQualityThresholds.lowCaptureFPS {
                HStack(spacing: 8) {
                    Image(systemName: "gauge.with.dots.needle.0percent")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(String(format: "실플레이 캡처 속도가 낮았습니다 (평균 %.0ffps). 고배속 곡에서는 노트가 누락될 수 있으니 저전력 모드를 끄거나 배속을 소폭 낮춰 측정해 주세요.", fps))
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(9)
                .background(Color.orange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if let gaps = r.captureGapStats,
               r.isSustainedCaptureDropWarning || gaps.activePlaySevereStallCount > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.badge.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text({
                        var parts: [String] = []
                        if r.isSustainedCaptureDropWarning && !gaps.hasRepeatedStalls {
                            parts.append(String(
                                format: "실플레이 프레임 간격 p99 %.1fms · 25ms+ 공백 %d회(%.1f%%)",
                                gaps.activePlayP99FrameGapMs,
                                gaps.activePlayLongGapCount,
                                gaps.activePlayLongGapRatio * 100.0
                            ))
                        }
                        if gaps.activePlaySevereStallCount > 0 {
                            parts.append(String(
                                format: "500ms+ 장시간 멈춤 %d회(최대 %.0fms)",
                                gaps.activePlaySevereStallCount,
                                gaps.activePlayMaxSevereStallMs
                            ))
                        }
                        return "플레이 중 화면 캡처 끊김이 관측되었습니다 (\(parts.joined(separator: " / "))). 1단계 B₀ 교정 중이라면 안정된 상태에서 1회 재확인을 권장합니다."
                    }())
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(9)
                .background(Color.orange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            // Hero Banner
            if !r.silentLaneIndices.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "keyboard.badge.exclamationmark")
                        .font(.title2)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("레인 키 설정이 실제 게임과 다릅니다")
                            .font(.subheadline.bold())
                            .foregroundStyle(.orange)
                        Text("아래 '레인 키' 설정을 실제 인게임 키 배열(예: D F K L)과 똑같이 맞춘 뒤 다시 1곡 측정해 주세요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            } else if !r.blindLaneIndices.isEmpty {
                let laneNames = r.blindLaneIndices.map { idx in
                    idx < vm.layout.laneKeyCodes.count ? "L\(idx + 1)(\(MacKeyCodeMapper.label(for: vm.layout.laneKeyCodes[idx])))" : "L\(idx + 1)"
                }.joined(separator: ", ")
                HStack(spacing: 12) {
                    Image(systemName: "viewfinder.trianglebadge.exclamationmark")
                        .font(.title2)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("특정 레인 노트가 감지되지 않았습니다 (\(laneNames))")
                            .font(.subheadline.bold())
                            .foregroundStyle(.orange)
                        Text("해당 레인에 키 입력은 들어왔지만 화면 노트가 거의 잡히지 않았습니다. 기어 좌우 경계가 모든 레인을 덮고 있는지 확인한 뒤 다시 측정해 주세요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            } else if r.isSevereDetectionFailure {
                HStack(spacing: 12) {
                    Image(systemName: "eye.slash.fill")
                        .font(.title2)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("노트 대부분을 감지하지 못했습니다 (감지 \(r.detectedArrivals)개 / 키 입력 \(r.totalKeyPresses)회)")
                            .font(.subheadline.bold())
                            .foregroundStyle(.orange)
                        Text("FADE IN 이펙터가 켜져 있거나 어두운 노트 스킨·기어 위치 어긋남으로 인해 측정이 부정확합니다. FADE IN을 끄고 기어/판정선 위치를 확인해 주세요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            } else if r.sessionMode == .calibrateBaseline {
                let liveB0 = r.captureZeroBiasMs - Double(vm.reportPlayedTiming)
                let ciText = r.zeroBiasCIHalfWidthMs.map { String(format: "±%.1fms", $0) } ?? "-"

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        Image(systemName: twoSidedOK ? "checkmark.seal.fill" : "scope")
                            .font(.title2)
                            .foregroundStyle(twoSidedOK ? .green : .orange)
                        VStack(alignment: .leading, spacing: 4) {
                            if twoSidedOK {
                                Text(String(format: "기준 눈금(B₀ %+.1fms) 고정 완료! (정밀도 %@)", liveB0, ciText))
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.green)
                                Text("양쪽 경계(매칭 FAST \(r.matchedFastLabelHits)회 / SLOW \(r.matchedSlowLabelHits)회)가 충분히 모였습니다. 이제 인게임 FAST/SLOW를 끄고 2단계 자동 중점으로 넘어가세요.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if let issue = r.captureQualityIssue {
                                Text("캡처 품질 문제로 기준 눈금 자동 저장을 보류했습니다")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.orange)
                                Text(issue.explanation + " 기존 설정은 유지됩니다. 안정된 상태에서 다시 측정해 주세요.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if hasBothLabels && (r.zeroBiasCIHalfWidthMs ?? 0) > 3.0 && !isSevereLowMatch {
                                Text(String(format: "기준 눈금 오차 범위가 넓어 자동 저장 보류 (임시 B₀ %+.1fms · 오차 %@)", liveB0, ciText))
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.orange)
                                Text("너무 극단적으로 빠르거나 늦게만 치면 경계가 정확히 잡히지 않습니다. MAX 100%와 FAST/SLOW 경계에 살짝 걸쳐 치면 정밀도 ±3ms 이내로 자동 고정됩니다(기존 기준 눈금은 보존됨).")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if hasBothLabels || isSevereLowMatch {
                                Text(r.diagnosisText)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            } else if r.zeroBiasLockedFromLabels {
                                Text("한쪽 경계 표본이 부족합니다 (매칭 FAST \(r.matchedFastLabelHits)회 / SLOW \(r.matchedSlowLabelHits)회)")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.orange)
                                Text(String(format: "임시 계산된 B₀는 %+.1fms(정밀도 %@)입니다. 정확도를 높이려면 부족한 쪽을 최소 8회(목표 20회) 채워 다시 1판 치는 걸 권장합니다.", liveB0, ciText))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("FAST/SLOW 표본이 부족합니다 (매칭 FAST \(r.matchedFastLabelHits)회 / SLOW \(r.matchedSlowLabelHits)회)")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.orange)
                                Text("쉬운 곡에서 인게임 FAST/SLOW 표시를 켠 상태로 일부러 빠르게·늦게 각각 목표 20회(최소 8회 이상) 나오게 쳐 주세요.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        baselineActions(r)
                    }

                    HStack(spacing: 10) {
                        Text("교정 시 사용한 인게임 디맥 판정값:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Stepper(value: $vm.reportPlayedTiming, in: -100...100) {
                            Text(formatSigned(vm.reportPlayedTiming))
                                .font(.caption.monospacedDigit().bold())
                                .frame(width: 44, alignment: .trailing)
                        }
                        Spacer()
                    }
                    .padding(.top, 2)
                }
                .padding(14)
                .background((twoSidedOK ? Color.green : Color.orange).opacity(0.11))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            } else if !r.hasCalibratedZeroBias {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("기준 눈금(B₀)이 아직 고정되지 않았습니다")
                            .font(.subheadline.bold())
                            .foregroundStyle(.orange)
                        Text("먼저 위에서 '1단계: 기준 눈금(B₀) 1회 교정'을 완료해 주세요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            } else if !isAutoCenterQualityOK {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        if let issue = r.captureQualityIssue {
                            Text("이번 라운드는 통합 영점에서 제외됩니다")
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                            Text(issue.explanation + " 안정된 상태에서 다시 측정해 주세요.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if r.isPeriodicAmbiguityWarning {
                            Text("반복 연타 위주라 위상 밀림 가능성이 있어 추천을 보류했습니다")
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                            Text("한 칸 어긋난 매칭과 구분이 모호합니다. 연타가 적은 일반 곡으로 1판 다시 측정해 주세요.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if isSevereLowMatch {
                            Text(String(format: "실제 매칭률이 매우 낮아 추천을 보류했습니다 (매칭 %d개 · 입력 %.0f%% / 감지 %.0f%%)", r.matchedNotes, r.matchRatio * 100.0, r.arrivalMatchRatio * 100.0))
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                            Text("기어·판정선 위치, 레인 키 배열, 또는 초기 판정 숫자가 크게 어긋났는지 확인한 뒤 다시 측정해 주세요.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("이번 라운드 표본이 부족하거나 흔들림이 큽니다")
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                            Text("매칭 \(r.matchedNotes)노트 (최소 80노트 필요) · 흔들림 ±\(String(format: "%.1f", r.robustJitterMs))ms. 1곡을 끝까지 친 뒤 다시 계산해 주세요.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
                .padding(14)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            } else if isHitTimingCeiling {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title2)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("인게임 판정 타이밍 한계(\(formatSigned(vm.reportPlayedTiming))) 도달")
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                            Text(String(format: "아직 평균 %+.1fms (%@) 차이가 남아 있습니다. 오디오 출력 장치(블루투스/버퍼 크기)나 기준 눈금(B₀)을 점검해 주세요.", adjustedError, adjustedError < 0 ? "빠름" : "늦음"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("현재 한계값(\(formatSigned(vm.reportPlayedTiming))) 저장") {
                            vm.saveCurrentDeviceProfile(timing: vm.reportPlayedTiming, fromReport: r, clearReportOnSuccess: true)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    HStack(spacing: 10) {
                        Text("방금 플레이한 실제 디맥 판정값:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Stepper(value: $vm.reportPlayedTiming, in: -100...100) {
                            Text(formatSigned(vm.reportPlayedTiming))
                                .font(.caption.monospacedDigit().bold())
                                .frame(width: 44, alignment: .trailing)
                        }
                        Spacer()
                    }
                }
                .padding(14)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                let isUnverifiedSingle = r.isBaselineUnverifiedWarning || r.isBaselineEnvMismatchWarning
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            if isAutoCenterConverged {
                                Label(
                                    isUnverifiedSingle
                                        ? "임시 수렴: \(formatSigned(finalConvergedTiming)) (미검증 B₀ · 1단계 재교정 권장)"
                                        : (isWithin1Ms
                                            ? "1ms 안으로 들어왔어요! 영점 \(formatSigned(finalConvergedTiming)) 확정"
                                            : (isRateOptimalAtCurrent
                                                ? "예상 정확도 최고점 도달! 영점 \(formatSigned(finalConvergedTiming)) 확정"
                                                : "인접 두 값 사이 정중앙 수렴! 영점 \(formatSigned(finalConvergedTiming)) 확정")),
                                    systemImage: isUnverifiedSingle ? "exclamationmark.triangle.fill" : "checkmark.seal.fill"
                                )
                                .font(.subheadline.bold())
                                .foregroundStyle(isUnverifiedSingle ? .orange : .green)
                                Text(String(format: "이번 라운드 오차 %+.1fms (%@) · 매칭 %d노트 · 흔들림 ±%.1fms", adjustedError, adjustedError < 0 ? "빠름" : "늦음", r.matchedNotes, r.robustJitterMs))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(isNearLinearZone
                                     ? (isUnverifiedSingle ? "이번 곡 임시 추천 (±5ms 이내 · 미검증 B₀)" : "이번 곡 추천 영점 (±5ms 이내 · 바로 확정 가능)")
                                     : "자동 중점 \(vm.nextRoundNumber)라운드 추천")
                                    .font(.caption)
                                    .foregroundStyle(isNearLinearZone ? (isUnverifiedSingle ? .orange : .green) : .secondary)
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(formatSigned(acTarget))
                                        .font(.system(size: 32, weight: .bold, design: .rounded))
                                        .foregroundStyle(isNearLinearZone ? (isUnverifiedSingle ? .orange : .green) : Color.accentColor)
                                    Text(String(format: "(방금 설정 %@에서 %+d 조정 · %.1fms %@)", formatSigned(vm.reportPlayedTiming), acDelta, abs(adjustedError), adjustedError < 0 ? "빠름" : "늦음"))
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                                Text(isNearLinearZone
                                     ? (isUnverifiedSingle
                                        ? "미검증 B₀ 기준의 임시 계산입니다. 1단계에서 B₀를 재교정한 뒤 확정하는 것을 권장합니다."
                                        : "이미 ±5ms 안쪽이라 굳이 더 안 맞춰도 정확합니다. 바로 저장하거나 판정 그대로 다른 곡 표본을 추가해 통합 영점을 내세요.")
                                     : "초기 오차가 5ms를 넘습니다. 게임 판정을 \(formatSigned(acTarget))으로 1회 바꾸고 오른쪽 버튼을 눌러 재확인하세요.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 6) {
                            if isAutoCenterConverged {
                                let isAlreadySaved = (vm.lastSavedConvergedRoundNumber != nil)
                                Button {
                                    vm.recordFinalAutoCenterConvergence(
                                        timing: finalConvergedTiming,
                                        errorMs: adjustedError,
                                        fromReport: r
                                    )
                                } label: {
                                    Label(
                                        isAlreadySaved
                                            ? "영점 \(formatSigned(finalConvergedTiming)) 저장 완료"
                                            : (isUnverifiedSingle
                                                ? "임시 영점 \(formatSigned(finalConvergedTiming)) 저장"
                                                : "확정 영점 \(formatSigned(finalConvergedTiming)) 저장"),
                                        systemImage: isAlreadySaved ? "checkmark.circle.fill" : (isUnverifiedSingle ? "exclamationmark.circle" : "checkmark.seal.fill")
                                    )
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(isUnverifiedSingle ? .orange : .green)
                                .controlSize(.large)
                                .disabled(isAlreadySaved)
                            } else if isNearLinearZone {
                                let isDirectSaved = (vm.lastSavedDirectTiming == acTarget)
                                HStack(spacing: 8) {
                                    Button {
                                        vm.addAutoCenterSampleKeepingTiming(
                                            errorMs: adjustedError,
                                            suggestedTiming: acTarget,
                                            fromReport: r
                                        )
                                    } label: {
                                        Label("표본 추가 (다른 곡)", systemImage: "plus.circle")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.regular)
                                    .help("지금 판정 설정 그대로 이번 곡을 누적 표본에 넣습니다. 서로 다른 2~3곡을 모으면 곡별 싱크 편차를 평균 낸 통합 영점이 계산됩니다.")

                                    Button {
                                        if vm.saveCurrentDeviceProfile(timing: acTarget, fromReport: r) {
                                            vm.lastSavedDirectTiming = acTarget
                                        }
                                    } label: {
                                        Label(
                                            isDirectSaved
                                                ? "영점 \(formatSigned(acTarget)) 저장 완료"
                                                : (isUnverifiedSingle
                                                    ? "임시 \(formatSigned(acTarget)) 저장"
                                                    : "\(formatSigned(acTarget)) 바로 저장"),
                                            systemImage: isDirectSaved ? "checkmark.circle.fill" : (isUnverifiedSingle ? "exclamationmark.circle" : "checkmark.seal.fill")
                                        )
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(isUnverifiedSingle ? .orange : .green)
                                    .controlSize(.regular)
                                    .disabled(isDirectSaved)
                                    .help(isUnverifiedSingle
                                          ? "미검증 B₀ 상태의 임시 값으로 저장합니다. 1단계 재교정 후 확정을 권장합니다."
                                          : "추가 측정 없이 지금 추천된 값을 현재 오디오 + 모니터 조합의 영점으로 바로 저장합니다.")
                                }

                                Button("\(formatSigned(acTarget))으로 바꾸고 1ms 직접 재확인") {
                                    vm.applyAutoCenterAdjustment(
                                        newTiming: acTarget,
                                        errorMs: adjustedError,
                                        fromReport: r
                                    )
                                }
                                .buttonStyle(.link)
                                .font(.caption2)
                                .help("인게임 판정 숫자를 추천값으로 바꾼 뒤, 실제로 1ms 이내 정중앙이 나오는지 한 판 더 측정해 확인합니다.")
                            } else {
                                let isDirectSaved = (vm.lastSavedDirectTiming == acTarget)
                                Button {
                                    vm.applyAutoCenterAdjustment(
                                        newTiming: acTarget,
                                        errorMs: adjustedError,
                                        fromReport: r
                                    )
                                } label: {
                                    Label("게임에서 \(formatSigned(acTarget))으로 바꿨어요", systemImage: "arrow.triangle.2.circlepath")
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)

                                HStack(spacing: 10) {
                                    Button("판정 유지 · 표본 추가") {
                                        vm.addAutoCenterSampleKeepingTiming(
                                            errorMs: adjustedError,
                                            suggestedTiming: acTarget,
                                            fromReport: r
                                        )
                                    }
                                    .buttonStyle(.link)
                                    .font(.caption2)

                                    Text("·")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)

                                    Button(isDirectSaved ? "영점 \(formatSigned(acTarget)) 저장 완료" : "이 값(\(formatSigned(acTarget))) 바로 저장") {
                                        if vm.saveCurrentDeviceProfile(timing: acTarget, fromReport: r) {
                                            vm.lastSavedDirectTiming = acTarget
                                        }
                                    }
                                    .buttonStyle(.link)
                                    .font(.caption2)
                                    .disabled(isDirectSaved)
                                }
                            }
                        }
                    }

                    // Inline correction stepper in case user forgot to update launcher before playing
                    HStack(spacing: 10) {
                        Text("방금 플레이한 실제 디맥 판정값:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Stepper(value: $vm.reportPlayedTiming, in: -100...100) {
                            Text(formatSigned(vm.reportPlayedTiming))
                                .font(.caption.monospacedDigit().bold())
                                .frame(width: 44, alignment: .trailing)
                        }
                        Text("(실수로 다르게 적었으면 여기서 바로 수정)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let savedRound = vm.lastSavedConvergedRoundNumber, isAutoCenterConverged {
                            Text("라운드 \(savedRound) 확정 완료")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.green)
                        } else {
                            Text("라운드 \(vm.nextRoundNumber) 진행 중")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(isAutoCenterConverged ? .green : Color.accentColor)
                        }
                    }
                    .padding(.top, 4)
                }
                .padding(14)
                .background((isAutoCenterConverged ? Color.green : Color.accentColor).opacity(0.09))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            // 4 Metrics Grid (hidden when matchedNotes == 0 so fake "0.0 ms / 정중앙" is never shown!)
            if r.matchedNotes > 0 {
                let baselineSubtitle: String = {
                    if let ci = vm.layout.calibratedCaptureZeroBiasCIHalfWidthMs {
                        return String(format: "B₀ 정밀도 ±%.1fms 기준", ci)
                    }
                    if vm.layout.calibratedZeroBiasManualLock == true {
                        return "수동 잠금 B₀ 기준"
                    }
                    return "구버전 B₀ (1단계 재교정 권장)"
                }()
                HStack(spacing: 10) {
                    metricBox(
                        title: "이번 라운드 타점 오차",
                        value: String(format: "%+.1f ms", adjustedError),
                        subtitle: abs(adjustedError) <= 1.0 ? baselineSubtitle : (adjustedError < 0 ? "빠르게 침 (FAST)" : "느리게 침 (SLOW)")
                    )
                    .help("마이너스(-)는 빠르게(FAST), 플러스(+)는 늦게(SLOW) 쳤다는 뜻입니다. 1단계에서 교정한 기준 눈금(B₀) 대비 ±1ms 이내면 정중앙입니다.")
                    metricBox(
                        title: "타점 흔들림 (일관성)",
                        value: String(format: "±%.1f ms", r.robustJitterMs),
                        subtitle: r.sessionMode == .calibrateBaseline
                            ? "1단계 의도적 분산 (정상)"
                            : (r.robustJitterMs <= 12.0 ? "매우 안정적" : (r.robustJitterMs <= 18.5 ? "정상 범위" : "환경/창 점검 권장"))
                    )
                    .help(r.sessionMode == .calibrateBaseline
                          ? "1단계에서는 일부러 빠르게(FAST)와 늦게(SLOW)를 벌려 치기 때문에 흔들림 수치가 크게 나오는 것이 정상입니다."
                          : "노트마다 타점이 얼마나 고르게 찍혔는지 보여줍니다. ±12ms 이하는 매우 안정적, ±18ms 이하는 정상 범위입니다.")
                    metricBox(
                        title: "매칭 노트 수",
                        value: "\(r.matchedNotes)개",
                        subtitle: r.sessionMode == .calibrateBaseline
                            ? "매칭 F \(r.matchedFastLabelHits) / S \(r.matchedSlowLabelHits)"
                            : String(format: "매칭률 %.0f%% · 채터링 %d회", displayedMatchRatioPct, r.chatterCount)
                    )
                    .help("화면에서 감지한 노트와 실제 키 입력이 1:1로 연결된 개수와 매칭률입니다. 표본이 많고 매칭률이 높을수록 영점이 정확해집니다.")
                    metricBox(
                        title: "예상 정확도 (\(activeWindow.shortName))",
                        value: String(format: "%.2f%%", liveRec.bestRatePct),
                        subtitle: String(format: "현재 %.2f%% → 보정 후", liveRec.currentRatePct)
                    )
                    .help("방금 친 타점 분포를 추천 판정값으로 이동했을 때 예상되는 DJMAX 정확도(RATE %)입니다.")
                }
            }

            if r.sessionMode == .autoCenter && r.hasCalibratedZeroBias && isAutoCenterQualityOK {
                let displayTarget = isAutoCenterConverged ? finalConvergedTiming : acTarget
                let displayLabel = isAutoCenterConverged ? "확정값" : "추천값"
                let displayMargins: (earlyMs: Double, lateMs: Double) = {
                    if displayTarget == acTarget {
                        return (liveRec.marginEarlyMs, liveRec.marginLateMs)
                    }
                    let shiftForTarget = timingCorrectionShift + Double(displayTarget - vm.reportPlayedTiming)
                    return SyncEstimator.computeMargins(
                        alignedErrorsMs: r.alignedErrorsMs,
                        timingShiftMs: shiftForTarget,
                        halfWindowMs: activeWindow.halfWindowMs
                    )
                }()
                HStack(spacing: 8) {
                    Image(systemName: "arrow.left.and.right.square")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(String(
                        format: "%@(%@) 기준 MAX 100%% 여유 (±%.1fms): 빠른 쪽 %+.0fms / 느린 쪽 %+.0fms",
                        displayLabel,
                        formatSigned(displayTarget),
                        activeWindow.halfWindowMs,
                        displayMargins.earlyMs,
                        displayMargins.lateMs
                    ))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    Spacer()
                }
                .help("방금 친 노트 중 가장 빠르거나 늦은 타점이 MAX 100% 경계까지 얼마나 여유가 있는지 보여줍니다. 마이너스(-)는 90% 이하가 난 노트가 있음을 뜻합니다.")
            }

            let suspectChatterLanes = r.chatterByLane
                .filter { $0.value >= 3 }
                .sorted { $0.key < $1.key }
            if !suspectChatterLanes.isEmpty {
                let desc = suspectChatterLanes.map { lane, count in
                    let baseKeyName = lane < vm.layout.laneKeyCodes.count ? MacKeyCodeMapper.label(for: vm.layout.laneKeyCodes[lane]) : "L\(lane + 1)"
                    let keyName: String = {
                        if vm.layout.buttonMode == .fiveB && lane == 2, let alt = vm.layout.secondaryCenterKeyCode {
                            return "\(baseKeyName)/\(MacKeyCodeMapper.label(for: alt))"
                        }
                        return baseKeyName
                    }()
                    return "\(keyName) 키(\(count)회)"
                }.joined(separator: ", ")
                HStack(spacing: 6) {
                    Image(systemName: "keyboard.badge.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text("채터링 의심: \(desc) — 뗀 뒤 25ms 이내 재입력이 반복 감지되었습니다.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                }
            }

            // Timing Histogram (-50ms .. +50ms)
            if r.matchedNotes > 0 {
                let liveOutOfRange = SyncEstimator.outOfRangeCount(r.alignedErrorsMs, shiftMs: timingCorrectionShift)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("타점 오차 분포 (-50ms FAST ← 0ms 정중앙 → +50ms SLOW)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        if liveOutOfRange > 0 {
                            Text("(±50ms 밖 \(liveOutOfRange)개)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.orange)
                        }
                        Spacer()
                        if r.isBaselineCalibrationReliable {
                            Text(String(format: "FAST/SLOW 자동 교정 완료 (총 보정 %+.1fms)", r.captureZeroBiasMs))
                                .font(.caption2)
                                .foregroundStyle(.green)
                        } else if r.zeroBiasLockedFromLabels {
                            Text(String(format: "임시 FAST/SLOW 추정 · 자동 저장 보류 (총 보정 %+.1fms)", r.captureZeroBiasMs))
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        } else if r.hasCalibratedZeroBias {
                            HStack(spacing: 6) {
                                Text(String(format: "저장된 기준 보정 적용 (B₀+판정 %+.1fms)", r.captureZeroBiasMs + timingCorrectionShift))
                                    .font(.caption2)
                                    .foregroundStyle(.green)
                                Button("이 화면 눈금 초기화") {
                                    vm.clearZeroBaseline()
                                }
                                .buttonStyle(.link)
                                .font(.caption2)
                                .disabled(vm.isBusyMeasuring)
                            }
                        }
                    }
                    let maxCount = max(1, activeHistogram.map(\.count).max() ?? 1)
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(activeHistogram) { bin in
                            let ratio = CGFloat(bin.count) / CGFloat(maxCount)
                            let mid = Double(bin.lowerBoundMs + bin.upperBoundMs) * 0.5
                            let barColor: Color = abs(mid) <= 15 ? .green : (mid < 0 ? .cyan : .orange)
                            VStack(spacing: 2) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(barColor.opacity(bin.count > 0 ? 0.85 : 0.12))
                                    .frame(height: max(3, ratio * 74))
                                if bin.lowerBoundMs % 20 == 0 || bin.lowerBoundMs == -50 {
                                    Text("\(bin.lowerBoundMs)")
                                        .font(.system(size: 8, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text(" ")
                                        .font(.system(size: 8))
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(height: 92)
                    .padding(8)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }

            // Per-Lane Breakdown
            if !r.perLaneMeanMs.isEmpty {
                HStack(spacing: 8) {
                    Text("레인별 평균:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(0..<vm.layout.buttonMode.laneCount, id: \.self) { lane in
                        let baseKeyName = lane < vm.layout.laneKeyCodes.count ? MacKeyCodeMapper.label(for: vm.layout.laneKeyCodes[lane]) : "L\(lane + 1)"
                        let keyName: String = {
                            if vm.layout.buttonMode == .fiveB && lane == 2, let alt = vm.layout.secondaryCenterKeyCode {
                                return "\(baseKeyName)/\(MacKeyCodeMapper.label(for: alt))"
                            }
                            return baseKeyName
                        }()
                        if let m = r.perLaneMeanMs[lane] {
                            let cnt = r.perLaneMatchCounts[lane] ?? 0
                            Text(String(format: "%@: %+.1fms (%d)", keyName, m + timingCorrectionShift, cnt))
                                .font(.caption.monospacedDigit())
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color(nsColor: .textBackgroundColor))
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                        } else {
                            Text("\(keyName): 입력 0회")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.orange.opacity(0.14))
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                        }
                    }
                    Spacer()
                }
            }

            Text(unifiedBottomDiagnosis)
                .font(.caption)
                .foregroundStyle(.primary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.accentColor.opacity(0.35), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func metricBox(title: String, value: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.monospacedDigit().bold())
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - 4. One-Time Visual Gear & Key Setup

    private var gearSetupSection: some View {
        let keySummary = vm.layout.laneKeyCodes.map { MacKeyCodeMapper.label(for: $0) }.joined(separator: " ")
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        vm.isGearSetupExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: vm.isGearSetupExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        Label("기어 영역 / 판정선 / 키 설정", systemImage: "viewfinder")
                            .font(.headline)
                            .lineLimit(1)
                        if !vm.isGearSetupExpanded {
                            if vm.layout.hasConfirmedJudgmentLine {
                                Text(String(
                                    format: "완료: %@ (%@) · 기어 %.0f~%.0f%% · 판정선 %.1f%%",
                                    vm.layout.buttonMode.rawValue,
                                    keySummary,
                                    vm.layout.gearLeft * 100,
                                    vm.layout.gearRight * 100,
                                    vm.layout.judgmentLineY * 100
                                ))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.green)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.12))
                                .clipShape(Capsule())
                            } else {
                                Text("판정선 확정 필요 · 펼쳐서 확인")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.14))
                                    .clipShape(Capsule())
                            }
                        }
                        Spacer()
                        Text(vm.isGearSetupExpanded ? "접기" : "위치 / 키 수정")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if vm.isGearSetupExpanded {
                if vm.prioritizeGearSetupFirst {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(Color.accentColor)
                        Text("이 화면에서 처음이라면 ① 게임에서 곡 화면 열기 → ② 스냅샷 가져오기 → ③ 자동 감지 → ④ 레인 키 확인")
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if vm.layout.hasBeenConfigured {
                            Button("설정 완료 · 1단계로") {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    vm.prioritizeGearSetupFirst = false
                                    vm.isGearSetupExpanded = false
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .background(Color.accentColor.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                HStack(spacing: 12) {
                    Spacer()
                    HStack(spacing: 8) {
                        Text("버튼 모드")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                        Picker("", selection: Binding(
                            get: { vm.layout.buttonMode },
                            set: { vm.setButtonMode($0) }
                        )) {
                            ForEach(SyncButtonMode.allCases) { m in
                                Text(m.displayName).tag(m)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 295)
                        .disabled(vm.isBusyMeasuring)
                    }
                }

            if let cap = vm.snapshot {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.caption)
                    Text("캡처된 게임 창: \(cap.windowTitle) (\(cap.windowWidth) × \(cap.windowHeight), PID \(cap.ownerPID))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }

            // Lane Key Bindings
            HStack(spacing: 8) {
                Text("레인 키:")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(0..<vm.layout.buttonMode.laneCount, id: \.self) { idx in
                    let isListening = vm.listeningLaneIndex == idx
                    let label = idx < vm.layout.laneKeyCodes.count ? MacKeyCodeMapper.label(for: vm.layout.laneKeyCodes[idx]) : "?"
                    Button {
                        vm.beginListeningForLaneKey(idx)
                    } label: {
                        Text(isListening ? "키 입력..." : "L\(idx + 1): \(label)")
                            .font(.caption.monospaced().weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(isListening ? Color.orange.opacity(0.25) : Color(nsColor: .textBackgroundColor))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(isListening ? Color.orange : Color.secondary.opacity(0.3), lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isBusyMeasuring)
                    .help("클릭한 뒤 게임에서 이 레인에 사용하는 키를 누르세요. (Esc로 취소)")
                }
                if vm.layout.buttonMode == .fourB {
                    Divider().frame(height: 16)
                    Button("DFJK") {
                        vm.applyFourBKeyPreset([2, 3, 38, 40], label: "D F J K")
                    }
                    .controlSize(.small)
                    .disabled(vm.isBusyMeasuring)
                    Button("DFKL") {
                        vm.applyFourBKeyPreset([2, 3, 40, 37], label: "D F K L")
                    }
                    .controlSize(.small)
                    .disabled(vm.isBusyMeasuring)
                } else if vm.layout.buttonMode == .fiveB {
                    let altLabel = vm.layout.secondaryCenterKeyCode.map { MacKeyCodeMapper.label(for: $0) } ?? "없음"
                    Button {
                        vm.beginListeningForSecondaryCenterKey()
                    } label: {
                        Text(vm.isListeningForSecondaryCenterKey ? "키 입력..." : "L3 보조: \(altLabel)")
                            .font(.caption.monospaced().weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(vm.isListeningForSecondaryCenterKey ? Color.orange.opacity(0.25) : Color.accentColor.opacity(0.12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(vm.isListeningForSecondaryCenterKey ? Color.orange : Color.accentColor.opacity(0.4), lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isBusyMeasuring)
                    .help("5B 가운데 3번 레인을 두 키(예: F/J)로 나눠 칠 때 보조 키를 지정합니다. Backspace로 해제할 수 있습니다.")
                }
                Spacer()
                Button("게임 화면 스냅샷 가져오기") {
                    vm.captureSnapshot()
                }
                .disabled(vm.isBusyMeasuring)
                .help("일시정지 화면과 키 가이드가 기어 및 판정선을 가리지 않을 때 곡 플레이 화면을 캡처해 주세요.")

                Button(vm.isAutoDetecting ? "다중 프레임 감지 중..." : "기어 + 판정선 자동 감지") {
                    vm.autoDetectGearBounds()
                }
                .disabled((vm.snapshot == nil && !vm.hasScreenPermission) || vm.isBusyMeasuring || vm.isAutoDetecting)
                .help("실행 중인 게임 화면을 여러 프레임 연속 분석해 흔들림 없이 기어 영역과 노란 판정선 높이를 자동으로 찾습니다.")
            }

            if vm.layout.buttonMode == .eightB {
                Text("8B는 메인 6레인 일반 노트로 영점을 측정합니다 (좌/우 트리거도 동일한 판정 타이밍을 공유하므로 제외).")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            // Interactive Visual Preview with Gear Overlay + Judgment Line
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                ZStack(alignment: .topLeading) {
                    if let nsImg = vm.snapshotImage {
                        Image(nsImage: nsImg)
                            .resizable()
                            .frame(width: w, height: h)
                    } else {
                        ZStack {
                            Color.black.opacity(0.75)
                            VStack(spacing: 6) {
                                Image(systemName: "photo.on.rectangle.angled")
                                    .font(.title)
                                    .foregroundStyle(.secondary)
                                Text("곡 플레이 중 ‘게임 화면 스냅샷 가져오기’를 눌러 주세요.\n인게임 옵션에서 ‘포커스 아웃 시 자동 PAUSE’ OFF, Custom HUD에서 ‘키 가이드’ OFF를 권장합니다.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                        }
                    }

                    // Gear Box Overlay
                    let leftX = vm.layout.gearLeft * w
                    let rightX = vm.layout.gearRight * w
                    let topY = vm.layout.gearTop * h
                    let judgeY = vm.layout.judgmentLineY * h
                    let gearW = max(10, rightX - leftX)
                    let gearH = max(10, judgeY - topY)
                    let lanes = vm.layout.buttonMode.laneCount

                    // Scan Zone Band (where notes are tracked cleanly above RATE / MAX 100%)
                    let scanTopY = judgeY - gearH * 0.84
                    let scanBotY = judgeY - gearH * 0.28
                    Rectangle()
                        .fill(Color.cyan.opacity(0.14))
                        .overlay(Rectangle().stroke(Color.cyan.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                        .frame(width: gearW, height: max(4, scanBotY - scanTopY))
                        .offset(x: leftX, y: scanTopY)

                    // Outer Gear Frame & Lane Dividers
                    Path { p in
                        p.addRect(CGRect(x: leftX, y: topY, width: gearW, height: gearH))
                        for i in 1..<lanes {
                            let x = leftX + gearW * (Double(i) / Double(lanes))
                            p.move(to: CGPoint(x: x, y: topY))
                            p.addLine(to: CGPoint(x: x, y: judgeY))
                        }
                    }
                    .stroke(Color.accentColor.opacity(0.85), lineWidth: 1.5)

                    // Bright Yellow Judgment Line
                    Path { p in
                        p.move(to: CGPoint(x: max(0, leftX - 14), y: judgeY))
                        p.addLine(to: CGPoint(x: min(w, rightX + 14), y: judgeY))
                    }
                    .stroke(Color.yellow, lineWidth: 2.5)
                }
            }
            .frame(height: 260)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3), lineWidth: 1))

            // Compact visual legend so first-time users immediately know what each overlay line means
            HStack(spacing: 14) {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 1).fill(Color.yellow).frame(width: 14, height: 3)
                    Text("노란선: 판정선 중앙")
                }
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 1).stroke(Color.accentColor, lineWidth: 1.5).frame(width: 12, height: 10)
                    Text("파란선: 기어 레인")
                }
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 1).stroke(Color.cyan.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [3, 2])).frame(width: 12, height: 10)
                    Text("하늘 점선: 노트 추적 구간 (자동)")
                }
                Spacer()
                if vm.hasLockedZeroBaseline {
                    Text("※ 노란 판정선 높이를 바꾸면 기준 눈금(B₀)이 초기화됩니다")
                        .foregroundStyle(.orange)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            // Precision Geometry Sliders (debounced disk persistence on drag completion)
            HStack(spacing: 16) {
                sliderField("기어 왼쪽 끝", value: Binding(
                    get: { vm.layout.gearLeft },
                    set: { vm.layout.gearLeft = min($0, vm.layout.gearRight - 0.10) }
                ), range: 0.02...0.80) { editing in
                    if !editing { vm.saveLayout() }
                }
                .help("기어 맨 왼쪽 레인 안쪽 경계에 맞추세요.")

                sliderField("기어 오른쪽 끝", value: Binding(
                    get: { vm.layout.gearRight },
                    set: { vm.layout.gearRight = max($0, vm.layout.gearLeft + 0.10) }
                ), range: 0.20...0.98) { editing in
                    if !editing { vm.saveLayout() }
                }
                .help("기어 맨 오른쪽 레인 안쪽 경계에 맞추세요.")

                sliderField("노란 판정선 높이", value: Binding(
                    get: { vm.layout.judgmentLineY },
                    set: { vm.handleJudgmentLineChanged($0) }
                ), range: 0.45...0.94) { editing in
                    if !editing { vm.saveLayout() }
                }
                .help("노트가 판정되는 노란 바 정중앙에 맞추세요. 1단계 교정 후 높이를 바꾸면 기준 눈금(B₀)이 초기화됩니다.")
            }
            .disabled(vm.isBusyMeasuring || vm.isAutoDetecting)
            } // end if vm.isGearSetupExpanded
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func sliderField(
        _ label: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.1f%%", value.wrappedValue * 100))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, onEditingChanged: onEditingChanged)
        }
    }

    private func formatSigned(_ n: Int) -> String {
        n > 0 ? "+\(n)" : "\(n)"
    }
}
