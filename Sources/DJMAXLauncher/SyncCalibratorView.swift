import SwiftUI
import AppKit
import DJMAXCore

@MainActor
final class SyncCalibratorViewModel: ObservableObject {
    @Published var profiles: [DeviceSyncProfile]
    @Published var layout: GearLayoutConfig
    @Published var currentInGameTiming: Int = 0
    @Published var reportPlayedTiming: Int = 0
    @Published var isGearSetupExpanded: Bool = true
    @Published var snapshot: CapturedGameSnapshot?
    @Published var hasScreenPermission: Bool = false
    @Published var hasInputPermission: Bool = false
    @Published var isMeasuring: Bool = false
    @Published var telemetry: LiveSyncTelemetry?
    @Published var lastReport: SyncAnalysisReport?
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    @Published var listeningLaneIndex: Int?

    private let calibrator = LiveSyncCalibrator()
    private var keyCaptureMonitor: Any?

    let hardware: HardwareProfile
    let audioTelemetry: AudioDeviceTelemetry?
    let activeBufferFrames: UInt32
    let onProfilesChanged: ([DeviceSyncProfile]) -> Void

    init(
        hardware: HardwareProfile,
        audioTelemetry: AudioDeviceTelemetry?,
        activeBufferFrames: UInt32,
        onProfilesChanged: @escaping ([DeviceSyncProfile]) -> Void
    ) {
        self.hardware = hardware
        self.audioTelemetry = audioTelemetry
        self.activeBufferFrames = activeBufferFrames
        self.onProfilesChanged = onProfilesChanged
        let loadedProfiles = SyncProfileStore.loadProfiles()
        self.profiles = loadedProfiles
        let loadedLayout = SyncProfileStore.loadGearLayout()
        self.layout = loadedLayout
        self.isGearSetupExpanded = !loadedLayout.hasBeenConfigured
        refreshPermissions()

        if let rec = currentRecommendation.suggestedJudgmentTiming {
            self.currentInGameTiming = rec
            self.reportPlayedTiming = rec
        }
    }

    var currentAudioDeviceName: String {
        audioTelemetry?.deviceName ?? "기본 오디오 장치"
    }

    var currentEffectiveAudioLatencyMs: Double {
        guard let audio = audioTelemetry else { return 4.0 }
        return SyncProfileStore.effectiveAudioLatencyMs(telemetry: audio, targetBufferFrames: activeBufferFrames)
    }

    var currentRecommendation: DeviceSyncRecommendation {
        SyncProfileStore.resolveRecommendation(
            profiles: profiles,
            audioDeviceName: currentAudioDeviceName,
            currentAudioLatencyMs: currentEffectiveAudioLatencyMs,
            displayName: hardware.displayName,
            displayRefreshHz: hardware.displayMaxRefreshHz
        )
    }

    var existingProfileForCurrentDevice: DeviceSyncProfile? {
        if case .exactSaved(let p) = currentRecommendation {
            return p
        }
        return nil
    }

    var hasAllRequiredPermissions: Bool {
        hasScreenPermission && hasInputPermission
    }

    func refreshPermissions() {
        hasScreenPermission = LiveSyncCalibrator.hasScreenRecordingPermission()
        hasInputPermission = LiveSyncCalibrator.hasInputMonitoringPermission()
    }

    func setButtonMode(_ mode: SyncButtonMode) {
        layout.buttonMode = mode
        layout.laneKeyCodes = mode.defaultKeyCodes
        saveLayout()
    }

    func saveLayout() {
        try? SyncProfileStore.saveGearLayout(layout)
    }

    func beginListeningForLaneKey(_ laneIndex: Int) {
        stopListeningForLaneKey()
        listeningLaneIndex = laneIndex
        keyCaptureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, let targetLane = self.listeningLaneIndex else { return event }
            if event.type == .keyDown && event.keyCode == 53 { // Esc cancels
                self.stopListeningForLaneKey()
                return nil
            }
            if event.type == .flagsChanged && event.keyCode != 56 && event.keyCode != 60 {
                return event
            }
            if targetLane < self.layout.laneKeyCodes.count {
                self.layout.laneKeyCodes[targetLane] = event.keyCode
                self.saveLayout()
            }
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
    }

