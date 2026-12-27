import Foundation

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
            // D(2), F(3), Space(49), J(38), K(40)
            return [2, 3, 49, 38, 40]
        case .sixB, .eightB:
            // S(1), D(2), F(3), J(38), K(40), L(37)
            return [1, 2, 3, 38, 40, 37]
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
    /// Locked capture-to-game zero-point bias (ms) learned from FAST/SLOW ML calibration or manual reference lock.
    /// Shared across audio devices on this Mac/gear skin so ScreenCaptureKit pipeline lag is permanently canceled.
    public var calibratedCaptureZeroBiasMs: Double?
    /// Whether the user has already verified/configured their gear & key layout at least once.
    public var isConfigured: Bool?

    public init(
        buttonMode: SyncButtonMode = .fourB,
        gearLeft: Double = 0.31,
        gearRight: Double = 0.69,
        gearTop: Double = 0.05,
        judgmentLineY: Double = 0.725,
        laneKeyCodes: [UInt16]? = nil,
        calibratedCaptureZeroBiasMs: Double? = nil,
        isConfigured: Bool? = nil
    ) {
        self.buttonMode = buttonMode
        self.gearLeft = gearLeft
        self.gearRight = gearRight
        self.gearTop = gearTop
        self.judgmentLineY = judgmentLineY
        self.laneKeyCodes = laneKeyCodes ?? buttonMode.defaultKeyCodes
        self.calibratedCaptureZeroBiasMs = calibratedCaptureZeroBiasMs
        self.isConfigured = isConfigured
    }

    public var hasBeenConfigured: Bool {
        if let isConfigured { return isConfigured }
        return calibratedCaptureZeroBiasMs != nil || abs(gearLeft - 0.31) > 0.005 || abs(gearRight - 0.69) > 0.005
    }

    public var isValid: Bool {
        gearRight > gearLeft + 0.08
            && judgmentLineY > gearTop + 0.25
            && judgmentLineY <= 0.96
            && laneKeyCodes.count == buttonMode.laneCount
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
    /// Cumulative note count across pooled calibration sessions for this device (enables rock-solid convergence).
    public var accumulatedNotes: Int?
    /// Sum of `Double(notes) * exactOptimalTiming` across pooled sessions.
    public var accumulatedWeightedTimingSum: Double?
    /// Number of pooled calibration sessions recorded for this device.
    public var accumulatedSessionCount: Int?
    public var updatedAt: Date

    public var cumulativeOptimalTimingExact: Double? {
        guard let notes = accumulatedNotes, notes > 0,
              let sum = accumulatedWeightedTimingSum else {
            return nil
        }
        return sum / Double(notes)
    }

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
        accumulatedNotes: Int? = nil,
        accumulatedWeightedTimingSum: Double? = nil,
        accumulatedSessionCount: Int? = nil,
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
        self.accumulatedNotes = accumulatedNotes
        self.accumulatedWeightedTimingSum = accumulatedWeightedTimingSum
        self.accumulatedSessionCount = accumulatedSessionCount
        self.updatedAt = updatedAt
    }

    public static func makeProfileKey(audioDeviceName: String, displayName: String, displayRefreshHz: Int) -> String {
        "\(audioDeviceName)|\(displayName)|\(displayRefreshHz)Hz"
    }
}

public struct CumulativeSyncProjection: Sendable, Equatable {
    public let totalNotes: Int
    public let totalSessions: Int
    public let weightedSum: Double
    public let exactOptimalTiming: Double
    public let roundedOptimalTiming: Int
}

/// Result of resolving the recommended in-game judgment timing for the currently connected Audio + Display pair.
public enum DeviceSyncRecommendation: Sendable, Equatable {
    case exactSaved(DeviceSyncProfile)
    case convertedFromReference(
        recommendedJudgmentTiming: Int,
        referenceProfile: DeviceSyncProfile,
        audioLatencyDeltaMs: Double,
        currentAudioLatencyMs: Double
    )
    case uncalibrated(currentAudioLatencyMs: Double)

    public var suggestedJudgmentTiming: Int? {
        switch self {
        case .exactSaved(let p): return p.judgmentTiming
        case .convertedFromReference(let timing, _, _, _): return timing
        case .uncalibrated: return nil
        }
    }

    public var summaryBadgeText: String {
        switch self {
        case .exactSaved(let p):
            let sign = p.judgmentTiming > 0 ? "+\(p.judgmentTiming)" : "\(p.judgmentTiming)"
            return "저장된 영점: 판정 타이밍 \(sign)"
        case .convertedFromReference(let timing, let ref, let deltaMs, _):
            let sign = timing > 0 ? "+\(timing)" : "\(timing)"
            let deltaStr = String(format: "%+.1fms", deltaMs)
            return "자동 환산 추천: 판정 타이밍 \(sign) (\(ref.audioDeviceName) 대비 오디오 \(deltaStr))"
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

    /// Maximum effective weight (in notes) retained from prior sessions so historical data smooths
    /// chart-to-chart variance without freezing out genuine future shifts (e.g. new eartips or macOS updates).
    public static let maxPriorEffectiveNotes: Int = 6000

    /// Projects the new note-weighted cumulative optimal judgment timing when adding a calibrated session
    /// onto an existing device profile, applying an upper weight cap on older sessions so adaptation stays responsive.
    public static func projectCumulativeOptimal(
        existingProfile: DeviceSyncProfile?,
        newMatchedNotes: Int,
        newExactOptimalTiming: Double
    ) -> CumulativeSyncProjection {
        let prevNotes = max(0, existingProfile?.accumulatedNotes ?? 0)
        let prevSum = existingProfile?.accumulatedWeightedTimingSum ?? 0.0
        let prevSessions = max(0, existingProfile?.accumulatedSessionCount ?? (prevNotes > 0 ? 1 : 0))

        let clampedNewNotes = max(1, newMatchedNotes)
        let totalNotes = prevNotes + clampedNewNotes
        let totalSessions = prevSessions + 1

        let exact: Double
        if prevNotes > 0 {
            let prevMean = prevSum / Double(prevNotes)
            let effectivePrevWeight = Double(min(prevNotes, maxPriorEffectiveNotes))
            let newWeight = Double(clampedNewNotes)
            exact = (effectivePrevWeight * prevMean + newWeight * newExactOptimalTiming) / (effectivePrevWeight + newWeight)
        } else {
            exact = newExactOptimalTiming
        }
        let weightedSum = exact * Double(totalNotes)
        let rounded = max(-50, min(50, Int(exact.rounded())))
        return CumulativeSyncProjection(
            totalNotes: totalNotes,
            totalSessions: totalSessions,
            weightedSum: weightedSum,
            exactOptimalTiming: exact,
            roundedOptimalTiming: rounded
        )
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
            return .exactSaved(exact)
        }

        // Prefer a saved profile on the exact same display & refresh rate so display latency cancels out cleanly;
        // otherwise fall back to the most recently calibrated profile.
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
        let clamped = max(-50, min(50, converted))
        return .convertedFromReference(
            recommendedJudgmentTiming: clamped,
            referenceProfile: ref,
            audioLatencyDeltaMs: deltaMs,
            currentAudioLatencyMs: currentAudioLatencyMs
        )
    }
}
