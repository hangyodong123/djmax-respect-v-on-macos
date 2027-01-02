import Foundation

/// Supported DJMAX RESPECT V judgment window presets (100% half-window in ms).
public enum SyncJudgmentWindow: String, Codable, CaseIterable, Sendable, Identifiable {
    case normal = "normal"
    case hard = "hard"
    case max = "max"

    public var id: String { rawValue }

    /// Exact MAX 100% half-window in ms (`Normal: 125/3`, `Hard: 87.5/3`, `Max: 62.5/3`).
    public var halfWindowMs: Double {
        switch self {
        case .normal: return 125.0 / 3.0
        case .hard: return 87.5 / 3.0
        case .max: return 62.5 / 3.0
        }
    }

    public var displayName: String {
        switch self {
        case .normal: return "노멀 (±41.7ms)"
        case .hard: return "하드 (±29.2ms)"
        case .max: return "맥스 (±20.8ms)"
        }
    }

    public var shortName: String {
        switch self {
        case .normal: return "노멀"
        case .hard: return "하드"
        case .max: return "맥스"
        }
    }
}

/// Supported DJMAX RESPECT V button modes for precision sync tracking.
public enum SyncButtonMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case fourB = "4B"
    case fiveB = "5B"
    case sixB = "6B"
    case eightB = "8B"

    public var id: String { rawValue }

    public var laneCount: Int {
        switch self {
        case .fourB: return 4
        case .fiveB: return 5
        case .sixB: return 6
        case .eightB: return 6 // 6 main lanes (L/R triggers can be tracked separately if desired)
        }
    }

    public var displayName: String {
        switch self {
        case .fourB: return "4B (4키)"
        case .fiveB: return "5B (5키)"
        case .sixB: return "6B (6키)"
        case .eightB: return "8B (메인 6키)"
        }
    }

    /// Standard DJMAX macOS virtual keyCodes (Carbon HIToolbox kVK_*).
    public var defaultKeyCodes: [UInt16] {
        switch self {
        case .fourB:
            // D(2), F(3), J(38), K(40)
            return [2, 3, 38, 40]
        case .fiveB:
            // S(1), D(2), F(3), K(40), L(37) — with optional secondary center key J(38) on Lane 3
            return [1, 2, 3, 40, 37]
        case .sixB, .eightB:
            // S(1), D(2), F(3), J(38), K(40), L(37)
            return [1, 2, 3, 38, 40, 37]
        }
    }

    /// Optional secondary key bound to the shared center lane (Lane 3) in 5B mode (`J` = keyCode 38).
    public var defaultSecondaryCenterKeyCode: UInt16? {
        switch self {
        case .fiveB: return 38 // J
        default: return nil
        }
    }

    public var defaultKeyLabels: [String] {
        defaultKeyCodes.map { MacKeyCodeMapper.label(for: $0) }
    }
}

/// Maps macOS Carbon virtual key codes to readable labels for lane configuration.
public enum MacKeyCodeMapper {
    private static let table: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
        8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
        16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
        23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L",
        38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "N", 46: "M", 47: ".", 48: "Tab", 49: "Space", 50: "`",
        56: "LShift", 60: "RShift", 59: "LCtrl", 62: "RCtrl",
        58: "LOpt", 61: "ROpt", 123: "←", 124: "→", 125: "↓", 126: "↑"
    ]

    public static func label(for keyCode: UInt16) -> String {
        table[keyCode] ?? "Key(\(keyCode))"
    }
}

/// Only the optical reference and its line belong to a display. Lane keys,
/// button mode and horizontal gear bounds remain shared across displays.
private struct DisplayCalibration: Codable, Sendable, Equatable {
    let judgmentLineY: Double
    let confirmed: Bool
    let biasMs: Double?
    let calibratedLineY: Double?
    let windowAspect: Double?
    var environment: String?
    let ciHalfWidthMs: Double?
    let manual: Bool?

    init(_ layout: GearLayoutConfig) {
        judgmentLineY = layout.judgmentLineY
        confirmed = layout.hasConfirmedJudgmentLine
        biasMs = layout.calibratedCaptureZeroBiasMs
        calibratedLineY = layout.calibratedJudgmentLineY
        windowAspect = layout.calibratedWindowAspect
        environment = layout.calibratedEnvSignature
        ciHalfWidthMs = layout.calibratedCaptureZeroBiasCIHalfWidthMs
        manual = layout.calibratedZeroBiasManualLock
    }

    func apply(to layout: inout GearLayoutConfig, displayKey: String) {
        layout.judgmentLineY = judgmentLineY
        layout.isJudgmentLineConfirmed = confirmed
        layout.calibratedCaptureZeroBiasMs = biasMs
        layout.calibratedDisplayKey = biasMs == nil ? nil : displayKey
        layout.calibratedJudgmentLineY = calibratedLineY
        layout.calibratedWindowAspect = windowAspect
        layout.calibratedEnvSignature = environment
        layout.calibratedCaptureZeroBiasCIHalfWidthMs = ciHalfWidthMs
        layout.calibratedZeroBiasManualLock = manual
    }
}