    func captureSnapshot() {
        errorMessage = nil
        statusMessage = "DJMAX 게임 화면을 캡처하는 중..."
        Task { [weak self] in
            guard let self else { return }
            do {
                let cap = try await LiveSyncCalibrator.captureGameSnapshot()
                self.snapshot = cap
                self.refreshPermissions()
                self.statusMessage = "스냅샷 캡처 완료 (\(cap.windowWidth) × \(cap.windowHeight)). 노란 판정선과 파란 기어 영역을 맞춰 주세요."
            } catch {
                self.refreshPermissions()
                self.errorMessage = error.localizedDescription
                self.statusMessage = nil
            }
        }
    }

    func autoDetectGearBounds() {
        guard let img = snapshot?.image else {
            errorMessage = "먼저 '게임 화면 스냅샷 가져오기'를 눌러 주세요."
            return
        }
        if let geom = LiveSyncCalibrator.autoDetectGearGeometry(from: img) {
            layout.gearLeft = geom.left
            layout.gearRight = geom.right
            if let jy = geom.judgmentLineY {
                if abs(jy - layout.judgmentLineY) >= 0.002 {
                    layout.calibratedCaptureZeroBiasMs = nil
                }
                layout.judgmentLineY = jy
            }
            layout.isConfigured = true
            saveLayout()
            errorMessage = nil
            if let jy = geom.judgmentLineY {
                statusMessage = String(
                    format: "기어(%.1f%% ~ %.1f%%) + 노란 판정선(%.1f%%) 자동 감지 완료!",
                    geom.left * 100, geom.right * 100, jy * 100
                )
            } else {
                statusMessage = String(
                    format: "기어 좌우 영역 자동 감지 완료 (%.1f%% ~ %.1f%%). 노란 판정선 높이만 맞춰 주세요.",
                    geom.left * 100, geom.right * 100
                )
            }
        } else {
            errorMessage = "어두운 기어 영역을 자동으로 찾지 못했습니다. 곡 플레이 화면에서 스냅샷을 찍거나 아래 슬라이더로 직접 맞춰 주세요."
        }
    }

    func applyFourBKeyPreset(_ keyCodes: [UInt16], label: String) {
        layout.buttonMode = .fourB
        layout.laneKeyCodes = keyCodes
        layout.isConfigured = true
        saveLayout()
        statusMessage = "4B 레인 키를 '\(label)' 배열로 변경했습니다."
    }

    func lockCurrentAsZeroBaseline(fromReport report: SyncAnalysisReport) {
        guard report.matchedNotes >= 20, report.silentLaneIndices.isEmpty else {
            errorMessage = "모든 레인에 충분한 노트가 매칭된 뒤 기준 영점을 잠글 수 있습니다."
            return
        }
        // Store hardware-only capture bias normalized to `판정 타이밍 조절 = 0` (`B_0 = -rawMean - T`)
        let biasAtZero = -report.rawTrimmedMeanErrorMs - Double(report.currentInGameTiming)
        layout.calibratedCaptureZeroBiasMs = biasAtZero
        saveLayout()
        errorMessage = nil
        statusMessage = String(format: "현재 플레이의 캡처 지연(기준0 환산 %+.1fms)을 고정했습니다. 이제 인게임 판정 값을 바꿔 다시 측정해도 정확히 반영됩니다.", biasAtZero)
    }

    func clearZeroBaseline() {
        layout.calibratedCaptureZeroBiasMs = nil
        saveLayout()
        statusMessage = "저장된 캡처 기준 영점을 초기화했습니다. 다음 측정에서 FAST/SLOW 글자로 다시 자동 교정합니다."
    }

