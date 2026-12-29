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
    /// Shared across audio devices on this Mac/gear skin so ScreenCaptureKit pipeline lag is permanently canceled.
    public var calibratedCaptureZeroBiasMs: Double?
    /// Exact `judgmentLineY` when `calibratedCaptureZeroBiasMs` was locked, so even slow slider drags detect total drift.
    public var calibratedJudgmentLineY: Double?
    /// Display key (`"<displayName>|<refreshHz>Hz"`) where `calibratedCaptureZeroBiasMs` was calibrated.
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
        calibratedEnvSignature: String? = nil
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
    }

    public static func makeCalibrationEnvSignature(
        displayName: String,
        displayRefreshHz: Int,
        targetRefreshRate: Int,
        windowSize: (width: Int, height: Int)?
    ) -> String {
        let sizePart = windowSize.map { "\($0.width)x\($0.height)" } ?? "unknown"
        return "\(displayName)|\(displayRefreshHz)Hz|fps\(targetRefreshRate)|\(sizePart)"
    }

    /// Returns a human-readable mismatch reason if display, refresh rate, FPS cap, or known window size
    /// changed since `B_0` was calibrated; returns `nil` when unchanged or no signature was recorded yet.
    public static func calibrationEnvMismatchReason(
        savedSignature: String?,
        displayName: String,
        displayRefreshHz: Int,
        targetRefreshRate: Int,
        windowSize: (width: Int, height: Int)?
    ) -> String? {
        guard let saved = savedSignature, !saved.isEmpty else { return nil }
        let parts = saved.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4 else { return nil }
        let savedDisplay = parts[0]
        let savedHz = parts[1]
        let savedFPS = parts[2]
        let savedSize = parts[3]

        let curHz = "\(displayRefreshHz)Hz"
        let curFPS = "fps\(targetRefreshRate)"
        var diffs: [String] = []
        if savedDisplay != displayName || savedHz != curHz {
            diffs.append("모니터/주사율(\(savedDisplay) \(savedHz) → \(displayName) \(curHz))")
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

    public var hasBeenConfigured: Bool {
        if let isConfigured { return isConfigured }
        return calibratedCaptureZeroBiasMs != nil || abs(gearLeft - 0.31) > 0.005 || abs(gearRight - 0.69) > 0.005
    }

    public var isValid: Bool {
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
    public var id: String { Self.makeProfileKey(audioDeviceName: audioDeviceName, displayName: displayName, displayRefreshHz: displayRefreshHz) }

    public let audioDeviceName: String
    public let displayName: String
    public let displayRefreshHz: Int
    /// Effective CoreAudio hardware output latency (device + stream + safety + active ASIO buffer) in ms.
    public var measuredAudioLatencyMs: Double
    /// Confirmed in-game `판정 타이밍 조절` integer (1 step = 1 ms; positive compensates FAST).
    public var judgmentTiming: Int
    /// Confirmed in-game `노트 출력 타이밍 조절` (ms, default 0).
    public var noteOutputTimingMs: Int
    /// Learned capture-to-game zero-point bias (ms) from Vision FAST/SLOW cross-calibration.
    public var captureZeroBiasMs: Double
    public var lastMeasuredMeanMs: Double?
    public var lastMeasuredJitterMs: Double?
    public var lastSampleCount: Int?
    public var updatedAt: Date

    public init(
        audioDeviceName: String,
        displayName: String,
        displayRefreshHz: Int,
        measuredAudioLatencyMs: Double,
        judgmentTiming: Int,
        noteOutputTimingMs: Int = 0,
        captureZeroBiasMs: Double = 0.0,
        lastMeasuredMeanMs: Double? = nil,
        lastMeasuredJitterMs: Double? = nil,
        lastSampleCount: Int? = nil,
        updatedAt: Date = Date()
    ) {
        self.audioDeviceName = audioDeviceName
        self.displayName = displayName
        self.displayRefreshHz = displayRefreshHz
        self.measuredAudioLatencyMs = measuredAudioLatencyMs
        self.judgmentTiming = judgmentTiming
        self.noteOutputTimingMs = noteOutputTimingMs
        self.captureZeroBiasMs = captureZeroBiasMs
        self.lastMeasuredMeanMs = lastMeasuredMeanMs
        self.lastMeasuredJitterMs = lastMeasuredJitterMs
        self.lastSampleCount = lastSampleCount
        self.updatedAt = updatedAt
    }

    public static func makeProfileKey(audioDeviceName: String, displayName: String, displayRefreshHz: Int) -> String {
        "\(audioDeviceName)|\(displayName)|\(displayRefreshHz)Hz"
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
            return "저장된 영점: 판정 타이밍 \(sign)"
        case .convertedFromReference(let timing, let ref, let deltaMs, _, let displayMatched):
            let sign = timing > 0 ? "+\(timing)" : "\(timing)"
            let deltaStr = String(format: "%+.1fms", deltaMs)
            if displayMatched {
                return "자동 환산 추천: 판정 타이밍 \(sign) (\(ref.audioDeviceName) 대비 오디오 \(deltaStr))"
            } else {
                return "임시 환산: 판정 타이밍 \(sign) (오디오 \(deltaStr), 디스플레이·주사율 변경으로 재측정 권장)"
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

    public static func upsertProfile(_ profile: DeviceSyncProfile, at url: URL = profilesFileURL) throws -> [DeviceSyncProfile] {
        var all = loadProfiles(from: url)
        if let idx = all.firstIndex(where: { $0.id == profile.id }) {
            all[idx] = profile
        } else {
            all.append(profile)
        }
        try saveProfiles(all, to: url)
        return all
    }

    public static func loadGearLayout(from url: URL = gearLayoutFileURL) -> GearLayoutConfig {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(GearLayoutConfig.self, from: data),
              decoded.isValid else {
            return GearLayoutConfig()
        }
        return decoded
    }

    public static func saveGearLayout(_ layout: GearLayoutConfig, to url: URL = gearLayoutFileURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(layout)
        try data.write(to: url, options: .atomic)
    }

    /// Computes effective audio output latency (ms) under the active ASIO buffer preset (e.g. 64 samples),
    /// using the device's real CoreAudio fixed latency (device + stream + safety offset).
    public static func effectiveAudioLatencyMs(telemetry: AudioDeviceTelemetry, targetBufferFrames: UInt32) -> Double {
        let rate = max(telemetry.sampleRateHz, 44_100.0)
        let totalFrames = Double(telemetry.deviceLatencyFrames + telemetry.streamLatencyFrames + telemetry.safetyOffsetFrames + targetBufferFrames)
        return (totalFrames / rate) * 1000.0
    }

    /// Resolves either the exact saved sync profile for the current Audio + Display pair,
    /// or converts from the best reference profile using the exact 1 step = 1 ms DJMAX judgment rule.
    public static func resolveRecommendation(
        profiles: [DeviceSyncProfile],
        audioDeviceName: String,
        currentAudioLatencyMs: Double,
        displayName: String,
        displayRefreshHz: Int
    ) -> DeviceSyncRecommendation {
        let targetKey = DeviceSyncProfile.makeProfileKey(
            audioDeviceName: audioDeviceName,
            displayName: displayName,
            displayRefreshHz: displayRefreshHz
        )
        if let exact = profiles.first(where: { $0.id == targetKey }) {
            let bufferDeltaMs = currentAudioLatencyMs - exact.measuredAudioLatencyMs
            // If ASIO buffer size or driver latency changed on the same device (>= 0.5ms), convert automatically!
            if abs(bufferDeltaMs) >= 0.5 {
                let converted = exact.judgmentTiming - Int(bufferDeltaMs.rounded())
                let clamped = max(-100, min(100, converted))
                return .convertedFromReference(
                    recommendedJudgmentTiming: clamped,
                    referenceProfile: exact,
                    audioLatencyDeltaMs: bufferDeltaMs,
                    currentAudioLatencyMs: currentAudioLatencyMs,
                    displayMatched: true
                )
            }
            return .exactSaved(exact)
        }

        // Prefer a saved profile on the exact same display & refresh rate so display latency cancels out cleanly;
        // otherwise fall back to the most recently calibrated profile with a clear display-change warning.
        let reference: DeviceSyncProfile? =
            profiles
                .filter { $0.displayName == displayName && $0.displayRefreshHz == displayRefreshHz }
                .sorted(by: { $0.updatedAt > $1.updatedAt })
                .first
            ?? profiles
                .filter { $0.displayName == displayName }
                .sorted(by: { $0.updatedAt > $1.updatedAt })
                .first
            ?? profiles
                .sorted(by: { $0.updatedAt > $1.updatedAt })
                .first

        guard let ref = reference else {
            return .uncalibrated(currentAudioLatencyMs: currentAudioLatencyMs)
        }

        // If new audio latency is LOWER (delta < 0, e.g. built-in speaker 18ms -> wired earphones 4ms, delta = -14ms),
        // sound reaches the player 14ms EARLIER -> player hits 14ms FASTER -> DJMAX judgment timing must INCREASE (+14).
        let deltaMs = currentAudioLatencyMs - ref.measuredAudioLatencyMs
        let converted = ref.judgmentTiming - Int(deltaMs.rounded())
        let clamped = max(-100, min(100, converted))
        let displayMatched = (ref.displayName == displayName && ref.displayRefreshHz == displayRefreshHz)
        return .convertedFromReference(
            recommendedJudgmentTiming: clamped,
            referenceProfile: ref,
            audioLatencyDeltaMs: deltaMs,
            currentAudioLatencyMs: currentAudioLatencyMs,
            displayMatched: displayMatched
        )
    }
}