/// Normalized (0.0...1.0) geometry of the DJMAX play gear and judgment line inside the captured game window.
/// Storing normalized coordinates ensures layout survives 1x/2x Retina scaling and window resizing cleanly.
public struct GearLayoutConfig: Codable, Sendable, Equatable {
    public var buttonMode: SyncButtonMode
    /// Left X edge of the play lanes (0.0...1.0 of captured window width).
    public var gearLeft: Double
    /// Right X edge of the play lanes (0.0...1.0 of captured window width).
    public var gearRight: Double
    /// Top Y edge of the visible gear area (0.0...1.0, 0 = top of window).
    public var gearTop: Double
    /// Exact Y coordinate of the judgment line center (0.0...1.0, 0 = top of window).
    public var judgmentLineY: Double
    /// Mapped macOS virtual key codes per lane (`count == buttonMode.laneCount`).
    public var laneKeyCodes: [UInt16]
    /// Optional secondary key code for the shared center lane (Lane 3 / index 2) in 5B mode (e.g., `F` + `J`).
    public var secondaryCenterKeyCode: UInt16?
    /// Locked capture-to-game zero-point bias (ms) learned from FAST/SLOW ML calibration or manual reference lock.
    /// Shared across audio devices for the selected display and refresh rate.
    public var calibratedCaptureZeroBiasMs: Double?
    /// Exact `judgmentLineY` when `calibratedCaptureZeroBiasMs` was locked, so even slow slider drags detect total drift.
    public var calibratedJudgmentLineY: Double?
    /// Display key (hardware identity or legacy name, plus refresh rate) where `calibratedCaptureZeroBiasMs` was calibrated.
    public var calibratedDisplayKey: String?
    /// Game window aspect ratio (`width / height`) when `calibratedCaptureZeroBiasMs` was calibrated.
    public var calibratedWindowAspect: Double?
    /// Whether the user has already verified/configured their gear & key layout at least once.
    public var isConfigured: Bool?
    /// Selected DJMAX judgment window (`Normal ±41.7ms`, `Hard ±29.2ms`, `Max ±20.8ms`). Defaults to `.normal`.
    public var judgmentWindow: SyncJudgmentWindow?
    /// Display/refresh/FPS/window-size signature captured when `calibratedCaptureZeroBiasMs` was locked,
    /// used to alert the user when monitor/resolution/FPS cap changes may shift capture latency (`B_0`).
    public var calibratedEnvSignature: String?
    /// 95% confidence interval half-width (ms) recorded when `calibratedCaptureZeroBiasMs` was solved via Step 1 ML.
    public var calibratedCaptureZeroBiasCIHalfWidthMs: Double?
    /// True when `calibratedCaptureZeroBiasMs` was locked manually without verified two-sided FAST/SLOW boundaries.
    public var calibratedZeroBiasManualLock: Bool?
    /// Explicit judgment-line confirmation flag. `nil` on legacy configs saved before this field existed.
    public var isJudgmentLineConfirmed: Bool?

    // Optional for legacy JSON. The top-level calibration fields remain a
    // projection of the currently selected screen for older app versions.
    fileprivate var displayCalibrations: [String: DisplayCalibration]?
    public fileprivate(set) var selectedDisplayKey: String?

    public static func displayKey(name: String, refreshHz: Int, uid: String? = nil) -> String {
        let identity = uid.map { "display:" + $0 } ?? name
        return "\(identity)|\(refreshHz)Hz"
    }

    fileprivate var legacyDisplayKey: String? {
        if let key = calibratedDisplayKey, !key.isEmpty { return key }
        guard let signature = calibratedEnvSignature else { return nil }
        let parts = signature.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count >= 4 else { return nil }
        return parts.dropLast(2).joined(separator: "|")
    }

    fileprivate mutating func importLegacyCalibration() {
        guard displayCalibrations == nil else { return }
        displayCalibrations = [:]
        if let key = legacyDisplayKey {
            let legacy = DisplayCalibration(self)
            displayCalibrations?[key] = legacy
        }
    }

    fileprivate mutating func selectDisplay(_ key: String) {
        // A legacy value with no display identity can only be adopted once,
        // as an unverified reference. Never infer B₀ from a timing profile.
        let unassigned = displayCalibrations == nil && legacyDisplayKey == nil && calibratedCaptureZeroBiasMs != nil
        importLegacyCalibration()
        selectedDisplayKey = key
        if let saved = displayCalibrations?[key] {
            saved.apply(to: &self, displayKey: key)
        } else if unassigned {
            calibratedDisplayKey = key
            calibratedZeroBiasManualLock = true
        } else {
            clearCalibrationPreservingJudgmentLine()
            // A different screen's Y is only a starting point for the slider.
            if displayCalibrations?.isEmpty == false { isJudgmentLineConfirmed = false }
        }
    }

    public init(
        buttonMode: SyncButtonMode = .fourB,
        gearLeft: Double = 0.31,
        gearRight: Double = 0.69,
        gearTop: Double = 0.05,
        judgmentLineY: Double = 0.725,
        laneKeyCodes: [UInt16]? = nil,
        secondaryCenterKeyCode: UInt16? = nil,
        calibratedCaptureZeroBiasMs: Double? = nil,
        calibratedJudgmentLineY: Double? = nil,
        calibratedDisplayKey: String? = nil,
        calibratedWindowAspect: Double? = nil,
        isConfigured: Bool? = nil,
        judgmentWindow: SyncJudgmentWindow? = nil,
        calibratedEnvSignature: String? = nil,
        calibratedCaptureZeroBiasCIHalfWidthMs: Double? = nil,
        calibratedZeroBiasManualLock: Bool? = nil,
        isJudgmentLineConfirmed: Bool? = nil
    ) {
        self.buttonMode = buttonMode
        self.gearLeft = gearLeft
        self.gearRight = gearRight
        self.gearTop = gearTop
        self.judgmentLineY = judgmentLineY
        let resolvedKeys = laneKeyCodes ?? buttonMode.defaultKeyCodes
        self.laneKeyCodes = resolvedKeys
        if let explicitAlt = secondaryCenterKeyCode {
            self.secondaryCenterKeyCode = explicitAlt
        } else if laneKeyCodes == nil {
            self.secondaryCenterKeyCode = buttonMode.defaultSecondaryCenterKeyCode
        } else {
            self.secondaryCenterKeyCode = nil
        }
        self.calibratedCaptureZeroBiasMs = calibratedCaptureZeroBiasMs
        self.calibratedJudgmentLineY = calibratedJudgmentLineY
        self.calibratedDisplayKey = calibratedDisplayKey
        self.calibratedWindowAspect = calibratedWindowAspect
        self.isConfigured = isConfigured
        self.judgmentWindow = judgmentWindow
        self.calibratedEnvSignature = calibratedEnvSignature
        self.calibratedCaptureZeroBiasCIHalfWidthMs = calibratedCaptureZeroBiasCIHalfWidthMs
        self.calibratedZeroBiasManualLock = calibratedZeroBiasManualLock
        self.isJudgmentLineConfirmed = isJudgmentLineConfirmed
    }