    func startMeasurement() {
        guard !isMeasuring else { return }
        stopListeningForLaneKey()
        saveLayout()
        errorMessage = nil
        lastReport = nil
        statusMessage = "정밀 측정 시작! 이제 디제이맥스 창으로 돌아가 평소처럼 1~2곡 플레이해 주세요 (게임 위 오버레이 없음)."
        isMeasuring = true

        let activeLayout = layout
        let onTel: @Sendable (LiveSyncTelemetry) -> Void = { [weak self] t in
            Task { @MainActor [weak self] in
                self?.telemetry = t
            }
        }

        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.calibrator.start(layout: activeLayout, onTelemetry: onTel)
                self.refreshPermissions()
            } catch {
                self.isMeasuring = false
                self.telemetry = nil
                self.refreshPermissions()
                self.errorMessage = error.localizedDescription
                self.statusMessage = nil
            }
        }
    }

    func stopAndAnalyze() {
        guard isMeasuring else { return }
        statusMessage = "수집된 노트 도달 시각과 키 입력 타임스탬프를 분석 중..."
        let timing = currentInGameTiming
        let fallbackBiasAtZero: Double? = layout.calibratedCaptureZeroBiasMs
            ?? existingProfileForCurrentDevice.flatMap { abs($0.captureZeroBiasMs) > 0.01 ? $0.captureZeroBiasMs : nil }

        Task { [weak self] in
            guard let self else { return }
            let report = await self.calibrator.stopAndAnalyze(
                currentInGameTiming: timing,
                fallbackZeroBiasAtTimingZeroMs: fallbackBiasAtZero
            )
            self.isMeasuring = false
            self.telemetry = nil
            self.reportPlayedTiming = timing
            self.lastReport = report
            if report.zeroBiasLockedFromLabels && report.silentLaneIndices.isEmpty {
                self.layout.calibratedCaptureZeroBiasMs = report.captureZeroBiasAtTimingZeroMs
                self.layout.isConfigured = true
                self.saveLayout()
            }
            self.statusMessage = report.matchedNotes > 0
                ? "분석 완료! 총 \(report.matchedNotes)개 노트를 정밀 매칭했습니다."
                : nil
            if report.matchedNotes == 0 {
                self.errorMessage = report.diagnosisText
            }
        }
    }

    func saveCurrentDeviceProfile(
        timing: Int,
        fromReport report: SyncAnalysisReport? = nil,
        accumulate: Bool = false
    ) {
        let existing = existingProfileForCurrentDevice
        let resolvedTiming: Int
        let accNotes: Int?
        let accSum: Double?
        let accSessions: Int?
        let resolvedBiasAtZero: Double

        if let report {
            // Re-derive hardware-only B_0 using the user-confirmed `reportPlayedTiming` in case they fixed it on the report card!
            resolvedBiasAtZero = report.zeroBiasLockedFromLabels
                ? (report.captureZeroBiasMs - Double(reportPlayedTiming))
                : report.captureZeroBiasAtTimingZeroMs
            if report.zeroBiasLockedFromLabels && report.silentLaneIndices.isEmpty {
                layout.calibratedCaptureZeroBiasMs = resolvedBiasAtZero
                saveLayout()
            }
            let exactOptimal = Double(reportPlayedTiming) - report.effectiveMeanErrorMs
            if accumulate && report.matchedNotes >= 40 && report.hasCalibratedZeroBias {
                let proj = SyncProfileStore.projectCumulativeOptimal(
                    existingProfile: existing,
                    newMatchedNotes: report.matchedNotes,
                    newExactOptimalTiming: exactOptimal
                )
                resolvedTiming = proj.roundedOptimalTiming
                accNotes = proj.totalNotes
                accSum = proj.weightedSum
                accSessions = proj.totalSessions
            } else {
                resolvedTiming = timing
                accNotes = report.matchedNotes >= 40 ? report.matchedNotes : existing?.accumulatedNotes
                accSum = report.matchedNotes >= 40 ? (Double(report.matchedNotes) * exactOptimal) : existing?.accumulatedWeightedTimingSum
                accSessions = report.matchedNotes >= 40 ? 1 : existing?.accumulatedSessionCount
            }
        } else {
            resolvedTiming = timing
            resolvedBiasAtZero = existing?.captureZeroBiasMs ?? 0.0
            accNotes = existing?.accumulatedNotes
            accSum = existing?.accumulatedWeightedTimingSum
            accSessions = existing?.accumulatedSessionCount
        }

        let profile = DeviceSyncProfile(
            audioDeviceName: currentAudioDeviceName,
            displayName: hardware.displayName,
            displayRefreshHz: hardware.displayMaxRefreshHz,
            measuredAudioLatencyMs: currentEffectiveAudioLatencyMs,
            judgmentTiming: resolvedTiming,
            noteOutputTimingMs: 0,
            captureZeroBiasMs: resolvedBiasAtZero,
            lastMeasuredMeanMs: report?.effectiveMeanErrorMs ?? existing?.lastMeasuredMeanMs,
            lastMeasuredJitterMs: report?.robustJitterMs ?? existing?.lastMeasuredJitterMs,
            lastSampleCount: report?.matchedNotes ?? existing?.lastSampleCount,
            accumulatedNotes: accNotes,
            accumulatedWeightedTimingSum: accSum,
            accumulatedSessionCount: accSessions,
            updatedAt: Date()
        )
        do {
            profiles = try SyncProfileStore.upsertProfile(profile)
            currentInGameTiming = resolvedTiming
            onProfilesChanged(profiles)
            let sign = resolvedTiming > 0 ? "+\(resolvedTiming)" : "\(resolvedTiming)"
            errorMessage = nil
            if accumulate, let n = accNotes, let s = accSessions {
                statusMessage = "누적 \(s)회 (\(n)노트) 합산 완료! '\(currentAudioDeviceName)' 종합 영점을 \(sign)으로 저장했습니다."
            } else {
                statusMessage = "'\(currentAudioDeviceName) + \(hardware.displayName) (\(hardware.displayMaxRefreshHz)Hz)' 영점(\(sign))을 저장했습니다."
            }
        } catch {
            errorMessage = "프로필 저장 실패: \(error.localizedDescription)"
        }
    }

    func resetAccumulatedHistory(for profile: DeviceSyncProfile) {
        var updated = profile
        updated.accumulatedNotes = nil
        updated.accumulatedWeightedTimingSum = nil
        updated.accumulatedSessionCount = nil
        updated.updatedAt = Date()
        if let saved = try? SyncProfileStore.upsertProfile(updated) {
            profiles = saved
            onProfilesChanged(saved)
            statusMessage = "'\(profile.audioDeviceName)'의 누적 측정 기록을 초기화했습니다."
        }
    }

    func deleteProfile(_ profile: DeviceSyncProfile) {
        profiles.removeAll { $0.id == profile.id }
        try? SyncProfileStore.saveProfiles(profiles)
        onProfilesChanged(profiles)
    }

    func cleanupBeforeDismiss() {
        stopListeningForLaneKey()
        if isMeasuring {
            Task {
                _ = await calibrator.stopAndAnalyze(currentInGameTiming: currentInGameTiming)
            }
            isMeasuring = false
        }
    }
}