    public static func makeCalibrationEnvSignature(
        displayName: String,
        displayRefreshHz: Int,
        displayUID: String? = nil,
        targetRefreshRate: Int,
        windowSize: (width: Int, height: Int)?
    ) -> String {
        let sizePart = windowSize.map { "\($0.width)x\($0.height)" } ?? "unknown"
        return "\(displayKey(name: displayName, refreshHz: displayRefreshHz, uid: displayUID))|fps\(targetRefreshRate)|\(sizePart)"
    }

    /// Returns a human-readable mismatch reason if display, refresh rate, FPS cap, or known window size
    /// changed since `B_0` was calibrated; returns `nil` when unchanged or no signature was recorded yet.
    public static func calibrationEnvMismatchReason(
        savedSignature: String?,
        displayName: String,
        displayRefreshHz: Int,
        displayUID: String? = nil,
        targetRefreshRate: Int,
        windowSize: (width: Int, height: Int)?
    ) -> String? {
        guard let saved = savedSignature, !saved.isEmpty else { return nil }
        let parts = saved.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4 else { return nil }
        let savedDisplay = parts.dropLast(3).joined(separator: "|")
        let savedHz = parts[parts.count - 3]
        let savedFPS = parts[parts.count - 2]
        let savedSize = parts[parts.count - 1]

        let curHz = "\(displayRefreshHz)Hz"
        let curFPS = "fps\(targetRefreshRate)"
        var diffs: [String] = []
        if savedDisplay + "|" + savedHz != displayKey(name: displayName, refreshHz: displayRefreshHz, uid: displayUID) {
            let previous = savedDisplay.hasPrefix("display:") ? "이전 화면" : savedDisplay
            diffs.append("모니터/주사율(\(previous) \(savedHz) → \(displayName) \(curHz))")
        }
        if savedFPS != curFPS {
            let oldLabel = savedFPS == "fps0" ? "제한 없음" : savedFPS.replacingOccurrences(of: "fps", with: "") + "Hz"
            let newLabel = targetRefreshRate == 0 ? "제한 없음" : "\(targetRefreshRate)Hz"
            diffs.append("프레임 제한(\(oldLabel) → \(newLabel))")
        }
        if let ws = windowSize {
            let curSize = "\(ws.width)x\(ws.height)"
            if savedSize != "unknown" && savedSize != curSize {
                diffs.append("창 해상도(\(savedSize) → \(curSize))")
            }
        }
        return diffs.isEmpty ? nil : diffs.joined(separator: " · ")
    }

    public var activeJudgmentWindow: SyncJudgmentWindow {
        judgmentWindow ?? .normal
    }

    /// Complete keyCode -> laneIndex map, including the optional 5B secondary center key (Lane 3 / index 2).
    public var effectiveKeyCodeToLaneMap: [UInt16: Int] {
        var map: [UInt16: Int] = [:]
        for (idx, code) in laneKeyCodes.enumerated() {
            map[code] = idx
        }
        if buttonMode == .fiveB, let alt = secondaryCenterKeyCode, map[alt] == nil, laneKeyCodes.count >= 3 {
            map[alt] = 2
        }
        return map
    }

    /// Whether the yellow judgment-line height has been explicitly confirmed via multi-frame consensus,
    /// manual slider adjustment, or a previously calibrated `B₀` / calibrated judgment line record.
    /// Intentionally does NOT infer confirmation solely from `isConfigured` (which legacy key presets also set).
    public var hasConfirmedJudgmentLine: Bool {
        if let isJudgmentLineConfirmed { return isJudgmentLineConfirmed }
        return calibratedCaptureZeroBiasMs != nil || calibratedJudgmentLineY != nil
    }

    public mutating func clearCalibrationPreservingJudgmentLine() {
        // Resolve legacy confirmation while its only evidence (the old B₀) still exists.
        isJudgmentLineConfirmed = hasConfirmedJudgmentLine
        calibratedCaptureZeroBiasMs = nil
        calibratedCaptureZeroBiasCIHalfWidthMs = nil
        calibratedZeroBiasManualLock = nil
        calibratedJudgmentLineY = nil
        calibratedDisplayKey = nil
        calibratedWindowAspect = nil
        calibratedEnvSignature = nil
    }

    public var hasBeenConfigured: Bool {
        guard hasConfirmedJudgmentLine else { return false }
        if let isConfigured { return isConfigured }
        return calibratedCaptureZeroBiasMs != nil || abs(gearLeft - 0.31) > 0.005 || abs(gearRight - 0.69) > 0.005
    }