struct SyncCalibratorView: View {
    @StateObject var vm: SyncCalibratorViewModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label("정밀 영점 조절 · 장치별 싱크 프로필", systemImage: "metronome.fill")
                        .font(.title3.bold())
                    Text("노트 도달 시각과 키 입력 시각(ms)을 백그라운드에서 비교해 최적의 인게임 판정 타이밍 숫자를 계산합니다 (오버레이 없음 · Direct 유지)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("닫기") {
                    vm.cleanupBeforeDismiss()
                    onClose()
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    deviceProfileSection
                    if vm.hasAllRequiredPermissions {
                        liveMeasurementSection
                        if let report = vm.lastReport {
                            analysisReportSection(report)
                        }
                        gearSetupSection
                    } else {
                        permissionGateSection
                    }
                }
                .padding(20)
            }
        }
        .frame(width: 820, height: 700)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            vm.refreshPermissions()
        }
        .onDisappear {
            vm.cleanupBeforeDismiss()
        }
    }

    // MARK: - 1. Device Sync Profile & 1ms Auto-Conversion

    private var deviceProfileSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("현재 연결된 장치 & 자동 영점 환산", systemImage: "headphones")
                    .font(.headline)
                Spacer()
                Text(String(format: "실효 오디오 지연 %.1fms (@ %d Samples)", vm.currentEffectiveAudioLatencyMs, vm.activeBufferFrames))
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.14))
                    .clipShape(Capsule())
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(vm.currentAudioDeviceName) + \(vm.hardware.displayName) (\(vm.hardware.displayMaxRefreshHz)Hz)")
                        .font(.subheadline.weight(.semibold))
                    Text(vm.currentRecommendation.summaryBadgeText)
                        .font(.caption)
                        .foregroundStyle(recommendationColor)
                }
                Spacer()
                HStack(spacing: 8) {
                    Text("현재 인게임 판정:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Stepper(value: $vm.currentInGameTiming, in: -50...50) {
                        Text(formatSigned(vm.currentInGameTiming))
                            .font(.callout.monospacedDigit().bold())
                            .frame(width: 36, alignment: .trailing)
                    }
                    Button("현재 값 저장") {
                        vm.saveCurrentDeviceProfile(timing: vm.currentInGameTiming)
                    }
                    .controlSize(.small)
                }
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))

            if !vm.profiles.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("저장된 장치별 영점 프로필 (\(vm.profiles.count)개)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(vm.profiles) { p in
                        HStack(spacing: 10) {
                            Text("\(p.audioDeviceName) + \(p.displayName) (\(p.displayRefreshHz)Hz)")
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                            Text(String(format: "오디오 %.1fms", p.measuredAudioLatencyMs))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if let accNotes = p.accumulatedNotes, accNotes > 0, let accSessions = p.accumulatedSessionCount {
                                Text("누적 \(accNotes)노트(\(accSessions)회)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Button {
                                    vm.resetAccumulatedHistory(for: p)
                                } label: {
                                    Text("초기화")
                                        .font(.caption2)
                                }
                                .buttonStyle(.link)
                            } else if let jitter = p.lastMeasuredJitterMs {
                                Text(String(format: "흔들림 ±%.1fms", jitter))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Text("판정 \(formatSigned(p.judgmentTiming))")
                                .font(.caption.monospacedDigit().bold())
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.16))
                                .clipShape(Capsule())
                            Button {
                                vm.deleteProfile(p)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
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
        case .exactSaved: return .green
        case .convertedFromReference: return .accentColor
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
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("실전 3곡 연속 정밀 측정 (노트 도달 vs 키 입력 ms)", systemImage: "waveform.path.ecg")
                    .font(.headline)
                Spacer()
                HStack(spacing: 6) {
                    Text("현재 디맥 판정:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Stepper(value: $vm.currentInGameTiming, in: -50...50) {
                        Text(formatSigned(vm.currentInGameTiming))
                            .font(.callout.monospacedDigit().bold())
                            .frame(width: 34, alignment: .trailing)
                    }
                    .disabled(vm.isMeasuring)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))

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

            HStack(spacing: 12) {
                if !vm.isMeasuring {
                    Button {
                        vm.startMeasurement()
                    } label: {
                        Label("정밀 영점 측정 시작", systemImage: "record.circle")
                            .font(.headline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                } else {
                    Button {
                        vm.stopAndAnalyze()
                    } label: {
                        Label("측정 종료 및 영점 계산", systemImage: "stop.circle.fill")
                            .font(.headline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.large)
                }

                VStack(alignment: .leading, spacing: 3) {
                    if let tel = vm.telemetry, vm.isMeasuring {
                        HStack(spacing: 12) {
                            Text(String(format: "⏱ %.0f초", tel.elapsedSec))
                            Text("노트 감지: \(tel.detectedArrivals)개")
                            Text("키 입력: \(tel.recordedKeyPresses)회")
                            Text("글자 인식: F \(tel.observedFastLabels) / S \(tel.observedSlowLabels)")
                        }
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    } else {
                        Text("1. 위 '현재 디맥 판정'을 인게임 설정과 맞춘 뒤 '정밀 영점 측정 시작'을 누릅니다 (인게임 FAST/SLOW 표시 ON 권장).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("2. 디맥 창에서 서로 다른 3곡을 연속 플레이한 뒤 '측정 종료 및 영점 계산'을 누르면 곡별 편차가 상쇄된 영점이 나옵니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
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

    private func analysisReportSection(_ r: SyncAnalysisReport) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("정밀 영점 분석 결과", systemImage: "chart.bar.xaxis")
                    .font(.headline)
                Spacer()
                Text("신뢰도: \(r.confidence.displayName)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(r.confidence == .high ? .green : (r.confidence == .medium ? .accentColor : .orange))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((r.confidence == .high ? Color.green : Color.orange).opacity(0.14))
                    .clipShape(Capsule())
            }

            // Hero Recommendation Banner (guarded against key mismatches & uncalibrated capture lag)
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
            } else if !r.hasCalibratedZeroBias {
                HStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("캡처 지연 자동 교정 대기 중 (FAST/SLOW 글자 \(r.observedFastLabels + r.observedSlowLabels)건 감지)")
                            .font(.subheadline.bold())
                            .foregroundStyle(.orange)
                        Text(String(format: "원시 측정값(%+.1fms)에는 macOS 화면 캡처 지연(~20~40ms)이 포함되어 있어 추천값을 숨겼습니다. FAST/SLOW가 3회 이상 뜨게 치거나, 현재 판정이 잘 맞는 상태라면 오른쪽 버튼으로 기준(0ms)을 1회 잠가 주세요.", r.rawTrimmedMeanErrorMs))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button {
                        vm.lockCurrentAsZeroBaseline(fromReport: r)
                    } label: {
                        Text("현재를 기준(0ms)으로 잠그기")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(r.matchedNotes < 20)
                }
                .padding(14)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                // Live recalculation from `vm.reportPlayedTiming` so fixing a forgotten stepper updates immediately!
                let liveDelta = Int((-r.effectiveMeanErrorMs).rounded())
                let liveRecommended = max(-50, min(50, vm.reportPlayedTiming + liveDelta))
                let liveExactOptimal = Double(vm.reportPlayedTiming) - r.effectiveMeanErrorMs
                let isAlreadyOptimal = abs(r.effectiveMeanErrorMs) <= 2.0
                let existingPrevNotes = vm.existingProfileForCurrentDevice?.accumulatedNotes ?? 0
                let cumulativeProj = SyncProfileStore.projectCumulativeOptimal(
                    existingProfile: vm.existingProfileForCurrentDevice,
                    newMatchedNotes: r.matchedNotes,
                    newExactOptimalTiming: liveExactOptimal
                )

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            if isAlreadyOptimal {
                                Label("영점 정렬 완료! 지금 값(\(formatSigned(vm.reportPlayedTiming)))을 그대로 유지하세요", systemImage: "checkmark.seal.fill")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.green)
                                Text(String(format: "이번 세션 미세 오차 %+.1fms (최적 ±2.0ms 이내 · 정밀 추정 %+.1f)", r.effectiveMeanErrorMs, liveExactOptimal))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("추천 인게임 판정 타이밍 조절")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(formatSigned(liveRecommended))
                                        .font(.system(size: 32, weight: .bold, design: .rounded))
                                        .foregroundStyle(Color.accentColor)
                                    Text(String(format: "(방금 설정 %@에서 %+d 조정 · 정밀 %+.1f)", formatSigned(vm.reportPlayedTiming), liveDelta, liveExactOptimal))
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 6) {
                            if existingPrevNotes > 0 && r.matchedNotes >= 40 {
                                Button {
                                    vm.saveCurrentDeviceProfile(timing: cumulativeProj.roundedOptimalTiming, fromReport: r, accumulate: true)
                                } label: {
                                    Label("누적 합산 \(formatSigned(cumulativeProj.roundedOptimalTiming)) 저장 (\(cumulativeProj.totalNotes)노트)", systemImage: "checkmark.seal.fill")
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(isAlreadyOptimal ? .green : .accentColor)

                                Button("이번 결과(\(formatSigned(isAlreadyOptimal ? vm.reportPlayedTiming : liveRecommended)))만 단독 저장") {
                                    vm.saveCurrentDeviceProfile(timing: isAlreadyOptimal ? vm.reportPlayedTiming : liveRecommended, fromReport: r, accumulate: false)
                                }
                                .buttonStyle(.link)
                                .font(.caption2)
                            } else {
                                Button {
                                    vm.saveCurrentDeviceProfile(timing: isAlreadyOptimal ? vm.reportPlayedTiming : liveRecommended, fromReport: r, accumulate: true)
                                } label: {
                                    Label("영점 \(formatSigned(isAlreadyOptimal ? vm.reportPlayedTiming : liveRecommended)) 저장", systemImage: "checkmark.seal.fill")
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(isAlreadyOptimal ? .green : .accentColor)
                                .disabled(r.matchedNotes < 15)
                            }
                        }
                    }

                    // Inline correction stepper in case user forgot to update launcher before playing
                    HStack(spacing: 10) {
                        Text("방금 플레이한 실제 디맥 판정값:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Stepper(value: $vm.reportPlayedTiming, in: -50...50) {
                            Text(formatSigned(vm.reportPlayedTiming))
                                .font(.caption.monospacedDigit().bold())
                                .frame(width: 34, alignment: .trailing)
                        }
                        Text("(실수로 다르게 적었으면 여기서 바로 수정)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if existingPrevNotes > 0 && r.matchedNotes >= 40 {
                            Text(String(format: "누적 %d회 종합: %@ (%+.1f)", cumulativeProj.totalSessions, formatSigned(cumulativeProj.roundedOptimalTiming), cumulativeProj.exactOptimalTiming))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.green)
                        }
                    }
                    .padding(.top, 4)
                }
                .padding(14)
                .background((isAlreadyOptimal ? Color.green : Color.accentColor).opacity(0.09))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            // 4 Metrics Grid
            HStack(spacing: 10) {
                metricBox(
                    title: "평균 타점 오차",
                    value: String(format: "%+.1f ms", r.effectiveMeanErrorMs),
                    subtitle: r.effectiveMeanErrorMs < -1.0 ? "빠르게 침 (FAST)" : (r.effectiveMeanErrorMs > 1.0 ? "느리게 침 (SLOW)" : "정중앙")
                )
                metricBox(
                    title: "타점 흔들림 (일관성)",
                    value: String(format: "±%.1f ms", r.robustJitterMs),
                    subtitle: r.robustJitterMs <= 12.0 ? "매우 안정적" : (r.robustJitterMs <= 18.5 ? "정상 범위" : "환경/창 점검 권장")
                )
                metricBox(
                    title: "매칭 노트 수",
                    value: "\(r.matchedNotes)개",
                    subtitle: "채터링 \(r.chatterCount)회 · 글자 F \(r.observedFastLabels)/S \(r.observedSlowLabels)"
                )
                metricBox(
                    title: "예상 MAX 100% 비율",
                    value: String(format: "%.1f%%", r.projectedMax100RatioPct),
                    subtitle: String(format: "현재 %.1f%% → 보정 후", r.currentMax100RatioPct)
                )
            }

            // Timing Histogram (-50ms .. +50ms)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("타점 오차 분포 (-50ms FAST ← 0ms 정중앙 → +50ms SLOW)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if r.zeroBiasLockedFromLabels {
                        Text(String(format: "FAST/SLOW 자동 교정 완료 (캡처 지연 %+.1fms 보정)", r.captureZeroBiasMs))
                            .font(.caption2)
                            .foregroundStyle(.green)
                    } else if r.hasCalibratedZeroBias {
                        HStack(spacing: 6) {
                            Text(String(format: "저장된 캡처 기준 보정 적용 (%+.1fms)", r.captureZeroBiasMs))
                                .font(.caption2)
                                .foregroundStyle(.green)
                            Button("기준 초기화") {
                                vm.clearZeroBaseline()
                            }
                            .buttonStyle(.link)
                            .font(.caption2)
                        }
                    }
                }
                let maxCount = max(1, r.histogram.map(\.count).max() ?? 1)
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(r.histogram) { bin in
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

            // Per-Lane Breakdown
            if !r.perLaneMeanMs.isEmpty {
                HStack(spacing: 8) {
                    Text("레인별 평균:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(0..<vm.layout.buttonMode.laneCount, id: \.self) { lane in
                        let keyName = lane < vm.layout.laneKeyCodes.count ? MacKeyCodeMapper.label(for: vm.layout.laneKeyCodes[lane]) : "L\(lane + 1)"
                        if let m = r.perLaneMeanMs[lane] {
                            let cnt = r.perLaneMatchCounts[lane] ?? 0
                            Text(String(format: "%@: %+.1fms (%d)", keyName, m, cnt))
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

            Text(r.diagnosisText)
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
                        Label("기어 영역 / 판정선 / 키 설정 (최초 1회)", systemImage: "viewfinder")
                            .font(.headline)
                            .lineLimit(1)
                        if !vm.isGearSetupExpanded {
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
                }
                if vm.layout.buttonMode == .fourB {
                    Divider().frame(height: 16)
                    Button("DFJK") {
                        vm.applyFourBKeyPreset([2, 3, 38, 40], label: "D F J K")
                    }
                    .controlSize(.small)
                    .disabled(vm.isMeasuring)
                    Button("DFKL") {
                        vm.applyFourBKeyPreset([2, 3, 40, 37], label: "D F K L")
                    }
                    .controlSize(.small)
                    .disabled(vm.isMeasuring)
                }
                Spacer()
                Button("게임 화면 스냅샷 가져오기") {
                    vm.captureSnapshot()
                }
                .disabled(vm.isMeasuring)

                Button("기어 + 판정선 자동 감지") {
                    vm.autoDetectGearBounds()
                }
                .disabled(vm.snapshot == nil || vm.isMeasuring)
            }

            // Interactive Visual Preview with Gear Overlay + Judgment Line
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                ZStack(alignment: .topLeading) {
                    if let cg = vm.snapshot?.image {
                        Image(nsImage: NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
                            .resizable()
                            .frame(width: w, height: h)
                    } else {
                        ZStack {
                            Color.black.opacity(0.75)
                            VStack(spacing: 6) {
                                Image(systemName: "photo.on.rectangle.angled")
                                    .font(.title)
                                    .foregroundStyle(.secondary)
                                Text("게임을 켜고 곡 플레이 화면(일시정지 가능)에서 '게임 화면 스냅샷 가져오기'를 누르면\n실제 기어 위에 판정선과 레인 위치를 정확히 맞출 수 있습니다.")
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

                    // Scan Zone Band (where notes are tracked cleanly above MAX 100%)
                    let scanTopY = judgeY - gearH * 0.58
                    let scanBotY = judgeY - gearH * 0.22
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

            // Precision Geometry Sliders
            HStack(spacing: 16) {
                sliderField("기어 왼쪽 끝", value: Binding(
                    get: { vm.layout.gearLeft },
                    set: { vm.layout.gearLeft = min($0, vm.layout.gearRight - 0.10); vm.saveLayout() }
                ), range: 0.02...0.80)

                sliderField("기어 오른쪽 끝", value: Binding(
                    get: { vm.layout.gearRight },
                    set: { vm.layout.gearRight = max($0, vm.layout.gearLeft + 0.10); vm.saveLayout() }
                ), range: 0.20...0.98)

                sliderField("노란 판정선 높이", value: Binding(
                    get: { vm.layout.judgmentLineY },
                    set: {
                        if abs($0 - vm.layout.judgmentLineY) >= 0.002 {
                            vm.layout.calibratedCaptureZeroBiasMs = nil
                        }
                        vm.layout.judgmentLineY = $0
                        vm.layout.isConfigured = true
                        vm.saveLayout()
                    }
                ), range: 0.45...0.94)
            }
            .disabled(vm.isMeasuring)
            } // end if vm.isGearSetupExpanded
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func sliderField(_ label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.1f%%", value.wrappedValue * 100))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }

    private func formatSigned(_ n: Int) -> String {
        n > 0 ? "+\(n)" : "\(n)"
    }
}