    public var isValid: Bool {
        // Also validate the selected display's stored calibration. In particular
        // a negative confidence width must never pass the verification check.
        if let bias = calibratedCaptureZeroBiasMs, Int(exactly: bias.rounded()) == nil { return false }
        if let width = calibratedCaptureZeroBiasCIHalfWidthMs, !width.isFinite || width < 0 { return false }
        if let aspect = calibratedWindowAspect, !aspect.isFinite || aspect <= 0 { return false }
        if let line = calibratedJudgmentLineY, !(line > gearTop + 0.25 && line <= 0.96) { return false }
        let altKeyValid: Bool = {
            guard buttonMode == .fiveB, let alt = secondaryCenterKeyCode else { return true }
            return !laneKeyCodes.contains(alt)
        }()
        return gearLeft >= 0.0
            && gearRight <= 1.0
            && gearRight > gearLeft + 0.08
            && gearTop >= 0.0
            && gearTop < 0.70
            && judgmentLineY > gearTop + 0.25
            && judgmentLineY <= 0.96
            && laneKeyCodes.count == buttonMode.laneCount
            && Set(laneKeyCodes).count == laneKeyCodes.count
            && altKeyValid
    }
}

/// Confirmed per-device sync calibration profile remembered across Audio Output + Display setups.
public struct DeviceSyncProfile: Codable, Sendable, Equatable, Identifiable {
    public var id: String {
        Self.makeProfileKey(
            audioDeviceName: audioDeviceName,
            audioDeviceUID: audioDeviceUID,
            audioBackend: audioBackend,
            displayName: displayName,
            displayRefreshHz: displayRefreshHz,
            displayUID: displayUID
        )
    }

    public let audioDeviceName: String
    /// Optional persistent CoreAudio hardware UID (`kAudioDevicePropertyDeviceUID`) distinguishing identical names.
    public let audioDeviceUID: String?
    /// Optional audio backend identifier (`macCoreASIO` vs `tunedCoreAudioWASAPI`). `nil` = legacy ASIO default.
    public let audioBackend: String?
    /// Latency calculation version (`nil` = legacy v1 `fixed + period`, `2` = v2 driver-aligned `fixed + hw + queue`).
    public let latencyModelVersion: Int?
    public let displayName: String
    public let displayRefreshHz: Int
    public fileprivate(set) var displayUID: String?
    /// Effective CoreAudio hardware output latency (device + stream + safety + active buffer/queue) in ms.
    public var measuredAudioLatencyMs: Double
    /// Confirmed in-game `판정 타이밍 조절` integer (1 step = 1 ms; positive compensates FAST).
    public var judgmentTiming: Int
    /// Confirmed in-game `노트 출력 타이밍 조절` (ms, default 0).
    public var noteOutputTimingMs: Int
    /// Learned capture-to-game zero-point bias (ms) from Vision FAST/SLOW cross-calibration.
    public var captureZeroBiasMs: Double
    /// Whether this saved timing was measured under a verified tight-CI Step-1 `B₀` (`false` = unverified legacy/manual/env-mismatch).
    public var isBaselineVerified: Bool?
    /// Independent of the quality of the display calibration. Old files have no source.
    public enum TimingSource: String, Codable, Sendable { case measured, manual, converted }
    public var timingSource: TimingSource?

    package var isProvisionalTiming: Bool {
        timingSource == .converted || isBaselineVerified == false
    }

    private var sourceRank: Int {
        switch timingSource {
        case .measured: return 3
        case nil where (lastSampleCount ?? 0) > 0: return 2
        case .manual, nil: return 1
        case .converted: return 0
        }
    }

    fileprivate static func preferredReference(_ a: Self, _ b: Self) -> Bool {
        func quality(_ value: Bool?) -> Int { value == true ? 2 : value == nil ? 1 : 0 }
        let aq = quality(a.isBaselineVerified), bq = quality(b.isBaselineVerified)
        if aq != bq { return aq > bq }
        if a.sourceRank != b.sourceRank { return a.sourceRank > b.sourceRank }
        return a.updatedAt > b.updatedAt
    }
    public var lastMeasuredMeanMs: Double?
    public var lastMeasuredJitterMs: Double?
    public var lastSampleCount: Int?
    public var updatedAt: Date

    public init(
        audioDeviceName: String,
        audioDeviceUID: String? = nil,
        audioBackend: String? = nil,
        latencyModelVersion: Int? = nil,
        displayName: String,
        displayRefreshHz: Int,
        displayUID: String? = nil,
        measuredAudioLatencyMs: Double,
        judgmentTiming: Int,
        noteOutputTimingMs: Int = 0,
        captureZeroBiasMs: Double = 0.0,
        isBaselineVerified: Bool? = nil,
        timingSource: TimingSource? = nil,
        lastMeasuredMeanMs: Double? = nil,
        lastMeasuredJitterMs: Double? = nil,
        lastSampleCount: Int? = nil,
        updatedAt: Date = Date()
    ) {
        self.audioDeviceName = audioDeviceName
        self.audioDeviceUID = audioDeviceUID
        self.audioBackend = audioBackend
        self.latencyModelVersion = latencyModelVersion
        self.displayName = displayName
        self.displayRefreshHz = displayRefreshHz
        self.displayUID = displayUID
        self.measuredAudioLatencyMs = measuredAudioLatencyMs
        self.judgmentTiming = judgmentTiming
        self.noteOutputTimingMs = noteOutputTimingMs
        self.captureZeroBiasMs = captureZeroBiasMs
        self.isBaselineVerified = isBaselineVerified
        self.timingSource = timingSource
        self.lastMeasuredMeanMs = lastMeasuredMeanMs
        self.lastMeasuredJitterMs = lastMeasuredJitterMs
        self.lastSampleCount = lastSampleCount
        self.updatedAt = updatedAt
    }

    public static func makeProfileKey(
        audioDeviceName: String,
        audioDeviceUID: String? = nil,
        audioBackend: String? = nil,
        displayName: String,
        displayRefreshHz: Int,
        displayUID: String? = nil
    ) -> String {
        let key = GearLayoutConfig.displayKey(name: displayName, refreshHz: displayRefreshHz, uid: displayUID)
        let backendSuffix: String = {
            if let backend = audioBackend, !backend.isEmpty, backend != AudioBackendMode.macCoreASIO.rawValue {
                return "|\(backend)"
            }
            return ""
        }()
        // When a persistent CoreAudio hardware UID is present, use it as the canonical identity
        // so renaming an audio device (e.g. Bluetooth / USB DAC rename) updates in place without duplicates!
        if let uid = audioDeviceUID, !uid.isEmpty {
            return "uid:\(uid)|\(key)\(backendSuffix)"
        }
        return "\(audioDeviceName)|\(key)\(backendSuffix)"
    }

    /// Legacy key without UID/backend suffix for seamless backward-compatible matching of pre-v2 saved profiles.
    public var legacyProfileKey: String {
        Self.makeProfileKey(audioDeviceName: audioDeviceName, displayName: displayName,
                            displayRefreshHz: displayRefreshHz, displayUID: displayUID)
    }
}

/// Two starting points for an output without a matching timing profile.
/// Neither value reads or writes the game's settings.
package struct AudioTimingChoices: Equatable, Sendable {
    package let source: String
    package let original: Int
    package let converted: Int
    package let deltaMs: Double
    package let isProvisional: Bool

    package var summary: String {
        String(format: "새 출력 · 기존 %+d / 오디오 환산 %+d (지연 차이 %+.1fms)", original, converted, deltaMs)
    }
}

/// Result of resolving the recommended in-game judgment timing for the currently connected Audio + Display pair.
public enum DeviceSyncRecommendation: Sendable, Equatable {
    case exactSaved(DeviceSyncProfile)
    case convertedFromReference(
        recommendedJudgmentTiming: Int,
        referenceProfile: DeviceSyncProfile,
        audioLatencyDeltaMs: Double,
        currentAudioLatencyMs: Double,
        displayMatched: Bool
    )
    case uncalibrated(currentAudioLatencyMs: Double)

    // Keep the existing buffer and display recommendations for the same output.
    // Older records without an audio UID use the same name fallback as exactProfile.
    package func optionsForNewOutput(name: String, uid: String?) -> AudioTimingChoices? {
        guard case let .convertedFromReference(timing, ref, delta, _, matched) = self else { return nil }
        if let refID = ref.audioDeviceUID, let uid {
            guard refID != uid else { return nil }
        } else if ref.audioDeviceName == name {
            return nil
        }
        return AudioTimingChoices(source: ref.audioDeviceName, original: ref.judgmentTiming,
                                  converted: timing, deltaMs: delta, isProvisional: !matched)
    }

    public var suggestedJudgmentTiming: Int? {
        switch self {
        case .exactSaved(let p): return p.judgmentTiming
        case .convertedFromReference(let timing, _, _, _, _): return timing
        case .uncalibrated: return nil
        }
    }

    public var summaryBadgeText: String {
        switch self {
        case .exactSaved(let p):
            let sign = p.judgmentTiming > 0 ? "+\(p.judgmentTiming)" : "\(p.judgmentTiming)"
            if p.timingSource == .converted {
                return "저장된 환산값: 판정 타이밍 \(sign) (직접 측정 권장)"
            }
            if p.isBaselineVerified == false {
                return "임시 저장된 영점: 판정 타이밍 \(sign) (미검증 B₀ · 1단계 재교정 권장)"
            }
            return "저장된 영점: 판정 타이밍 \(sign)"
        case .convertedFromReference(let timing, let ref, let deltaMs, _, let displayMatched):
            let sign = timing > 0 ? "+\(timing)" : "\(timing)"
            let deltaStr = String(format: "%+.1fms", deltaMs)
            if ref.timingSource == .converted {
                return "임시 환산: 판정 타이밍 \(sign) (저장된 환산값 기준 · 직접 측정 권장)"
            }
            if ref.isBaselineVerified == false {
                return "임시 환산: 판정 타이밍 \(sign) (미검증 B₀ 프로필 기준 · 오디오 \(deltaStr), 1단계 재교정 권장)"
            }
            if ref.isBaselineVerified == nil {
                return "임시 환산: 판정 타이밍 \(sign) (검증 기록 없는 프로필 기준 · 오디오 \(deltaStr), 1단계 재교정 권장)"
            }
            if displayMatched {
                return "자동 환산 추천: 판정 타이밍 \(sign) (\(ref.audioDeviceName) 대비 오디오 \(deltaStr))"
            } else {
                return "임시 환산: 판정 타이밍 \(sign) (오디오 \(deltaStr), 디스플레이·환경 변경으로 재측정 권장)"
            }
        case .uncalibrated:
            return "이 장치의 영점 미측정 (정밀 측정 1회로 자동 기억)"
        }
    }
}

/// Manages persistence and exact 1ms-unit CoreAudio latency conversion for per-device sync profiles.
public struct SyncProfileStore {
    public static var profilesFileURL: URL {
        LauncherPaths.appSupportURL.appendingPathComponent("sync-profiles.json")
    }

    public static var gearLayoutFileURL: URL {
        LauncherPaths.appSupportURL.appendingPathComponent("sync-gear-layout.json")
    }

    public static func loadProfiles(from url: URL = profilesFileURL) -> [DeviceSyncProfile] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([DeviceSyncProfile].self, from: data) else {
            return []
        }
        return decoded
    }

    public static func saveProfiles(_ profiles: [DeviceSyncProfile], to url: URL = profilesFileURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(profiles)
        try data.write(to: url, options: .atomic)
    }

    // The panel can remain open during display migration or another edit.
    // Never replace the whole file with an earlier UI snapshot when deleting one row.
    package static func deleteProfile(_ profile: DeviceSyncProfile, at url: URL = profilesFileURL) throws -> [DeviceSyncProfile] {
        var all = try JSONDecoder().decode([DeviceSyncProfile].self, from: Data(contentsOf: url))
        guard let index = all.firstIndex(of: profile) else {
            throw CocoaError(.fileWriteFileExists, userInfo: [
                NSLocalizedDescriptionKey: "프로필이 변경되었습니다. 영점 조절기를 다시 열어 확인해 주세요."
            ])
        }
        all.remove(at: index)
        try saveProfiles(all, to: url)
        return all
    }

    public static func upsertProfile(_ profile: DeviceSyncProfile, at url: URL = profilesFileURL) throws -> [DeviceSyncProfile] {
        var all = FileManager.default.fileExists(atPath: url.path)
            ? try JSONDecoder().decode([DeviceSyncProfile].self, from: Data(contentsOf: url)) : []
        let profileBackend = profile.audioBackend ?? AudioBackendMode.macCoreASIO.rawValue
        // Deduplicate any existing rows sharing the same canonical key (including legacy renamed same-UID rows)
        if let firstIdx = all.firstIndex(where: { $0.id == profile.id }) {
            all[firstIdx] = profile
            var seenFirst = false
            all.removeAll { existing in
                guard existing.id == profile.id else { return false }
                if !seenFirst {
                    seenFirst = true
                    return false
                }
                return true
            }
        } else if let legacyIdx = all.firstIndex(where: {
            $0.audioDeviceUID == nil
                && ($0.audioBackend ?? AudioBackendMode.macCoreASIO.rawValue) == profileBackend
                && $0.legacyProfileKey == profile.legacyProfileKey
        }) {
            // Smoothly upgrade legacy pre-UID profile in place instead of creating a duplicate row
            all[legacyIdx] = profile
        } else {
            all.append(profile)
        }
        try saveProfiles(all, to: url)
        return all
    }

    public static func loadGearLayout(
        forDisplayKey key: String? = nil, from url: URL = gearLayoutFileURL
    ) -> GearLayoutConfig {
        var layout = GearLayoutConfig()
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(GearLayoutConfig.self, from: data) {
            layout = decoded
        }
        if let key { layout.selectDisplay(key) }
        // The top-level fields are just the last screen's projection. Validate
        // after selection so one broken record cannot affect a healthy screen.
        if !layout.isValid {
            layout.clearCalibrationPreservingJudgmentLine()
            layout.isJudgmentLineConfirmed = false
            layout.judgmentLineY = GearLayoutConfig().judgmentLineY
            if !layout.isValid {
                layout = GearLayoutConfig()
                if let key { layout.selectDisplay(key) }
            }
        }
        return layout
    }

    public static func saveGearLayout(_ layout: GearLayoutConfig, to url: URL = gearLayoutFileURL) throws {
        var stored = layout
        if let key = layout.selectedDisplayKey {
            // Reload the other screens from disk so a second launcher window
            // cannot overwrite a newer calibration with its stale copy.
            if FileManager.default.fileExists(atPath: url.path) {
                var existing = try JSONDecoder().decode(GearLayoutConfig.self, from: Data(contentsOf: url))
                existing.importLegacyCalibration()
                stored.displayCalibrations = existing.displayCalibrations
            }
            guard layout.isValid, layout.calibratedDisplayKey == key ||
                    (layout.calibratedDisplayKey == nil && layout.calibratedCaptureZeroBiasMs == nil) else {
                throw LiveSyncError.invalidGearLayout("기어 설정 또는 교정 모니터가 현재 화면과 일치하지 않습니다.")
            }
            stored.displayCalibrations?[key] = DisplayCalibration(layout)
        }
        try writeGearLayout(stored, to: url)
    }

    private static func writeGearLayout(_ stored: GearLayoutConfig, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(stored)
        try data.write(to: url, options: .atomic)
    }

    /// Legacy v1 audio output latency (`fixed + bufferFrames`), used strictly for apples-to-apples
    /// comparison against pre-v2 saved profiles so existing profiles never drift when buffer matches,
    /// while detecting hardware-forced buffer overrides when `useObservedBuffer == true`!
    public static func legacyAudioLatencyMs(
        telemetry: AudioDeviceTelemetry,
        targetBufferFrames: UInt32,
        useObservedBuffer: Bool = false
    ) -> Double {
        let rate = max(telemetry.sampleRateHz, 44_100.0)
        let effectiveBuf: UInt32 = (useObservedBuffer && telemetry.bufferFrameSize >= 16)
            ? telemetry.bufferFrameSize
            : targetBufferFrames
        let totalFrames = telemetry.fixedLatencyFrames + Double(effectiveBuf)
        return (totalFrames / rate) * 1000.0
    }

    /// Driver-aligned effective audio output latency (v2, ms):
    /// - Clamps requested buffer size to the device's actual CoreAudio min/max range, or uses the actual
    ///   observed CoreAudio HAL `telemetry.bufferFrameSize` when `useObservedBuffer == true` (active game session,
    ///   catching hardware/DACs that force a larger buffer like 256 when 64 was requested!).
    /// - For `MacCoreASIO`, matches `unix_coreaudio.c` (`fixed + effectiveHW + max(64, period, effectiveHW)`),
    ///   eliminating conversion discrepancies when switching buffers or when hardware overrides buffer size.
    /// - For `WASAPI`, uses `fixed + effectiveHW`.
    public static func effectiveAudioLatencyMs(
        telemetry: AudioDeviceTelemetry,
        targetBufferFrames: UInt32,
        audioBackend: AudioBackendMode = .macCoreASIO,
        useObservedBuffer: Bool = false
    ) -> Double {
        let rate = max(telemetry.sampleRateHz, 44_100.0)
        let minBuf = max(UInt32(16), telemetry.minBufferFrameSize)
        let maxBuf = max(minBuf, telemetry.maxBufferFrameSize)
        let clampedRequested = min(max(targetBufferFrames, minBuf), maxBuf)
        let effectiveHW: UInt32 = (useObservedBuffer && telemetry.bufferFrameSize >= 16)
            ? telemetry.bufferFrameSize
            : clampedRequested
        var totalFrames = telemetry.fixedLatencyFrames + Double(effectiveHW)
        if audioBackend == .macCoreASIO {
            let queueTarget = max(UInt32(64), max(targetBufferFrames, effectiveHW))
            totalFrames += Double(queueTarget)
        }
        return totalFrames / rate * 1000.0
    }

    public static func exactProfile(
        profiles: [DeviceSyncProfile], audioDeviceName: String, audioDeviceUID: String?,
        audioBackend: AudioBackendMode, displayName: String, displayRefreshHz: Int, displayUID: String?
    ) -> DeviceSyncProfile? {
        let target = DeviceSyncProfile.makeProfileKey(audioDeviceName: audioDeviceName, audioDeviceUID: audioDeviceUID,
            audioBackend: audioBackend.rawValue, displayName: displayName, displayRefreshHz: displayRefreshHz, displayUID: displayUID)
        let legacy = DeviceSyncProfile.makeProfileKey(audioDeviceName: audioDeviceName,
            displayName: displayName, displayRefreshHz: displayRefreshHz, displayUID: displayUID)
        return profiles.filter { $0.id == target }.max { $0.updatedAt < $1.updatedAt }
            ?? profiles.filter {
                $0.audioDeviceUID == nil && ($0.audioBackend ?? AudioBackendMode.macCoreASIO.rawValue) == audioBackend.rawValue
                    && $0.legacyProfileKey == legacy
            }.max { $0.updatedAt < $1.updatedAt }
    }

    /// Bind a name-only record just once. When two identical screens are
    /// already present we cannot tell which one owns pre-upgrade measurements.
    public static func bindLegacyDisplays(_ screens: [MonitorIdentity],
                                         gearURL: URL = gearLayoutFileURL, profilesURL: URL = profilesFileURL) throws {
        let unique = Dictionary(grouping: screens, by: \.name).compactMapValues { group in
            group.count == 1 ? group[0].uid : nil
        }
        guard !unique.isEmpty else { return }
        if FileManager.default.fileExists(atPath: gearURL.path) {
            var layout = try JSONDecoder().decode(GearLayoutConfig.self, from: Data(contentsOf: gearURL))
            layout.importLegacyCalibration()
            let records = layout.displayCalibrations ?? [:]
            for (old, var record) in records {
                guard let separator = old.lastIndex(of: "|"), let uid = unique[String(old[..<separator])] else { continue }
                let key = "display:" + uid + old[separator...]
                guard layout.displayCalibrations?[key] == nil else { continue }
                if let signature = record.environment, signature.hasPrefix(old + "|") {
                    record.environment = key + signature.dropFirst(old.count)
                }
                layout.displayCalibrations?[old] = nil
                layout.displayCalibrations?[key] = record
                if layout.selectedDisplayKey == old || (layout.selectedDisplayKey == nil && layout.legacyDisplayKey == old) {
                    layout.selectedDisplayKey = key
                    record.apply(to: &layout, displayKey: key)
                }
            }
            if records != layout.displayCalibrations {
                try writeGearLayout(layout, to: gearURL)
            }
        }
        if FileManager.default.fileExists(atPath: profilesURL.path) {
            var profiles = try JSONDecoder().decode([DeviceSyncProfile].self, from: Data(contentsOf: profilesURL))
            var ids = Set(profiles.map(\.id))
            var changed = false
            for index in profiles.indices where profiles[index].displayUID == nil {
                var profile = profiles[index]
                guard let uid = unique[profile.displayName] else { continue }
                profile.displayUID = uid
                guard ids.insert(profile.id).inserted else { continue }
                profiles[index] = profile
                changed = true
            }
            if changed { try saveProfiles(profiles, to: profilesURL) }
        }
    }

    /// Resolves either the exact saved sync profile for the current Audio + Display pair,
    /// or converts from the best reference profile using the exact 1 step = 1 ms DJMAX judgment rule.
    public static func resolveRecommendation(
        profiles: [DeviceSyncProfile],
        audioDeviceName: String,
        audioDeviceUID: String? = nil,
        audioBackend: AudioBackendMode = .macCoreASIO,
        currentAudioLatencyMs: Double,
        currentLegacyAudioLatencyMs: Double? = nil,
        isAudioLatencyKnown: Bool = true,
        observedBufferDivergesFromRequested: Bool = false,
        displayName: String,
        displayRefreshHz: Int,
        displayUID: String? = nil
    ) -> DeviceSyncRecommendation {
        let currentBackendRaw = audioBackend.rawValue
        func backendMatches(_ p: DeviceSyncProfile) -> Bool {
            let pBackend = p.audioBackend ?? AudioBackendMode.macCoreASIO.rawValue
            return pBackend == currentBackendRaw
        }
        func latencyForProfileModel(_ p: DeviceSyncProfile) -> Double {
            (p.latencyModelVersion ?? 1) >= 2
                ? currentAudioLatencyMs
                : (currentLegacyAudioLatencyMs ?? currentAudioLatencyMs)
        }

        // JSON can contain a finite Double much larger than Int.max. Ignore
        // invalid inputs without removing any rows from the user's file.
        func validLatency(_ ms: Double) -> Bool { ms >= 0 && Int(exactly: ms.rounded()) != nil }
        let usable = profiles.filter { (-100...100).contains($0.judgmentTiming) && validLatency($0.measuredAudioLatencyMs) }
        func convertedTiming(_ timing: Int, delta: Double) -> Int {
            Int(max(-100, min(100, Double(timing) - delta.rounded())))
        }
        let exact = exactProfile(profiles: usable, audioDeviceName: audioDeviceName, audioDeviceUID: audioDeviceUID,
                                 audioBackend: audioBackend, displayName: displayName, displayRefreshHz: displayRefreshHz,
                                 displayUID: displayUID)
        func sameScreen(_ p: DeviceSyncProfile) -> Bool {
            if let displayUID { return p.displayUID == displayUID }
            return p.displayUID == nil && p.displayName == displayName
        }

        if !isAudioLatencyKnown || !validLatency(currentAudioLatencyMs) ||
            currentLegacyAudioLatencyMs.map(validLatency) == false {
            if let exact {
                return .exactSaved(exact)
            }
            return .uncalibrated(currentAudioLatencyMs: 0.0)
        }

        if let exact {
            let comparableLatency = latencyForProfileModel(exact)
            let bufferDeltaMs = comparableLatency - exact.measuredAudioLatencyMs
            let isExactVerified = exact.isBaselineVerified == true && exact.timingSource != .converted
            // If ASIO buffer size or driver latency changed on the same device (>= 0.5ms), convert automatically!
            if abs(bufferDeltaMs) >= 0.5 {
                let clamped = convertedTiming(exact.judgmentTiming, delta: bufferDeltaMs)
                // If converting a legacy v1 profile across a buffer change where v1 and v2 models diverge,
                // OR converting from a profile without explicit verified B₀ (`nil` or `false`), mark temporary (`displayMatched: false`)!
                let isLegacyModelDivergence = ((exact.latencyModelVersion ?? 1) < 2)
                    && (currentLegacyAudioLatencyMs != nil)
                    && abs(currentAudioLatencyMs - (currentLegacyAudioLatencyMs ?? currentAudioLatencyMs)) >= 0.5
                return .convertedFromReference(
                    recommendedJudgmentTiming: clamped,
                    referenceProfile: exact,
                    audioLatencyDeltaMs: bufferDeltaMs,
                    currentAudioLatencyMs: comparableLatency,
                    displayMatched: !isLegacyModelDivergence && isExactVerified
                )
            }
            // If a legacy v1 profile is queried while the hardware forced a different actual buffer than requested,
            // we cannot verify whether the v1 profile was measured under the forced buffer — mark temporary!
            if (exact.latencyModelVersion ?? 1) < 2 && observedBufferDivergesFromRequested {
                return .convertedFromReference(
                    recommendedJudgmentTiming: exact.judgmentTiming,
                    referenceProfile: exact,
                    audioLatencyDeltaMs: 0.0,
                    currentAudioLatencyMs: currentAudioLatencyMs,
                    displayMatched: false
                )
            }
            return .exactSaved(exact)
        }

        // Preserve exact matches above. Only rank the sources for a new environment.
        let references = usable.sorted(by: DeviceSyncProfile.preferredReference)
        func pickBestReference(matching predicate: (DeviceSyncProfile) -> Bool) -> DeviceSyncProfile? {
            references.first(where: predicate)
        }

        let reference: DeviceSyncProfile? =
            pickBestReference(matching: { sameScreen($0) && $0.displayRefreshHz == displayRefreshHz && backendMatches($0) })
            ?? pickBestReference(matching: { sameScreen($0) && $0.displayRefreshHz == displayRefreshHz })
            ?? pickBestReference(matching: { sameScreen($0) })
            ?? pickBestReference(matching: { $0.displayName != displayName })

        guard let ref = reference else {
            return .uncalibrated(currentAudioLatencyMs: currentAudioLatencyMs)
        }

        // Estimate only. A full conversion assumes that taps shift 1:1 with the
        // reported output delay. A player following visual cues may see no shift.
        let comparableLatency = latencyForProfileModel(ref)
        let deltaMs = comparableLatency - ref.measuredAudioLatencyMs
        let clamped = convertedTiming(ref.judgmentTiming, delta: deltaMs)
        let isLegacyCrossModel = ((ref.latencyModelVersion ?? 1) < 2)
            && (currentLegacyAudioLatencyMs != nil)
            && abs(currentAudioLatencyMs - (currentLegacyAudioLatencyMs ?? currentAudioLatencyMs)) >= 0.5
        let isRefVerified = (ref.isBaselineVerified == true)
        let displayMatched = (sameScreen(ref) && ref.displayRefreshHz == displayRefreshHz && backendMatches(ref))
            && !isLegacyCrossModel
            && isRefVerified && ref.timingSource != .converted
        return .convertedFromReference(
            recommendedJudgmentTiming: clamped,
            referenceProfile: ref,
            audioLatencyDeltaMs: deltaMs,
            currentAudioLatencyMs: comparableLatency,
            displayMatched: displayMatched
        )
    }
}
