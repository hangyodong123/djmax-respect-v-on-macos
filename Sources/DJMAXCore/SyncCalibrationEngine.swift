// Two-step boundary zero-point calibration & Auto-Center workflow inspired by DmJudge (https://github.com/rne123/DmJudge).
import Foundation

/// A confirmed note arrival time predicted at the exact judgment line Y coordinate via linear track regression.
public struct NoteArrivalEvent: Sendable, Equatable {
    public let lane: Int
    /// Monotonic hardware timestamp (seconds) when the note center crosses `judgmentLineY`.
    public let arrivalTimeSec: Double
    /// Measured downward scroll speed in pixels per second.
    public let scrollSpeedPxPerSec: Double
    /// Number of consecutive frame observations used in the linear fit.
    public let observations: Int
    /// Mean absolute vertical fit residual in pixels (lower = cleaner track).
    public let fitResidualPx: Double

    public init(lane: Int, arrivalTimeSec: Double, scrollSpeedPxPerSec: Double, observations: Int, fitResidualPx: Double) {
        self.lane = lane
        self.arrivalTimeSec = arrivalTimeSec
        self.scrollSpeedPxPerSec = scrollSpeedPxPerSec
        self.observations = observations
        self.fitResidualPx = fitResidualPx
    }
}

/// A hardware key-down event mapped to a DJMAX lane on the same monotonic clock as screen capture.
public struct LaneKeyPressEvent: Sendable, Equatable {
    public let lane: Int
    public let timestampSec: Double
    public let isDown: Bool
    /// Physical macOS virtual key code (when available) so switch-chatter filtering only checks
    /// the same physical key and never drops 5B alternating center keys (`F` / `J`) on Lane 3.
    public let keyCode: UInt16?

    public init(lane: Int, timestampSec: Double, isDown: Bool, keyCode: UInt16? = nil) {
        self.lane = lane
        self.timestampSec = timestampSec
        self.isDown = isDown
        self.keyCode = keyCode
    }
}

/// An optional in-game `FAST` / `SLOW` text cue observed via Vision OCR to lock capture clock bias to DJMAX's real judgment window.
public struct GameJudgmentLabelEvent: Sendable, Equatable {
    public let timestampSec: Double
    /// `true` for FAST, `false` for SLOW.
    public let isFast: Bool
    /// `true` when this label was observed on a clean rising edge (absent -> visible), `false` on sustained hold re-emission.
    public let isRisingEdge: Bool

    public init(timestampSec: Double, isFast: Bool, isRisingEdge: Bool = true) {
        self.timestampSec = timestampSec
        self.isFast = isFast
        self.isRisingEdge = isRisingEdge
    }
}

/// A single matched note hit (`errorMs < 0` = FAST / early, `errorMs > 0` = SLOW / late).
public struct MatchedNoteHit: Sendable, Equatable {
    public let lane: Int
    public let arrivalTimeSec: Double
    public let pressTimeSec: Double
    /// `(pressTimeSec - arrivalTimeSec) * 1000.0` (negative = FAST, positive = SLOW).
    public let rawErrorMs: Double
    /// Optional game label associated with this hit (`-1` = FAST, `+1` = SLOW, `0` = MAX 100% / none).
    public let gameLabel: Int

    public init(lane: Int, arrivalTimeSec: Double, pressTimeSec: Double, rawErrorMs: Double, gameLabel: Int = 0) {
        self.lane = lane
        self.arrivalTimeSec = arrivalTimeSec
        self.pressTimeSec = pressTimeSec
        self.rawErrorMs = rawErrorMs
        self.gameLabel = gameLabel
    }
}

public struct TimingHistogramBin: Sendable, Equatable, Identifiable {
    public var id: Int { lowerBoundMs }
    public let lowerBoundMs: Int
    public let upperBoundMs: Int
    public let count: Int
}

public enum SyncConfidenceLevel: String, Sendable, Equatable {
    case high
    case medium
    case low

    public var displayName: String {
        switch self {
        case .high: return "높음 (신뢰 가능)"
        case .medium: return "보통 (1곡 추가 권장)"
        case .low: return "낮음 (표본 부족 · 기어 위치 확인)"
        }
    }
}

public enum SyncSessionMode: String, Sendable, Equatable {
    case calibrateBaseline
    case autoCenter
}

public struct ZeroBiasMLResult: Sendable, Equatable {
    public let biasMs: Double
    public let ciHalfWidthMs: Double
    public let fittedRecall: Double
}

/// Real DJMAX RATE (%) recommendation & head/tail margins computed across `-100 ... +100` (inspired by DmJudge `recommend()`).
public struct TimingRateRecommendation: Sendable, Equatable {
    public let recommendedTiming: Int
    public let delta: Int
    public let currentRatePct: Double
    public let bestRatePct: Double
    /// Remaining ms inside the MAX 100% boundary for the earliest hit at `recommendedTiming` (negative if outside wall).
    public let marginEarlyMs: Double
    /// Remaining ms inside the MAX 100% boundary for the latest hit at `recommendedTiming` (negative if outside wall).
    public let marginLateMs: Double

    public init(
        recommendedTiming: Int,
        delta: Int,
        currentRatePct: Double,
        bestRatePct: Double,
        marginEarlyMs: Double,
        marginLateMs: Double
    ) {
        self.recommendedTiming = recommendedTiming
        self.delta = delta
        self.currentRatePct = currentRatePct
        self.bestRatePct = bestRatePct
        self.marginEarlyMs = marginEarlyMs
        self.marginLateMs = marginLateMs
    }
}

/// One Auto-Center round's contribution to multi-song pooled zero-point estimation.
public struct PooledRoundSample: Sendable, Equatable {
    public let playedTiming: Int
    public let errorMs: Double
    public let matchedNotes: Int
    /// Optional per-note aligned errors normalized to `판정 타이밍 조절 = 0` (`alignedErr - Double(playedTiming)`).
    public let normalizedZeroErrorsMs: [Double]

    /// Real-valued optimal in-game timing implied by this round (`playedTiming - errorMs`).
    public var impliedOptimalTiming: Double {
        Double(playedTiming) - errorMs
    }

    public init(
        playedTiming: Int,
        errorMs: Double,
        matchedNotes: Int,
        normalizedZeroErrorsMs: [Double] = []
    ) {
        self.playedTiming = playedTiming
        self.errorMs = errorMs
        self.matchedNotes = matchedNotes
        self.normalizedZeroErrorsMs = normalizedZeroErrorsMs
    }
}

/// Aggregated multi-round optimal timing computed across multiple songs/rounds on the same `B₀` baseline.
public struct PooledTimingSummary: Sendable, Equatable {
    public let roundCount: Int
    public let totalMatchedNotes: Int
    /// Note-weighted mean of per-round implied optimal timings (`playedTiming - errorMs`).
    public let weightedOptimalTiming: Double
    /// Final recommended integer in-game timing (`-100 ... +100`), RATE-verified across all pooled notes when available.
    public let recommendedTiming: Int
    public let minImpliedTiming: Double
    public let maxImpliedTiming: Double
    public let spreadMs: Double
    /// Pooled IQR-based timing jitter (`IQR / 1.349`, ms) across all normalized round notes when available.
    public let robustJitterMs: Double?

    public init(
        roundCount: Int,
        totalMatchedNotes: Int,
        weightedOptimalTiming: Double,
        recommendedTiming: Int,
        minImpliedTiming: Double,
        maxImpliedTiming: Double,
        spreadMs: Double,
        robustJitterMs: Double? = nil
    ) {
        self.roundCount = roundCount
        self.totalMatchedNotes = totalMatchedNotes
        self.weightedOptimalTiming = weightedOptimalTiming
        self.recommendedTiming = recommendedTiming
        self.minImpliedTiming = minImpliedTiming
        self.maxImpliedTiming = maxImpliedTiming
        self.spreadMs = spreadMs
        self.robustJitterMs = robustJitterMs
    }
}

/// Tunable capture-quality thresholds used to separate normal active gameplay from degraded capture FPS
/// or sustained mid-song frame stalls without falsely invalidating isolated single-frame hiccups.
public enum SyncCaptureQualityThresholds {
    public static let lowCaptureFPS: Double = 45.0
    public static let longFrameGapMs: Double = 25.0
    public static let severeStallGapMs: Double = 500.0
    public static let repeatedStallCount = 2
    public static let severeP99FrameGapMs: Double = 35.0
    public static let severeLongGapRatio: Double = 0.05
    public static let minActivePlayGapSamples: Int = 120
    public static let minActivePlayFPSSamples: Int = 30
}

/// Shared by the estimator, the report card and the round history. A valid
/// baseline alone does not make a new measurement suitable for pooling.
public enum SyncCaptureQualityIssue: Sendable, Equatable {
    case insufficientSamples, lowFPS, highSpeed, sustainedGaps, repeatedStalls

    public var explanation: String {
        switch self {
        case .insufficientSamples: return "실제 플레이 구간의 캡처 표본이 부족합니다."
        case .lowFPS: return "플레이 중 평균 캡처 속도가 낮았습니다."
        case .highSpeed: return "노트 배속에 비해 캡처 속도가 낮았습니다."
        case .sustainedGaps: return "플레이 중 캡처 프레임 간격이 반복해서 길어졌습니다."
        case .repeatedStalls: return "키 입력이 이어지는 동안 화면 캡처가 여러 차례 멈췄습니다."
        }
    }
}

/// Active-gameplay-only capture frame-interval telemetry aggregated in O(1) memory during live measurement.
/// Excludes pre-song menus, pause screens, result screens, unfocused windows, and idle static intervals.
public struct SyncCaptureGapStats: Sendable, Equatable {
    /// Count of consecutive active-play frame intervals strictly below `severeStallGapMs` (500ms).
    public let activePlayFrameIntervals: Int
    /// Average capture FPS computed strictly across active-play intervals (`nil` when fewer than `minActivePlayFPSSamples`).
    public let activePlayAverageFPS: Double?
    /// Maximum frame-to-frame interval (ms) below `severeStallGapMs` during active gameplay.
    public let activePlayMaxFrameGapMs: Double
    /// 99th-percentile frame-to-frame interval (ms) below `severeStallGapMs` during active gameplay.
    public let activePlayP99FrameGapMs: Double
    /// Number of active-play intervals in `[longFrameGapMs, severeStallGapMs)` (`25ms ..< 500ms`).
    public let activePlayLongGapCount: Int
    /// Number of gaps of 500ms or more with continued key activity during play.
    public let activePlaySevereStallCount: Int
    /// Maximum severe mid-song stall (ms) observed during active gameplay (`0` if none).
    public let activePlayMaxSevereStallMs: Double

    public var activePlayLongGapRatio: Double {
        activePlayFrameIntervals > 0
            ? Double(activePlayLongGapCount) / Double(activePlayFrameIntervals)
            : 0.0
    }

    public var hasSufficientGapSamples: Bool {
        activePlayFrameIntervals >= SyncCaptureQualityThresholds.minActivePlayGapSamples
    }

    public var hasRepeatedStalls: Bool {
        hasSufficientGapSamples && activePlaySevereStallCount >= SyncCaptureQualityThresholds.repeatedStallCount
    }

    /// True only when sustained active-play frame drops are observed across sufficient samples
    /// (isolated single hiccups below threshold do NOT trigger this).
    public var isSustainedFrameDropWarning: Bool {
        guard hasSufficientGapSamples else { return false }
        return hasRepeatedStalls || activePlayP99FrameGapMs >= SyncCaptureQualityThresholds.severeP99FrameGapMs
            || activePlayLongGapRatio >= SyncCaptureQualityThresholds.severeLongGapRatio
    }

    public init(
        activePlayFrameIntervals: Int,
        activePlayAverageFPS: Double?,
        activePlayMaxFrameGapMs: Double,
        activePlayP99FrameGapMs: Double,
        activePlayLongGapCount: Int,
        activePlaySevereStallCount: Int = 0,
        activePlayMaxSevereStallMs: Double = 0.0
    ) {
        self.activePlayFrameIntervals = activePlayFrameIntervals
        self.activePlayAverageFPS = activePlayAverageFPS
        self.activePlayMaxFrameGapMs = activePlayMaxFrameGapMs
        self.activePlayP99FrameGapMs = activePlayP99FrameGapMs
        self.activePlayLongGapCount = activePlayLongGapCount
        self.activePlaySevereStallCount = activePlaySevereStallCount
        self.activePlayMaxSevereStallMs = activePlayMaxSevereStallMs
    }
}

public struct SyncAnalysisReport: Sendable, Equatable {
    public let sessionMode: SyncSessionMode
    public let judgmentWindow: SyncJudgmentWindow
    public let matchedNotes: Int
    public let detectedArrivals: Int
    public let totalKeyPresses: Int
    public let chatterCount: Int
    /// Per-lane chatter count (< 25ms bounce after key-up) so defective switches can be pinpointed.
    public let chatterByLane: [Int: Int]
    /// Fake long-note body arrivals dropped because the same lane key was already held down (`held_since`).
    public let heldBodyDrops: Int
    /// True when note detection rate is noticeably low compared to key presses (advisory warning for long-note heavy charts or dark skins).
    public let isLowDetectionWarning: Bool
    /// True when note detection is severely broken (< 35% overall, e.g. FADE IN effector or completely misaligned gear).
    public let isSevereDetectionFailure: Bool
    public let observedFastLabels: Int
    public let observedSlowLabels: Int
    /// Actual matched notes tagged FAST / SLOW (used to gate reliable two-sided B₀ calibration).
    public let matchedFastLabelHits: Int
    public let matchedSlowLabelHits: Int

    /// Median raw visual timing error in ms (negative = FAST, positive = SLOW).
    public let rawMedianErrorMs: Double
    /// 10%-trimmed mean raw visual timing error in ms.
    public let rawTrimmedMeanErrorMs: Double
    /// Capture-to-game total alignment offset (ms) applied at `currentInGameTiming`.
    public let captureZeroBiasMs: Double
    /// Hardware-only capture zero-bias normalized to `판정 타이밍 조절 = 0` (`captureZeroBiasMs - currentInGameTiming`),
    /// invariant across changes to in-game judgment timing so re-testing at the new setting stays centered at 0ms.
    public let captureZeroBiasAtTimingZeroMs: Double
    /// 95% confidence interval half-width (ms) of the ML boundary calibration when solved from FAST/SLOW labels.
    public let zeroBiasCIHalfWidthMs: Double?
    /// Whether `captureZeroBiasMs` was freshly locked from real in-game FAST/SLOW labels in this session.
    public let zeroBiasLockedFromLabels: Bool
    /// Whether `captureZeroBiasMs` is calibrated (either freshly from FAST/SLOW labels or from a previously locked baseline).
    public let hasCalibratedZeroBias: Bool
    /// Final game-aligned 10%-trimmed mean error in ms (`rawTrimmedMeanErrorMs + captureZeroBiasMs`). Negative = FAST, Positive = SLOW.
    public let effectiveMeanErrorMs: Double
    /// Individual game-aligned per-note timing errors (ms) at `currentInGameTiming`, used for exact live RATE recomputation.
    public let alignedErrorsMs: [Double]
    /// Standard deviation of timing error (ms).
    public let jitterSDMs: Double
    /// Robust jitter (`IQR / 1.349`, ms) resistant to occasional misreads/misses.
    public let robustJitterMs: Double
    /// Per-lane game-aligned mean error (ms).
    public let perLaneMeanMs: [Int: Double]
    /// Per-lane matched note counts (helps detect unmapped/mismatched lane keys like DFKL vs DFJK!).
    public let perLaneMatchCounts: [Int: Int]
    /// Lanes that had zero matched notes while other lanes were actively played (wrong keybinding).
    public let silentLaneIndices: [Int]
    /// Lanes that had abundant physical key presses (`>= 20`) but severely missing visual detections/matches (`< 25%`)
    /// while other lanes were visible (e.g. truncated gear width or lane obstruction).
    public let blindLaneIndices: [Int]
    /// 5ms histogram bins from `-50ms` to `+50ms`.
    public let histogram: [TimingHistogramBin]

    /// Input current in-game `판정 타이밍 조절`.
    public let currentInGameTiming: Int
    /// Exact recommended in-game `판정 타이밍 조절` integer (1 step = 1 ms, range `-100...+100`).
    public let recommendedInGameTiming: Int
    /// Delta to apply (`recommendedInGameTiming - currentInGameTiming`).
    public let timingDelta: Int
    /// Estimated DJMAX RATE (%) at current timing vs after applying recommended timing (using real 100%/90%/.../1%/BREAK scoring).
    public let currentMax100RatioPct: Double
    public let projectedMax100RatioPct: Double
    /// Margin (ms) to the `MAX 100%` wall at `recommendedInGameTiming` for earliest/latest hits.
    public let marginEarlyMs: Double
    public let marginLateMs: Double

    /// Actual ratio of matched hits to active expected tap presses (`0.0...1.0`).
    public let matchRatio: Double
    /// Actual ratio of matched hits to detected note arrivals (`0.0...1.0`).
    public let arrivalMatchRatio: Double
    /// True when too few detected notes/presses actually paired (`< 50%` over `>= 100` active presses/arrivals).
    public let isLowMatchRateWarning: Bool
    /// Single source of truth for severe match failure (`< 25%` on active presses OR detected arrivals over `>= 100` samples).
    public let isSevereMatchFailure: Bool
    /// True when a purely periodic rapid-jack stream had a competing phase shift with nearly identical match count.
    public let isPeriodicAmbiguityWarning: Bool
    /// True when chatter rate is high (`>= 5%`) or keeping vs dropping chatter shifts the recommendation by `>= 2ms`.
    public let isChatterSensitiveWarning: Bool
    /// True when Step 2 used a legacy `B₀` without CI metadata or a manual lock (caps confidence at `.medium`).
    public let isBaselineUnverifiedWarning: Bool
    /// True when Step 2 ran under a display/resolution/FPS environment different from Step 1 `B₀` calibration.
    public let isBaselineEnvMismatchWarning: Bool
    /// True when observed capture FPS is marginal for the measured note scroll speed (`< 4.8` expected observations/note).
    public let isHighSpeedLowFPSWarning: Bool
    /// Sustained irregular capture intervals or repeated stalls during active play.
    public let isSustainedCaptureDropWarning: Bool
    public let captureQualityIssue: SyncCaptureQualityIssue?
    /// Whole-session rate, including menus, for diagnostics only.
    public let sessionAverageFPS: Double?
    /// Gameplay FPS when active telemetry is supplied.
    public let captureAverageFPS: Double?
    /// Active-gameplay-only capture frame-gap statistics when collected by `LiveSyncCalibrator`.
    public let captureGapStats: SyncCaptureGapStats?
    /// Number of matched hits falling outside the `-50ms ... +50ms` histogram window.
    public let outOfRangeHistogramCount: Int
    /// Single source of truth for whether a Step 1 `B₀` calibration is tight and reliable enough to auto-save
    /// (`ciHalfWidthMs <= 3.0`, both FAST & SLOW `>= 8`, genuine boundary-straddling interior hits, no silent/severe failures).
    public let isBaselineCalibrationReliable: Bool

    public var isEligibleForAutoCenter: Bool {
        sessionMode == .autoCenter && hasCalibratedZeroBias && captureQualityIssue == nil
            && matchedNotes >= 80 && robustJitterMs <= 30
            && silentLaneIndices.isEmpty && blindLaneIndices.isEmpty
            && !isSevereDetectionFailure && !isSevereMatchFailure && !isPeriodicAmbiguityWarning
    }

    public let confidence: SyncConfidenceLevel
    public let diagnosisText: String
}

/// Real-time vertical bar-contrast note tracker operating directly on BGRA pixel buffers (`< 0.1ms` per frame).
/// Immune to uniform vertical key beams, bottom hit-explosion flares, and `MAX 100%` text by tracking
/// sharp horizontal note heads in the unobstructed upper-mid lane band and extrapolating sub-millisecond
/// arrival times to `judgmentLineY` via ordinary least-squares linear regression.
public final class LaneNoteTracker {
    private struct ActiveTrack {
        var samples: [(t: Double, y: Double)] = []
        var lastSeenTime: Double = 0
        var lastY: Double = 0
    }

    public let layout: GearLayoutConfig
    private var activeTracks: [[ActiveTrack]]
    private var lastEmittedArrival: [Double]
    private var recentLaneArrivals: [[Double]]
    private var lastFinalizedWallSec: Double = -10.0
    private var estimatedSpeedPxPerSec: Double?
    private var speedObservationCount: Int = 0
    private var speedDisagreementCount: Int = 0
    private var staticHudFloor: [[Double]]
    private var staticHudPadLen: Int = 0
    private var lastFrameTimestampSec: Double?
    private var nonGameplayFrameStreak: Int = 0

    /// Total arrivals emitted so far (for live UI telemetry).
    public private(set) var totalArrivalsEmitted: Int = 0
    /// Whether the most recently processed frame passed the gameplay-screen gate (dark play track).
    public private(set) var isLastFrameGameplay: Bool = false

    public init(layout: GearLayoutConfig) {
        self.layout = layout
        let n = layout.buttonMode.laneCount
        self.activeTracks = Array(repeating: [], count: n)
        self.lastEmittedArrival = Array(repeating: -10.0, count: n)
        self.recentLaneArrivals = Array(repeating: [], count: n)
        self.staticHudFloor = Array(repeating: [], count: n)
    }

    /// Processes a single BGRA frame buffer (`kCVPixelFormatType_32BGRA`) and returns any newly finalized note arrivals.
    public func processBGRAFrame(
        baseAddress: UnsafePointer<UInt8>,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        timestampSec: Double
    ) -> [NoteArrivalEvent] {
        guard width >= 64, height >= 64, bytesPerRow >= width * 4, layout.isValid else { return [] }

        let laneCount = layout.buttonMode.laneCount
        let gearLeftPx = max(0, min(width - 1, Int((layout.gearLeft * Double(width)).rounded())))
        let gearRightPx = max(0, min(width, Int((layout.gearRight * Double(width)).rounded())))
        guard gearRightPx >= gearLeftPx + laneCount * 4 else { return [] }

        let gearTopPx = max(0, min(height - 1, Int((layout.gearTop * Double(height)).rounded())))
        let judgeYPx = max(0, min(height - 1, Int((layout.judgmentLineY * Double(height)).rounded())))
        guard judgeYPx >= gearTopPx + 40 else { return [] }

        let gearSpan = Double(judgeYPx - gearTopPx)
        let laneWidth = Double(gearRightPx - gearLeftPx) / Double(laneCount)

        // Track notes strictly in the clean upper-mid window ABOVE `RATE 99.xx%`, `MAX 100%`, & bottom hit flares:
        // yTop = judgeY - 84% of gearSpan, yBot = judgeY - 28% of gearSpan (56% band = ~270px at 720p, giving 4+
        // full observations even on 60fps 3,800 px/s high-speed charts without weakening the >=4-sample noise gate!).
        let yTop = max(gearTopPx + 6, min(height - 2, Int((Double(judgeYPx) - gearSpan * 0.84).rounded())))
        let yBot = max(yTop, min(height - 1, Int((Double(judgeYPx) - gearSpan * 0.28).rounded())))
        let scanHeight = yBot - yTop
        guard scanHeight >= 20 else { return [] }

        // 0. Gameplay Screen Gate: verify the play gear interior looks like an active DJMAX track
        //    (dark lane background or mint-green long SIDE TRACK), rejecting Song Select / Stage Clear / Result screens!
        let gateX0 = min(gearRightPx - 1, gearLeftPx + 4)
        let gateX1 = max(gateX0 + 1, gearRightPx - 4)
        let gateY0 = min(yBot - 1, gearTopPx + max(4, Int((gearSpan * 0.04).rounded())))
        let gateY1 = yBot
        let gateStepX = max(2, (gateX1 - gateX0) / 24)
        let gateStepY = max(2, (gateY1 - gateY0) / 18)
        var gateTotal = 0
        var gatePlayPixels = 0
        var gy = gateY0
        while gy < gateY1 {
            let rowPtr = baseAddress.advanced(by: gy * bytesPerRow)
            var gx = gateX0
            while gx < gateX1 {
                let px = rowPtr.advanced(by: gx * 4)
                let b = Int(px[0]), g = Int(px[1]), r = Int(px[2])
                let lum = (r * 77 + g * 150 + b * 29) >> 8
                let isDarkTrack = lum <= 28
                let isMintSideTrack = g >= 160 && r <= 105 && g >= b
                if isDarkTrack || isMintSideTrack {
                    gatePlayPixels += 1
                }
                gateTotal += 1
                gx += gateStepX
            }
            gy += gateStepY
        }
        let gameplayFrac = gateTotal > 0 ? Double(gatePlayPixels) / Double(gateTotal) : 0.0
        if gameplayFrac < 0.30 {
            nonGameplayFrameStreak += 1
            isLastFrameGameplay = false
            if nonGameplayFrameStreak >= 2 {
                lastFrameTimestampSec = nil
                for l in 0..<activeTracks.count {
                    activeTracks[l].removeAll(keepingCapacity: true)
                }
            }
            return []
        }
        nonGameplayFrameStreak = 0
        isLastFrameGameplay = true

        // Frame-rate-independent dt for static HUD floor decay (identical fast recovery after 2s+ long notes at 60/120/165Hz)
        let frameDt: Double = {
            defer { lastFrameTimestampSec = timestampSec }
            guard let prev = lastFrameTimestampSec, timestampSec > prev else { return 1.0 / 60.0 }
            return max(0.002, min(0.05, timestampSec - prev))
        }()
        let hudRiseAlpha = 1.0 - exp(-1.5 * frameDt)
        let hudMaxRise = 120.0 * frameDt
        let hudDropAlpha = 1.0 - exp(-55.0 * frameDt)

        // Wide local background offset strictly larger than a full tap-note height (~5.8% of gear span, 14..52px).
        // Tap notes are ~2.5%..6.5% of gearSpan (~14..30px at 720p); capping at 8.2% (~39px) rejects
        // long-note bodies & 65px SIDE TRACK boxes cleanly while never rejecting any tap note skin!
        let wideOff = max(14, min(52, Int((gearSpan * 0.058).rounded())))
        let minTapHeightPx = max(3, Int((gearSpan * 0.010).rounded()))
        let maxTapHeightPx = max(26, Int((gearSpan * 0.082).rounded()))
        let padTop = max(0, yTop - wideOff)
        let padBot = min(height - 1, yBot + wideOff)
        let padLen = padBot - padTop + 1
        guard padLen > 0, (yBot - 1 - padTop) < padLen else { return [] }

        if staticHudPadLen != padLen {
            staticHudPadLen = padLen
            staticHudFloor = Array(repeating: [Double](repeating: 0.0, count: padLen), count: laneCount)
        }

        var emitted: [NoteArrivalEvent] = []
        var rowLum = [Double](repeating: 0, count: padLen)
        var rowR = [Double](repeating: 0, count: padLen)
        var rowG = [Double](repeating: 0, count: padLen)
        var rowB = [Double](repeating: 0, count: padLen)
        var rowMintTint = [Bool](repeating: false, count: padLen)

        for lane in 0..<laneCount {
            let x0 = gearLeftPx + Int((Double(lane) + 0.25) * laneWidth)
            let x1 = max(x0 + 1, gearLeftPx + Int((Double(lane) + 0.75) * laneWidth))
            let xStep = max(1, (x1 - x0) / 8)

            // 1. Compute 1D vertical balanced-RGB luminance & color strip across the middle 50% of this lane.
            for r in 0..<padLen {
                let y = padTop + r
                let rowPtr = baseAddress.advanced(by: y * bytesPerRow)
                var sumLum = 0
                var sumR = 0, sumG = 0, sumB = 0
                var cnt = 0
                var x = x0
                while x < x1 {
                    let px = rowPtr.advanced(by: x * 4)
                    let pb = Int(px[0]), pg = Int(px[1]), pr = Int(px[2])
                    let rec601 = (pr * 77 + pg * 150 + pb * 29) >> 8
                    let maxCh = max(pr, max(pg, pb))
                    // Balanced luminance keeps deep blue/purple/red note skins symmetric with white notes
                    let bright = max(rec601, (maxCh * 192 + rec601 * 64) >> 8)
                    sumLum += bright
                    sumR += pr; sumG += pg; sumB += pb
                    cnt += 1
                    x += xStep
                }
                if cnt > 0 {
                    let inv = 1.0 / Double(cnt)
                    rowLum[r] = Double(sumLum) * inv
                    let mr = Double(sumR) * inv
                    let mg = Double(sumG) * inv
                    let mb = Double(sumB) * inv
                    rowR[r] = mr
                    rowG[r] = mg
                    rowB[r] = mb
                    // Mint-green SIDE TRACK body/box/glow signature (G strictly dominates B and R)
                    rowMintTint[r] = (mg >= 18.0 && mg > mb + 3.5 && (mg - mr) >= 12.0 && mr < mg * 0.78)
                } else {
                    rowLum[r] = 0; rowR[r] = 0; rowG[r] = 0; rowB[r] = 0; rowMintTint[r] = false
                }
            }

            // Update dt-normalized slow-rise / fast-drop static HUD floor (erases stationary COMBO/RATE/REWIND digits
            // while recovering within ~50ms after 2s+ long notes identically across 60Hz, 120Hz, and 165Hz capture).
            for r in 0..<padLen {
                let lum = rowLum[r]
                let curFloor = staticHudFloor[lane][r]
                if lum > curFloor {
                    staticHudFloor[lane][r] = curFloor + min(hudMaxRise, (lum - curFloor) * hudRiseAlpha)
                } else {
                    staticHudFloor[lane][r] = curFloor + (lum - curFloor) * hudDropAlpha
                }
            }

            // 2. Detect contiguous note bodies above local background and compute their UNWEIGHTED geometric
            //    midpoint with sub-pixel edge interpolation.
            var peaks: [Double] = []
            let minExcess = 42.0
            let minAbsoluteLum = 65.0
            let minPeakSpacing = Double(max(minTapHeightPx * 2, 14))

            var runStartY = -1
            var runStartThresh = 0.0
            var lastThresh = 0.0
            var runPeakLum = 0.0

            func effLum(_ idx: Int) -> Double {
                max(0.0, rowLum[idx] - staticHudFloor[lane][idx])
            }

            for y in yTop..<yBot {
                let idx = y - padTop
                let upIdx = max(0, idx - wideOff)
                let dnIdx = min(padLen - 1, idx + wideOff)
                let lum = effLum(idx)
                let localBg = min(effLum(upIdx), effLum(dnIdx))
                let thresh = max(minAbsoluteLum, localBg + minExcess)

                if lum >= thresh {
                    if runStartY < 0 {
                        runStartY = y
                        runStartThresh = thresh
                        runPeakLum = lum
                    } else if lum > runPeakLum {
                        runPeakLum = lum
                    }
                    lastThresh = thresh
                } else if runStartY >= 0 {
                    let runEndY = y - 1
                    let runH = runEndY - runStartY + 1
                    // Ignore bars clipped by top edge (`yTop`) or overly tall long-note / SIDE TRACK bodies
                    if runStartY > yTop && runH >= minTapHeightPx && runH <= maxTapHeightPx {
                        let sIdx = runStartY - padTop
                        let eIdx = runEndY - padTop

                        // Verify BOTH top and bottom edges drop genuinely below the note body (fixes long-note
                        // head/tail slicing caused by `localBg = min(upIdx, dnIdx)` jumping inside long bodies,
                        // while preserving real tap notes even on bright key beams!).
                        let topOut1 = sIdx >= 1 ? effLum(sIdx - 1) : 0.0
                        let topOut2 = sIdx >= 2 ? effLum(sIdx - 2) : topOut1
                        let topOut3 = sIdx >= 3 ? effLum(sIdx - 3) : topOut2
                        let topOutMin = min(topOut1, min(topOut2, topOut3))

                        let botOut1 = eIdx + 1 < padLen ? effLum(eIdx + 1) : 0.0
                        let botOut2 = eIdx + 2 < padLen ? effLum(eIdx + 2) : botOut1
                        let botOut3 = eIdx + 3 < padLen ? effLum(eIdx + 3) : botOut2
                        let botOutMin = min(botOut1, min(botOut2, botOut3))

                        let hasRealTopBoundary = topOutMin < runStartThresh && (runPeakLum - topOutMin) >= 30.0
                        let hasRealBotBoundary = botOutMin < lastThresh && (runPeakLum - botOutMin) >= 30.0

                        if hasRealTopBoundary && hasRealBotBoundary {
                            var sumR = 0.0, sumG = 0.0, sumB = 0.0
                            for ri in sIdx...eIdx {
                                sumR += rowR[ri]; sumG += rowG[ri]; sumB += rowB[ri]
                            }
                            let invH = 1.0 / Double(runH)
                            let avgR = sumR * invH, avgG = sumG * invH, avgB = sumB * invH
                            let isMintLongSideTrack = (avgG >= 175.0 && avgR <= 95.0 && avgG > avgB + 8.0)

                            let haloLo = max(0, sIdx - wideOff)
                            let haloHi = min(padLen - 1, eIdx + wideOff)
                            var haloMintCount = 0
                            var haloTotal = 0
                            for ri in haloLo...haloHi {
                                if rowMintTint[ri] { haloMintCount += 1 }
                                haloTotal += 1
                            }
                            let isSideTrackBox = haloTotal > 0 && (Double(haloMintCount) / Double(haloTotal)) >= 0.55

                            if !isMintLongSideTrack && !isSideTrackBox {
                                // Sub-pixel edge interpolation on top and bottom crossings
                                var topEdge = Double(runStartY)
                                if sIdx > 0 {
                                    let lIn = effLum(sIdx)
                                    let lOut = effLum(sIdx - 1)
                                    if lIn > lOut {
                                        let frac = max(0.0, min(1.0, (lIn - runStartThresh) / (lIn - lOut)))
                                        topEdge = Double(runStartY) - frac
                                    }
                                }
                                var botEdge = Double(runEndY)
                                if eIdx + 1 < padLen {
                                    let lIn = effLum(eIdx)
                                    let lOut = effLum(eIdx + 1)
                                    if lIn > lOut {
                                        let frac = max(0.0, min(1.0, (lIn - lastThresh) / (lIn - lOut)))
                                        botEdge = Double(runEndY) + frac
                                    }
                                }
                                let midY = 0.5 * (topEdge + botEdge)
                                if peaks.last.map({ midY - $0 >= minPeakSpacing }) ?? true {
                                    peaks.append(midY)
                                }
                            }
                        }
                    }
                    runStartY = -1
                    runPeakLum = 0.0
                }
            }
            // Note: runs still active at `yBot - 1` are clipped by the bottom edge, so omit intentionally.

            // 3. Associate detected peaks to downward-moving tracks in this lane.
            var usedTrackIndices = Set<Int>()
            let maxDt = 0.09 // max frame gap (90ms)
            for peakY in peaks {
                var matchedIdx: Int?
                var matchedDist = Double.greatestFiniteMagnitude
                for (ti, tr) in activeTracks[lane].enumerated() where !usedTrackIndices.contains(ti) {
                    let dt = timestampSec - tr.lastSeenTime
                    guard dt > 0.002 && dt <= maxDt else { continue }
                    let dy = peakY - tr.lastY
                    // Must move downward (`dy > 0`) within plausible scroll speed (150 .. 7000 px/sec)
                    let minDy = max(1.0, 150.0 * dt)
                    let maxDy = max(35.0, 7000.0 * dt)
                    guard dy >= minDy && dy <= maxDy else { continue }

                    let expectedY: Double = {
                        // Use rock-solid smoothed session scroll speed during active steady-BPM play
                        // (eliminates 2-frame finite-difference noise on dense streams), and switch to the
                        // track's own measured velocity after a >= 1.5s song break or during BPM shifts!
                        if let estV = estimatedSpeedPxPerSec,
                           (timestampSec - lastFinalizedWallSec) < 1.5,
                           speedDisagreementCount == 0 {
                            return tr.lastY + estV * dt
                        }
                        if tr.samples.count >= 2 {
                            let prev = tr.samples[tr.samples.count - 2]
                            let prevDt = tr.lastSeenTime - prev.t
                            if prevDt > 0.002 {
                                let v = (tr.lastY - prev.y) / prevDt
                                return tr.lastY + v * dt
                            }
                        }
                        if let estV = estimatedSpeedPxPerSec {
                            return tr.lastY + estV * dt
                        }
                        return peakY
                    }()
                    let dist = abs(peakY - expectedY)
                    let tol = max(24.0, 0.10 * gearSpan)
                    if dist < tol && dist < matchedDist {
                        matchedDist = dist
                        matchedIdx = ti
                    }
                }

                if let ti = matchedIdx {
                    activeTracks[lane][ti].samples.append((t: timestampSec, y: peakY))
                    activeTracks[lane][ti].lastSeenTime = timestampSec
                    activeTracks[lane][ti].lastY = peakY
                    usedTrackIndices.insert(ti)
                } else if peakY <= Double(yTop) + Double(scanHeight) * 0.65 {
                    // Only spawn new tracks in the upper 65% of the scan band so mid-band noise is ignored
                    var fresh = ActiveTrack()
                    fresh.samples.append((t: timestampSec, y: peakY))
                    fresh.lastSeenTime = timestampSec
                    fresh.lastY = peakY
                    activeTracks[lane].append(fresh)
                    usedTrackIndices.insert(activeTracks[lane].count - 1)
                }
            }

            // 4. Finalize tracks that exited the bottom of the scan window or timed out.
            var remaining: [ActiveTrack] = []
            for tr in activeTracks[lane] {
                let stale = (timestampSec - tr.lastSeenTime) > 0.055
                let nearExit = tr.lastY >= Double(yBot) - Double(wideOff) * 0.7
                if stale || (nearExit && tr.samples.count >= 4) {
                    if let arrival = finalizeTrack(
                        tr,
                        lane: lane,
                        judgeYPx: Double(judgeYPx),
                        gearSpan: gearSpan,
                        minTravelPx: max(18.0, Double(scanHeight) * 0.25)
                    ) {
                        emitted.append(arrival)
                    }
                } else {
                    remaining.append(tr)
                }
            }
            activeTracks[lane] = remaining
        }

        // Drop simultaneous flash / scene-wipe bursts (>= laneCount + 2 arrivals emitted on a single frame)
        if emitted.count >= laneCount + 2 {
            return []
        }
        return emitted
    }

    /// Flushes any tracks still in flight at the end of a recording session.
    public func flushRemaining(judgeYPx: Double, gearSpan: Double) -> [NoteArrivalEvent] {
        var out: [NoteArrivalEvent] = []
        let minTravel = max(18.0, gearSpan * 0.56 * 0.25)
        for lane in 0..<activeTracks.count {
            for tr in activeTracks[lane] {
                if let arrival = finalizeTrack(tr, lane: lane, judgeYPx: judgeYPx, gearSpan: gearSpan, minTravelPx: minTravel) {
                    out.append(arrival)
                }
            }
            activeTracks[lane].removeAll()
        }
        return out
    }

    private func finalizeTrack(
        _ tr: ActiveTrack,
        lane: Int,
        judgeYPx: Double,
        gearSpan: Double,
        minTravelPx: Double
    ) -> NoteArrivalEvent? {
        guard tr.samples.count >= 4 else { return nil }
        let dyTotal = tr.samples.last!.y - tr.samples.first!.y
        guard dyTotal >= minTravelPx else { return nil }

        let t0 = tr.samples[0].t
        let n = Double(tr.samples.count)

        var sumT = 0.0, sumY = 0.0, sumTT = 0.0, sumTY = 0.0
        for s in tr.samples {
            let dt = s.t - t0
            sumT += dt
            sumY += s.y
            sumTT += dt * dt
            sumTY += dt * s.y
        }
        let denom = n * sumTT - sumT * sumT
        guard denom > 1e-9 else { return nil }

        let v = (n * sumTY - sumT * sumY) / denom // px/sec
        let a = (sumY - v * sumT) / n
        guard v >= 200.0 && v <= 7000.0 else { return nil }

        // Check linear fit quality FIRST so non-linear flash/HUD noise never perturbs scroll speed tracking!
        var errSum = 0.0
        for s in tr.samples {
            let pred = a + v * (s.t - t0)
            errSum += abs(s.y - pred)
        }
        let meanResidual = errSum / n
        let maxAllowedResidual = max(4.5, gearSpan * 0.011)
        guard meanResidual <= maxAllowedResidual else { return nil }

        // Extrapolate exact sub-millisecond arrival time at `judgeYPx`
        let dtArrival = (judgeYPx - a) / v
        let tArrival = t0 + dtArrival
        // Reject impossible extrapolations (too far in past or > 0.65s in future)
        guard dtArrival > 0 && (tArrival - tr.lastSeenTime) >= -0.05 && (tArrival - tr.lastSeenTime) <= 0.65 else {
            return nil
        }

        // Deduplicate against ALL recent arrivals on this lane within 35ms (prevents split-track triple emission!)
        if recentLaneArrivals[lane].contains(where: { abs(tArrival - $0) < 0.035 }) {
            return nil
        }

        // Reject isolated wild speed outliers once session scroll speed is established,
        // while preserving clean adaptation after >= 1.5s breaks between songs or 3 consecutive valid BPM-shifted tracks.
        let isAfterBreak = (tr.lastSeenTime - lastFinalizedWallSec) >= 1.5
        var didResetSpeedForBPMShift = false
        if !isAfterBreak, let estV = estimatedSpeedPxPerSec, speedObservationCount >= 6 {
            if v < estV * 0.45 || v > estV * 2.15 {
                speedDisagreementCount += 1
                if speedDisagreementCount < 3 {
                    return nil
                }
                estimatedSpeedPxPerSec = v
                speedObservationCount = 1
                speedDisagreementCount = 0
                didResetSpeedForBPMShift = true
            }
        }

        lastEmittedArrival[lane] = tArrival
        recentLaneArrivals[lane].append(tArrival)
        if recentLaneArrivals[lane].count > 16 {
            recentLaneArrivals[lane].removeFirst(recentLaneArrivals[lane].count - 16)
        }

        // Update scroll speed estimate cleanly across BPM/song transitions
        if !didResetSpeedForBPMShift {
            if isAfterBreak {
                estimatedSpeedPxPerSec = v
                speedObservationCount = 1
                speedDisagreementCount = 0
            } else if let prevV = estimatedSpeedPxPerSec {
                if abs(v - prevV) / prevV < 0.28 {
                    estimatedSpeedPxPerSec = prevV * 0.85 + v * 0.15
                    speedObservationCount += 1
                    speedDisagreementCount = 0
                } else {
                    speedDisagreementCount += 1
                    if speedDisagreementCount >= 3 {
                        estimatedSpeedPxPerSec = v
                        speedObservationCount = 1
                        speedDisagreementCount = 0
                    }
                }
            } else {
                estimatedSpeedPxPerSec = v
                speedObservationCount = 1
            }
        }
        lastFinalizedWallSec = max(lastFinalizedWallSec, tr.lastSeenTime)

        totalArrivalsEmitted += 1
        return NoteArrivalEvent(
            lane: lane,
            arrivalTimeSec: tArrival,
            scrollSpeedPxPerSec: v,
            observations: tr.samples.count,
            fitResidualPx: meanResidual
        )
    }
}

/// Pairs hardware key presses to predicted note arrivals and solves the exact recommended DJMAX judgment timing.
public enum SyncEstimator {
    /// DJMAX RESPECT V Normal (Freestyle) MAX 100% half-window = `125 / 3 = 41.6667 ms`.
    public static let normalMax100HalfWindowMs: Double = SyncJudgmentWindow.normal.halfWindowMs
    /// Supported DJMAX in-game judgment timing bounds (`-100 ... +100`).
    public static let minInGameTiming: Int = -100
    public static let maxInGameTiming: Int = 100
    /// Real DJMAX grade scoring weights (`100%, 90%, ..., 10%, 1%, BREAK`).
    private static let gradePoints: [Double] = [1.0, 0.9, 0.8, 0.7, 0.6, 0.5, 0.4, 0.3, 0.2, 0.1, 0.01, 0.0]

    /// Matches key-down events against note arrival events per lane and computes full sync statistics.
    /// `fallbackZeroBiasAtTimingZeroMs` is the previously locked hardware capture bias at `판정 타이밍 조절 = 0`.
    public static func analyze(
        arrivals: [NoteArrivalEvent],
        keyEvents: [LaneKeyPressEvent],
        gameLabels: [GameJudgmentLabelEvent] = [],
        mode: SyncSessionMode = .autoCenter,
        judgmentWindow: SyncJudgmentWindow = .normal,
        currentInGameTiming: Int,
        fallbackZeroBiasAtTimingZeroMs: Double? = nil,
        expectedLaneCount: Int? = nil,
        matchWindowMs: Double = 135.0,
        chatterThresholdMs: Double = 25.0,
        captureAverageFPS: Double? = nil,
        captureGapStats: SyncCaptureGapStats? = nil,
        baselineCIHalfWidthMs: Double? = nil,
        baselineWasManualLock: Bool = false,
        baselineIsUnverifiedLegacy: Bool = false,
        baselineEnvMismatch: Bool = false
    ) -> SyncAnalysisReport {
        // Pass 1 center hint & window: supports high ±100 timings (Bluetooth/TV) without truncating fast/slow hits!
        let pass1CenterMs: Double
        let pass1WindowMs: Double
        if let b0 = fallbackZeroBiasAtTimingZeroMs {
            pass1CenterMs = -(b0 + Double(currentInGameTiming))
            pass1WindowMs = max(matchWindowMs, 135.0)
        } else {
            pass1CenterMs = -(Double(currentInGameTiming) + 20.0)
            pass1WindowMs = max(matchWindowMs, 155.0 + Double(abs(currentInGameTiming)))
        }

        // Pre-sort raw arrivals per lane so the chatter filter can distinguish genuine rapid jacks
        // (e.g. 70ms hold + 10ms release-to-press gap on a 100ms 16th-note jack with two separate notes!)
        // from mechanical switch bounce on a single note.
        let sortedRawArrivals = arrivals.sorted(by: { $0.arrivalTimeSec < $1.arrivalTimeSec })
        var rawArrivalTimesByLane: [Int: [Double]] = [:]
        for a in sortedRawArrivals {
            rawArrivalTimesByLane[a.lane, default: []].append(a.arrivalTimeSec)
        }

        func hasDistinctSecondArrival(lane: Int, prevDown: Double, curDown: Double) -> Bool {
            guard let laneArrs = rawArrivalTimesByLane[lane], laneArrs.count >= 2 else { return false }
            let winSec = (pass1WindowMs + 25.0) / 1000.0
            let expectedArrForCur = curDown - pass1CenterMs / 1000.0
            let expectedArrForPrev = prevDown - pass1CenterMs / 1000.0
            // Look for two distinct arrivals (>= 45ms apart) matching prevDown and curDown respectively
            var matchedPrevArr: Double?
            var matchedCurArr: Double?
            for at in laneArrs {
                if at < expectedArrForPrev - winSec { continue }
                if at > expectedArrForCur + winSec { break }
                if matchedPrevArr == nil, abs(at - expectedArrForPrev) <= winSec {
                    matchedPrevArr = at
                }
                if let prevA = matchedPrevArr, at >= prevA + 0.045, abs(at - expectedArrForCur) <= winSec {
                    matchedCurArr = at
                    break
                }
            }
            return matchedPrevArr != nil && matchedCurArr != nil
        }

        // 1. Filter mechanical switch chatter (< 25ms bounce after key-up on the SAME physical switch),
        //    preserving legitimate rapid jacks when down-to-down >= 45ms and a distinct second note exists,
        //    and record physical hold intervals (with dropped-keyUp and 5B dual-center key protection).
        var lastUpBySwitch: [Int: Double] = [:]
        var lastDownBySwitch: [Int: Double] = [:]
        var openDownBySwitch: [Int: (lane: Int, start: Double)] = [:]
        var holdIntervalsByLane: [Int: [(start: Double, end: Double, switchKey: Int, isExplicitRelease: Bool)]] = [:]
        var keyDownsByLane: [Int: [Double]] = [:]
        var unfilteredKeyDownsByLane: [Int: [Double]] = [:]
        var keyDownsWithSwitchByLane: [Int: [(t: Double, switchKey: Int)]] = [:]
        var allKeyDownTimes: [Double] = []
        var rawKeyDownTimes: [Double] = []
        var shortTapKeyDownTimes: [Double] = []
        var longHoldStartTimes: [Double] = []
        var chatterByLane: [Int: Int] = [:]
        var chatterCount = 0
        var totalKeyPresses = 0

        for ev in keyEvents.sorted(by: { $0.timestampSec < $1.timestampSec }) {
            let switchKey = ev.keyCode.map { Int($0) } ?? (-1 - ev.lane)
            if ev.isDown {
                rawKeyDownTimes.append(ev.timestampSec)
                unfilteredKeyDownsByLane[ev.lane, default: []].append(ev.timestampSec)
                if let lastUp = lastUpBySwitch[switchKey], (ev.timestampSec - lastUp) * 1000.0 < chatterThresholdMs {
                    let downGapMs = lastDownBySwitch[switchKey].map { (ev.timestampSec - $0) * 1000.0 } ?? 999.0
                    let isRealRapidJack = downGapMs >= 30.0
                        && lastDownBySwitch[switchKey].map { hasDistinctSecondArrival(lane: ev.lane, prevDown: $0, curDown: ev.timestampSec) } == true
                    if !isRealRapidJack {
                        chatterCount += 1
                        chatterByLane[ev.lane, default: 0] += 1
                        continue
                    }
                }
                lastDownBySwitch[switchKey] = ev.timestampSec
                totalKeyPresses += 1
                keyDownsByLane[ev.lane, default: []].append(ev.timestampSec)
                keyDownsWithSwitchByLane[ev.lane, default: []].append((t: ev.timestampSec, switchKey: switchKey))
                allKeyDownTimes.append(ev.timestampSec)
                // Always overwrite any stale unclosed hold on a fresh keyDown so a single dropped keyUp
                // can never merge across subsequent notes and falsely filter out a lane.
                if let stale = openDownBySwitch[switchKey] {
                    shortTapKeyDownTimes.append(stale.start)
                }
                openDownBySwitch[switchKey] = (lane: ev.lane, start: ev.timestampSec)
            } else {
                lastUpBySwitch[switchKey] = ev.timestampSec
                if let open = openDownBySwitch.removeValue(forKey: switchKey) {
                    let duration = ev.timestampSec - open.start
                    let cappedEnd = min(ev.timestampSec, open.start + 10.0)
                    holdIntervalsByLane[open.lane, default: []].append((
                        start: open.start,
                        end: cappedEnd,
                        switchKey: switchKey,
                        isExplicitRelease: true
                    ))
                    if duration >= 0.160 {
                        longHoldStartTimes.append(open.start)
                    } else {
                        shortTapKeyDownTimes.append(open.start)
                    }
                }
            }
        }
        for (switchKey, open) in openDownBySwitch {
            // Cap unclosed end-of-session hold to a realistic max long-note duration (6s) instead of infinity.
            holdIntervalsByLane[open.lane, default: []].append((
                start: open.start,
                end: open.start + 6.0,
                switchKey: switchKey,
                isExplicitRelease: false
            ))
            shortTapKeyDownTimes.append(open.start)
        }
        shortTapKeyDownTimes.sort()
        longHoldStartTimes.sort()
        rawKeyDownTimes.sort()

        // 1.5. Filter fake long-note body arrivals while the same lane key is already physically held down
        //      (inspired by DmJudge `Matcher.held_since`): first estimate a preliminary coarse global offset
        //      in `.autoCenter` over the valid DJMAX timing domain (`T_opt in [-110, +110]`) so large initial
        //      mismatches (e.g. T = -90 vs optimal +55 -> 145ms away!) align holds to the true note heads and
        //      NEVER classify real 200ms tap notes as fake long-note bodies!
        let holdAlignCenterMs: Double = {
            guard mode == .autoCenter && sortedRawArrivals.count >= 12 else { return pass1CenterMs }
            let radiusMs = 22.0
            let stepMs = 5.0
            let gridMin: Double
            let gridMax: Double
            if let b0 = fallbackZeroBiasAtTimingZeroMs {
                gridMin = min(pass1CenterMs - 90.0, -(b0 + 110.0))
                gridMax = max(pass1CenterMs + 90.0, -(b0 - 110.0))
            } else {
                let halfSpan = max(radiusMs, pass1WindowMs - radiusMs)
                gridMin = pass1CenterMs - halfSpan
                gridMax = pass1CenterMs + halfSpan
            }
            let numBins = max(1, Int(((gridMax - gridMin) / stepMs).rounded()) + 1)
            var binCounts = [Int](repeating: 0, count: numBins)
            let maxRangeSec = (max(abs(gridMin), abs(gridMax)) + radiusMs) / 1000.0 + 0.02
            for (lane, laneArrs) in rawArrivalTimesByLane {
                let presses = keyDownsByLane[lane] ?? []
                guard !presses.isEmpty else { continue }
                var pStart = 0
                var hitMarks = [Int](repeating: -1, count: numBins)
                for (ai, arrT) in laneArrs.enumerated() {
                    while pStart < presses.count && presses[pStart] < arrT - maxRangeSec {
                        pStart += 1
                    }
                    var pi = pStart
                    while pi < presses.count && presses[pi] <= arrT + maxRangeSec {
                        let diffMs = (presses[pi] - arrT) * 1000.0
                        let loBin = max(0, Int(ceil((diffMs - radiusMs - gridMin) / stepMs)))
                        let hiBin = min(numBins - 1, Int(floor((diffMs + radiusMs - gridMin) / stepMs)))
                        if loBin <= hiBin {
                            for b in loBin...hiBin where hitMarks[b] != ai {
                                hitMarks[b] = ai
                                binCounts[b] += 1
                            }
                        }
                        pi += 1
                    }
                }
            }
            var bestBin = -1
            var bestScore = -1.0
            for b in 0..<numBins where binCounts[b] > 0 {
                let center = gridMin + Double(b) * stepMs
                let score = Double(binCounts[b]) - abs(center - pass1CenterMs) * 1e-4
                if score > bestScore {
                    bestScore = score
                    bestBin = b
                }
            }
            guard bestBin >= 0 && binCounts[bestBin] >= 10 else { return pass1CenterMs }
            return gridMin + Double(bestBin) * stepMs
        }()

        let holdPreSec = 0.120
        let holdReleaseMarginSec = 0.020
        var heldBodyDrops = 0
        var sortedArrivals: [NoteArrivalEvent] = []
        sortedArrivals.reserveCapacity(sortedRawArrivals.count)
        for a in sortedRawArrivals {
            let expectedPressSec = a.arrivalTimeSec + holdAlignCenterMs / 1000.0
            let holds = holdIntervalsByLane[a.lane] ?? []
            let laneSwitchDowns = keyDownsWithSwitchByLane[a.lane] ?? []
            let isHeldBody = holds.contains { hold in
                guard hold.start <= expectedPressSec - holdPreSec && hold.end >= expectedPressSec + holdReleaseMarginSec else {
                    return false
                }
                let startDiffMs = (hold.start - a.arrivalTimeSec) * 1000.0
                guard abs(startDiffMs - holdAlignCenterMs) > pass1WindowMs else { return false }
                let hasOtherSwitchFreshPress = laneSwitchDowns.contains { kd in
                    kd.switchKey != hold.switchKey
                        && abs((kd.t - a.arrivalTimeSec) * 1000.0 - holdAlignCenterMs) <= pass1WindowMs
                }
                return !hasOtherSwitchFreshPress
            }
            if isHeldBody {
                heldBodyDrops += 1
            } else {
                sortedArrivals.append(a)
            }
        }

        // Active-song key window: trims isolated menu/warmup taps separated by >= 1.2s breaks before/after
        // the song, while EXPANDING continuously through unbroken gameplay presses (gap <= 1.2s) so partial
        // lead-in/lead-out blind segments are NEVER silently discarded from the detection/match denominator!
        let activeKeyWindow: (rawKeys: [Double], filteredKeys: [Double], longHoldCount: Int, shortTapKeys: [Double], winLo: Double, winHi: Double) = {
            if sortedArrivals.count >= 20,
               let firstArr = sortedArrivals.first?.arrivalTimeSec,
               let lastArr = sortedArrivals.last?.arrivalTimeSec,
               !rawKeyDownTimes.isEmpty {
                var winLo = firstArr - 1.5
                var winHi = lastArr + 1.5
                let maxContinuousGap = 1.2
                if let firstInIdx = rawKeyDownTimes.firstIndex(where: { $0 >= winLo && $0 <= winHi }) {
                    var i = firstInIdx
                    while i > 0 && (rawKeyDownTimes[i] - rawKeyDownTimes[i - 1]) <= maxContinuousGap {
                        i -= 1
                    }
                    winLo = min(winLo, rawKeyDownTimes[i] - 0.05)
                }
                if let lastInIdx = rawKeyDownTimes.lastIndex(where: { $0 >= winLo && $0 <= winHi }) {
                    var j = lastInIdx
                    while j + 1 < rawKeyDownTimes.count && (rawKeyDownTimes[j + 1] - rawKeyDownTimes[j]) <= maxContinuousGap {
                        j += 1
                    }
                    winHi = max(winHi, rawKeyDownTimes[j] + 0.05)
                }
                return (
                    rawKeys: rawKeyDownTimes.filter { $0 >= winLo && $0 <= winHi },
                    filteredKeys: allKeyDownTimes.filter { $0 >= winLo && $0 <= winHi },
                    longHoldCount: longHoldStartTimes.filter { $0 >= winLo && $0 <= winHi }.count,
                    shortTapKeys: shortTapKeyDownTimes.filter { $0 >= winLo && $0 <= winHi },
                    winLo: winLo,
                    winHi: winHi
                )
            }
            return (
                rawKeys: rawKeyDownTimes,
                filteredKeys: allKeyDownTimes,
                longHoldCount: longHoldStartTimes.count,
                shortTapKeys: shortTapKeyDownTimes,
                winLo: -Double.infinity,
                winHi: Double.infinity
            )
        }()

        // Blind / low-detection check (long-note & menu-warmup aware):
        let detectionFlags: (low: Bool, severe: Bool) = {
            let denomKeys = activeKeyWindow.rawKeys.count
            guard denomKeys >= 100 else { return (false, false) }
            let expectedTapPresses = max(0, denomKeys - activeKeyWindow.longHoldCount)
            let overallRatio = Double(sortedArrivals.count) / Double(denomKeys)
            let effectiveRatio: Double = {
                guard expectedTapPresses >= 40 else { return overallRatio }
                return max(overallRatio, Double(sortedArrivals.count) / Double(expectedTapPresses))
            }()
            let severeLow = effectiveRatio < 0.35
            let overallLow = effectiveRatio < 0.55
            var consecutiveLowChunks = 0
            var blindTriggered = false
            let arrivalTimes = sortedArrivals.map(\.arrivalTimeSec)
            let chunkKeys = (activeKeyWindow.shortTapKeys.count >= 100) ? activeKeyWindow.shortTapKeys : activeKeyWindow.filteredKeys
            var aPtr = 0
            let chunkSize = 50
            var idx = 0
            while idx + chunkSize <= chunkKeys.count {
                let tStart = chunkKeys[idx]
                let tEnd = chunkKeys[idx + chunkSize - 1]
                var hasSongBreak = false
                if (tEnd - tStart) < 40.0 {
                    for k in (idx + 1)..<(idx + chunkSize) {
                        if (chunkKeys[k] - chunkKeys[k - 1]) > 2.5 {
                            hasSongBreak = true
                            break
                        }
                    }
                } else {
                    hasSongBreak = true
                }
                if !hasSongBreak {
                    while aPtr < arrivalTimes.count && arrivalTimes[aPtr] < tStart - 0.15 {
                        aPtr += 1
                    }
                    var cnt = 0
                    var p = aPtr
                    while p < arrivalTimes.count && arrivalTimes[p] <= tEnd + 0.15 {
                        cnt += 1
                        p += 1
                    }
                    if cnt < 22 {
                        consecutiveLowChunks += 1
                        if consecutiveLowChunks >= 4 {
                            blindTriggered = true
                            break
                        }
                    } else {
                        consecutiveLowChunks = 0
                    }
                } else {
                    consecutiveLowChunks = 0
                }
                idx += chunkSize
            }
            return (overallLow || blindTriggered, severeLow)
        }()
        let isLowDetectionWarning = detectionFlags.low
        let isSevereDetectionFailure = detectionFlags.severe

        // 2. Two-pass centered pairing per lane with cross-correlation anti-aliasing on periodic jacks:
        var arrivalsByLane: [Int: [NoteArrivalEvent]] = [:]
        for a in sortedArrivals {
            arrivalsByLane[a.lane, default: []].append(a)
        }

        func pairHits(
            centerMs: Double,
            windowMs: Double,
            pressesByLane: [Int: [Double]]
        ) -> [(lane: Int, arrivalTimeSec: Double, pressTimeSec: Double, rawErrorMs: Double, gameLabel: Int)] {
            var out: [(lane: Int, arrivalTimeSec: Double, pressTimeSec: Double, rawErrorMs: Double, gameLabel: Int)] = []
            for lane in arrivalsByLane.keys.sorted() {
                let laneArrivals = arrivalsByLane[lane] ?? []
                let presses = pressesByLane[lane] ?? []
                guard !laneArrivals.isEmpty && !presses.isEmpty else { continue }

                struct CandidatePair {
                    let ai: Int
                    let pi: Int
                    let dist: Double
                    let diffMs: Double
                }
                var candidates: [CandidatePair] = []
                candidates.reserveCapacity(laneArrivals.count * 2)
                var pStart = 0
                let windowSec = (windowMs + abs(centerMs)) / 1000.0 + 0.02
                for (ai, arr) in laneArrivals.enumerated() {
                    while pStart < presses.count && presses[pStart] < arr.arrivalTimeSec - windowSec {
                        pStart += 1
                    }
                    var pi = pStart
                    while pi < presses.count && presses[pi] <= arr.arrivalTimeSec + windowSec {
                        let diffMs = (presses[pi] - arr.arrivalTimeSec) * 1000.0
                        let dist = abs(diffMs - centerMs)
                        if dist <= windowMs {
                            candidates.append(CandidatePair(ai: ai, pi: pi, dist: dist, diffMs: diffMs))
                        }
                        pi += 1
                    }
                }
                candidates.sort { a, b in
                    if a.dist != b.dist { return a.dist < b.dist }
                    return a.ai < b.ai
                }

                var usedArr = [Bool](repeating: false, count: laneArrivals.count)
                var usedPress = [Bool](repeating: false, count: presses.count)
                for c in candidates {
                    if !usedArr[c.ai] && !usedPress[c.pi] {
                        usedArr[c.ai] = true
                        usedPress[c.pi] = true
                        out.append((
                            lane: lane,
                            arrivalTimeSec: laneArrivals[c.ai].arrivalTimeSec,
                            pressTimeSec: presses[c.pi],
                            rawErrorMs: c.diffMs,
                            gameLabel: 0
                        ))
                    }
                }
            }
            out.sort { $0.pressTimeSec < $1.pressTimeSec }
            return out
        }

        // Cross-correlation Pass-1 unimodal offset search for Auto-Center:
        // Finds the true global timing shift by maximizing unique matched arrivals across candidate offsets
        // (prevents 1-beat phase slip on 100ms periodic jacks when initial error exceeds 50ms, AND detects
        // genuinely unidentifiable unbroken periodic streams where two distinct shifts tie within 8%!).
        var isPeriodicAmbiguityWarning = false
        var effectivePass1Center = pass1CenterMs
        if mode == .autoCenter && sortedArrivals.count >= 12 {
            // Identify isolated arrivals (nearest same-lane neighbor >= 220ms away — immune to periodic aliasing!)
            var isolatedByLane: [Int: [Bool]] = [:]
            for (lane, laneArrs) in arrivalsByLane {
                var flags = [Bool](repeating: false, count: laneArrs.count)
                for i in laneArrs.indices {
                    let prevGap = (i > 0) ? (laneArrs[i].arrivalTimeSec - laneArrs[i - 1].arrivalTimeSec) : 10.0
                    let nextGap = (i + 1 < laneArrs.count) ? (laneArrs[i + 1].arrivalTimeSec - laneArrs[i].arrivalTimeSec) : 10.0
                    if prevGap >= 0.220 && nextGap >= 0.220 {
                        flags[i] = true
                    }
                }
                isolatedByLane[lane] = flags
            }

            let radiusMs = 22.0
            let stepMs = 5.0
            // Search the full physically valid DJMAX timing domain `T_opt in [-110, +110]` (`raw = -(B0 + T_opt)`)
            // so even extreme initial mismatches (e.g. T = -90 vs optimal +55 -> 145ms away!) always see the true peak,
            // while still excluding physically impossible >±110ms wrong-lane shifts!
            let gridMin: Double
            let gridMax: Double
            if let b0 = fallbackZeroBiasAtTimingZeroMs {
                gridMin = min(pass1CenterMs - 90.0, -(b0 + 110.0))
                gridMax = max(pass1CenterMs + 90.0, -(b0 - 110.0))
            } else {
                let halfSpan = max(radiusMs, pass1WindowMs - radiusMs)
                gridMin = pass1CenterMs - halfSpan
                gridMax = pass1CenterMs + halfSpan
            }
            let numBins = max(1, Int(((gridMax - gridMin) / stepMs).rounded()) + 1)
            var binCounts = [Int](repeating: 0, count: numBins)
            var binIsoCounts = [Int](repeating: 0, count: numBins)

            for (lane, laneArrs) in arrivalsByLane {
                let presses = keyDownsByLane[lane] ?? []
                guard !presses.isEmpty else { continue }
                let isoFlags = isolatedByLane[lane] ?? []
                let maxRangeSec = (max(abs(gridMin), abs(gridMax)) + radiusMs) / 1000.0 + 0.02
                var pStart = 0
                var hitMarks = [Int](repeating: -1, count: numBins)
                for (ai, arr) in laneArrs.enumerated() {
                    while pStart < presses.count && presses[pStart] < arr.arrivalTimeSec - maxRangeSec {
                        pStart += 1
                    }
                    let isIso = ai < isoFlags.count && isoFlags[ai]
                    var pi = pStart
                    while pi < presses.count && presses[pi] <= arr.arrivalTimeSec + maxRangeSec {
                        let diffMs = (presses[pi] - arr.arrivalTimeSec) * 1000.0
                        let loBin = max(0, Int(ceil((diffMs - radiusMs - gridMin) / stepMs)))
                        let hiBin = min(numBins - 1, Int(floor((diffMs + radiusMs - gridMin) / stepMs)))
                        if loBin <= hiBin {
                            for b in loBin...hiBin where hitMarks[b] != ai {
                                hitMarks[b] = ai
                                binCounts[b] += 1
                                if isIso { binIsoCounts[b] += 1 }
                            }
                        }
                        pi += 1
                    }
                }
            }

            var bestBin = -1
            var bestScore = -1.0
            for b in 0..<numBins {
                let cnt = binCounts[b]
                guard cnt > 0 else { continue }
                let center = gridMin + Double(b) * stepMs
                // Isolated arrivals act as anti-aliasing tie-breakers; tiny proximity tie-breaker favors pass1CenterMs only on exact ties
                let score = Double(cnt) + Double(binIsoCounts[b]) * 0.5 - abs(center - pass1CenterMs) * 1e-4
                if score > bestScore {
                    bestScore = score
                    bestBin = b
                }
            }
            if bestBin >= 0 && binCounts[bestBin] >= 10 {
                let primaryCenter = gridMin + Double(bestBin) * stepMs
                let primaryCount = binCounts[bestBin]
                let primaryIsoCount = binIsoCounts[bestBin]
                effectivePass1Center = primaryCenter

                // Check for competing periodic phase shift >= 45ms away (unbroken periodic jack ambiguity).
                // Require genuinely MATCHED isolated arrivals (`primaryIsoCount`, never unmatched isolated decoys!)
                // to clear a competing near-tied phase peak.
                var secondCount = 0
                var secondIsoCount = 0
                for b in 0..<numBins {
                    let c = gridMin + Double(b) * stepMs
                    if abs(c - primaryCenter) >= 45.0 {
                        if binCounts[b] > secondCount {
                            secondCount = binCounts[b]
                        }
                        if binCounts[b] >= Int(Double(primaryCount) * 0.85) && binIsoCounts[b] > secondIsoCount {
                            secondIsoCount = binIsoCounts[b]
                        }
                    }
                }
                let hasUniqueIsolatedSupport = (primaryIsoCount >= 15 && primaryIsoCount >= secondIsoCount + 10)
                let minEventCount = min(sortedArrivals.count, rawKeyDownTimes.count)
                let hasUnexplainedEdgeEvents = minEventCount >= 40 && Double(primaryCount) < Double(minEventCount) * 0.98
                if primaryCount >= 40 && !hasUniqueIsolatedSupport
                    && (secondCount >= Int(Double(primaryCount) * 0.92)
                        || (hasUnexplainedEdgeEvents && secondCount >= Int(Double(primaryCount) * 0.85))) {
                    isPeriodicAmbiguityWarning = true
                }
            }
        }

        var rawHits = pairHits(
            centerMs: effectivePass1Center,
            windowMs: (mode == .autoCenter && abs(effectivePass1Center - pass1CenterMs) > 10.0)
                ? min(pass1WindowMs, 80.0)
                : pass1WindowMs,
            pressesByLane: keyDownsByLane
        )
        var pass2Center = effectivePass1Center
        var centeredWindow = pass1WindowMs
        if rawHits.count >= 10 {
            let coarseSorted = rawHits.map(\.rawErrorMs).sorted()
            // In Step 1 (intentional bimodal FAST + SLOW), center Pass 2 on the outer-quantile midpoint
            // so an unbalanced FAST/SLOW ratio (e.g. 40 FAST vs 160 SLOW) never drops the smaller cluster!
            pass2Center = (mode == .calibrateBaseline)
                ? 0.5 * (percentile(coarseSorted, 0.10) + percentile(coarseSorted, 0.90))
                : percentile(coarseSorted, 0.5)
            // In baseline calibration mode, keep a wide ±135ms centered window to preserve every intentional FAST/SLOW hit.
            // In auto-center mode, tighten to ±65ms around the player's true median so stray ghost arrivals never create 70..95ms tails!
            centeredWindow = (mode == .calibrateBaseline) ? min(pass1WindowMs, 135.0) : min(matchWindowMs, 65.0)
            let refined = pairHits(centerMs: pass2Center, windowMs: centeredWindow, pressesByLane: keyDownsByLane)
            if refined.count >= Int(Double(rawHits.count) * 0.7) {
                rawHits = refined
            }
        }

        // Pair Vision FAST/SLOW labels causally using integer 0.1ms (100µs) relative deltas so every
        // inclusion boundary is 100% invariant to absolute timestamp origin (0s vs 1,000,000s uptime!).
        // Drop ANY ambiguous label when:
        //   (A) ANY earlier non-chord physical key press (matched OR visually missed!) falls within
        //       `190.0ms` before `lbl` and `> 25.0ms` before the triggering beat, OR
        //   (B) ANY physical key inside the `±25.0ms` chord cluster around the triggering beat has NO
        //       matched visual note (prevents a missed FAST chord note from labeling its normal partner!).
        // Crucially, mark unlabeled hits overlapping a dropped ambiguous label as `ocrCensored = true` and
        // exclude them from the ML boundary fit so censored dense/missing beats never masquerade as MAX 100%!
        @inline(__always)
        func tenthsMs(_ deltaSec: Double) -> Int64 {
            Int64((deltaSec * 10_000.0).rounded())
        }
        let sortedLabels = gameLabels.sorted(by: { $0.timestampSec < $1.timestampSec })
        let ocrWindowLoTenths: Int64 = -100       // -10.0ms
        let ocrWindowHiTenths: Int64 = 1200       // +120.0ms
        let ocrRenderMinTenths: Int64 = 120       // +12.0ms
        let ocrChordRadiusTenths: Int64 = 250     // ±25.0ms
        let ocrAmbiguityLookbackTenths: Int64 = 1900 // 190.0ms
        var ocrCensored = [Bool](repeating: false, count: rawHits.count)

        for lbl in sortedLabels {
            var allInWindow: [(idx: Int, dt: Int64)] = []
            for idx in rawHits.indices {
                let dt = tenthsMs(lbl.timestampSec - rawHits[idx].pressTimeSec)
                if dt >= ocrWindowLoTenths && dt <= ocrWindowHiTenths {
                    allInWindow.append((idx: idx, dt: dt))
                }
            }
            guard !allInWindow.isEmpty else { continue }
            // Prefer hits that had at least 12ms to render onto the DJMAX judgment HUD; fall back if none >= 12ms
            let rendered = allInWindow.filter { $0.dt >= ocrRenderMinTenths }
            let pool = rendered.isEmpty ? allInWindow : rendered
            guard let mostRecent = pool.min(by: { $0.dt < $1.dt }) else { continue }
            let latestPressSec = rawHits[mostRecent.idx].pressTimeSec

            // (A) Earlier non-chord physical key press (including visually missed notes and 121..190ms delayed OCR)
            let hasEarlierNonChordBeat = allKeyDownTimes.contains { keyT in
                let dtFromLbl = tenthsMs(lbl.timestampSec - keyT)
                let gapBeforeLatest = tenthsMs(latestPressSec - keyT)
                return dtFromLbl <= ocrAmbiguityLookbackTenths && gapBeforeLatest > ocrChordRadiusTenths
            }
            // (B) Unmatched physical key inside the simultaneous chord cluster (`±25.0ms` around `latestPressSec`)
            let physicalChordCount = allKeyDownTimes.reduce(0) { acc, keyT in
                let chordDelta = abs(tenthsMs(keyT - latestPressSec))
                let dtFromLbl = tenthsMs(lbl.timestampSec - keyT)
                return acc + ((chordDelta <= ocrChordRadiusTenths && dtFromLbl >= ocrWindowLoTenths) ? 1 : 0)
            }
            let matchedChordCount = allInWindow.reduce(0) { acc, entry in
                let chordDelta = abs(tenthsMs(rawHits[entry.idx].pressTimeSec - latestPressSec))
                return acc + (chordDelta <= ocrChordRadiusTenths ? 1 : 0)
            }
            let hasUnmatchedChordKey = physicalChordCount > matchedChordCount

            if hasEarlierNonChordBeat || hasUnmatchedChordKey {
                // Censor all hits in the dropped ambiguous label's lookback window so they are treated as
                // missing OCR observations instead of false MAX 100% (`gameLabel == 0`) hits in ML!
                for idx in rawHits.indices {
                    let dt = tenthsMs(lbl.timestampSec - rawHits[idx].pressTimeSec)
                    if dt >= ocrWindowLoTenths && dt <= ocrAmbiguityLookbackTenths {
                        ocrCensored[idx] = true
                    }
                }
                continue
            }

            // Simultaneous chord cluster (within 25ms of the most recent triggering hit), targeting unlabeled hits only
            let chordCluster = pool.filter {
                rawHits[$0.idx].gameLabel == 0
                    && abs(tenthsMs(rawHits[$0.idx].pressTimeSec - latestPressSec)) <= ocrChordRadiusTenths
            }
            guard !chordCluster.isEmpty else { continue }
            let chosenIdx: Int
            if chordCluster.count == 1 {
                chosenIdx = chordCluster[0].idx
            } else if lbl.isFast {
                chosenIdx = chordCluster.min(by: { rawHits[$0.idx].rawErrorMs < rawHits[$1.idx].rawErrorMs })!.idx
            } else {
                chosenIdx = chordCluster.max(by: { rawHits[$0.idx].rawErrorMs < rawHits[$1.idx].rawErrorMs })!.idx
            }
            rawHits[chosenIdx].gameLabel = lbl.isFast ? -1 : 1
        }

        let hits = rawHits.map {
            MatchedNoteHit(
                lane: $0.lane,
                arrivalTimeSec: $0.arrivalTimeSec,
                pressTimeSec: $0.pressTimeSec,
                rawErrorMs: $0.rawErrorMs,
                gameLabel: $0.gameLabel
            )
        }

        let fastLabels = gameLabels.filter { $0.isFast }.count
        let slowLabels = gameLabels.filter { !$0.isFast }.count
        let matchedFastHits = hits.filter { $0.gameLabel < 0 }.count
        let matchedSlowHits = hits.filter { $0.gameLabel > 0 }.count

        let activeRawKeyCount = activeKeyWindow.rawKeys.count
        let activeExpectedTapPresses = max(0, activeRawKeyCount - activeKeyWindow.longHoldCount)
        let matchDenom = activeExpectedTapPresses >= 40 ? activeExpectedTapPresses : activeRawKeyCount
        let matchRatio: Double = matchDenom > 0 ? min(1.0, Double(hits.count) / Double(matchDenom)) : 0.0
        let arrivalMatchRatio: Double = sortedArrivals.count > 0 ? min(1.0, Double(hits.count) / Double(sortedArrivals.count)) : 0.0
        let isLowMatchRateWarning = (activeRawKeyCount >= 80 && matchRatio < 0.50)
            || (sortedArrivals.count >= 100 && arrivalMatchRatio < 0.50)
        let isSevereMatchFailure = (activeRawKeyCount >= 80 && matchRatio < 0.25)
            || (sortedArrivals.count >= 100 && arrivalMatchRatio < 0.25)
        let medianScrollSpeed: Double = {
            guard !sortedArrivals.isEmpty else { return 0.0 }
            let speeds = sortedArrivals.map(\.scrollSpeedPxPerSec).sorted()
            return percentile(speeds, 0.5)
        }()
        // Use active-gameplay FPS when `captureGapStats` is provided so menu/song-select pauses never falsely
        // degrade FPS checks; fall back to `captureAverageFPS` only when no gap stats were supplied (e.g. unit tests).
        let effectiveQualityFPS: Double? = {
            if let gapStats = captureGapStats {
                return gapStats.activePlayAverageFPS
            }
            return captureAverageFPS
        }()
        let isLowCaptureFPS = (effectiveQualityFPS ?? 60.0) < SyncCaptureQualityThresholds.lowCaptureFPS
        let isSustainedCaptureDropWarning = captureGapStats?.isSustainedFrameDropWarning ?? false
        let isHighSpeedLowFPSWarning: Bool = {
            guard let fps = effectiveQualityFPS, fps > 1.0, medianScrollSpeed > 2400.0 else { return false }
            return (fps * 270.0 / medianScrollSpeed) < 4.8
        }()

        let captureIssue: SyncCaptureQualityIssue? = {
            if let stats = captureGapStats {
                guard stats.activePlayFrameIntervals >= SyncCaptureQualityThresholds.minActivePlayFPSSamples,
                      let fps = stats.activePlayAverageFPS, fps.isFinite, fps > 0 else {
                    return .insufficientSamples
                }
                if stats.hasRepeatedStalls { return .repeatedStalls }
            }
            if isLowCaptureFPS { return .lowFPS }
            if isHighSpeedLowFPSWarning { return .highSpeed }
            if isSustainedCaptureDropWarning { return .sustainedGaps }
            return nil
        }()

        guard !hits.isEmpty else {
            return SyncAnalysisReport(
                sessionMode: mode,
                judgmentWindow: judgmentWindow,
                matchedNotes: 0,
                detectedArrivals: sortedArrivals.count,
                totalKeyPresses: totalKeyPresses,
                chatterCount: chatterCount,
                chatterByLane: chatterByLane,
                heldBodyDrops: heldBodyDrops,
                isLowDetectionWarning: isLowDetectionWarning,
                isSevereDetectionFailure: isSevereDetectionFailure,
                observedFastLabels: fastLabels,
                observedSlowLabels: slowLabels,
                matchedFastLabelHits: 0,
                matchedSlowLabelHits: 0,
                rawMedianErrorMs: 0,
                rawTrimmedMeanErrorMs: 0,
                captureZeroBiasMs: fallbackZeroBiasAtTimingZeroMs.map { $0 + Double(currentInGameTiming) } ?? 0.0,
                captureZeroBiasAtTimingZeroMs: fallbackZeroBiasAtTimingZeroMs ?? 0.0,
                zeroBiasCIHalfWidthMs: nil,
                zeroBiasLockedFromLabels: false,
                hasCalibratedZeroBias: fallbackZeroBiasAtTimingZeroMs != nil,
                effectiveMeanErrorMs: 0,
                alignedErrorsMs: [],
                jitterSDMs: 0,
                robustJitterMs: 0,
                perLaneMeanMs: [:],
                perLaneMatchCounts: [:],
                silentLaneIndices: [],
                blindLaneIndices: [],
                histogram: makeEmptyHistogram(),
                currentInGameTiming: currentInGameTiming,
                recommendedInGameTiming: currentInGameTiming,
                timingDelta: 0,
                currentMax100RatioPct: 0,
                projectedMax100RatioPct: 0,
                marginEarlyMs: 0,
                marginLateMs: 0,
                matchRatio: 0.0,
                arrivalMatchRatio: 0.0,
                isLowMatchRateWarning: isLowMatchRateWarning,
                isSevereMatchFailure: isSevereMatchFailure,
                isPeriodicAmbiguityWarning: isPeriodicAmbiguityWarning,
                isChatterSensitiveWarning: false,
                isBaselineUnverifiedWarning: false,
                isBaselineEnvMismatchWarning: false,
                isHighSpeedLowFPSWarning: isHighSpeedLowFPSWarning,
                isSustainedCaptureDropWarning: isSustainedCaptureDropWarning,
                captureQualityIssue: captureIssue,
                sessionAverageFPS: captureAverageFPS,
                captureAverageFPS: effectiveQualityFPS,
                captureGapStats: captureGapStats,
                outOfRangeHistogramCount: 0,
                isBaselineCalibrationReliable: false,
                confidence: .low,
                diagnosisText: "매칭된 노트가 없습니다. 기어 영역/판정선 위치와 레인 키 설정(예: D F J K / D F K L)이 실제 게임과 같은지 확인해 주세요."
            )
        }

        let rawErrors = hits.map { $0.rawErrorMs }
        let sortedRaw = rawErrors.sorted()
        let rawMedian = percentile(sortedRaw, 0.5)
        let rawTrimmedMean = trimmedMean(sortedRaw, trimFraction: 0.10)
        // Robust jitter (`IQR / 1.349`) is completely invariant to any constant capture bias `K`!
        let rawQ25 = percentile(sortedRaw, 0.25)
        let rawQ75 = percentile(sortedRaw, 0.75)
        let robustJitter = (rawQ75 - rawQ25) / 1.3489795
        let win = judgmentWindow.halfWindowMs

        // 3. Strict 2-Step Zero-Bias Policy:
        //    - `.autoCenter`: NEVER overwrites or re-solves B_0! Strictly applies locked B_0 + currentInGameTiming.
        //    - `.calibrateBaseline`: Solves exact B_0 from real FAST/SLOW boundary hits via distribution-free
        //      profile-likelihood ML at the selected judgment window (`Normal`/`Hard`/`Max`).
        let labeledHits = hits.filter { $0.gameLabel != 0 }
        // Exclude unlabeled hits whose causal window overlapped a dropped ambiguous OCR label so ML
        // treats them as censored/missing observations rather than false MAX 100% (`gameLabel == 0`) hits!
        let mlHits: [MatchedNoteHit] = hits.enumerated().compactMap { idx, h in
            (h.gameLabel == 0 && ocrCensored[idx]) ? nil : h
        }
        let mlResult: ZeroBiasMLResult? = {
            switch mode {
            case .autoCenter:
                // Never disturb locked B_0 during Auto-Center rounds!
                if fallbackZeroBiasAtTimingZeroMs != nil {
                    return nil
                }
                // Fallback only if caller ran autoCenter without any B_0 at all
                guard labeledHits.count >= 3 && mlHits.count >= 20 else { return nil }
                return solveCaptureZeroBiasMLResult(hits: mlHits, halfWindowMs: win)
            case .calibrateBaseline:
                guard labeledHits.count >= 3 && mlHits.count >= 20 else { return nil }
                return solveCaptureZeroBiasMLResult(hits: mlHits, halfWindowMs: win)
            }
        }()

        let effectiveBias: Double
        let biasAtTimingZero: Double
        if let solved = mlResult {
            effectiveBias = solved.biasMs
            biasAtTimingZero = solved.biasMs - Double(currentInGameTiming)
        } else if let b0 = fallbackZeroBiasAtTimingZeroMs {
            effectiveBias = b0 + Double(currentInGameTiming)
            biasAtTimingZero = b0
        } else {
            effectiveBias = 0.0
            biasAtTimingZero = 0.0
        }
        let biasLocked = mlResult != nil
        let hasCalibratedBias = (mlResult != nil) || (fallbackZeroBiasAtTimingZeroMs != nil)

        let alignedErrors = rawErrors.map { $0 + effectiveBias }
        let effectiveMean = rawTrimmedMean + effectiveBias
        let sd = standardDeviation(alignedErrors)

        // Per-lane mean & silent-lane check (catches DFKL vs DFJK key mismatch immediately!)
        var laneBuckets: [Int: [Double]] = [:]
        for h in hits {
            laneBuckets[h.lane, default: []].append(h.rawErrorMs + effectiveBias)
        }
        var perLaneMean: [Int: Double] = [:]
        var perLaneCounts: [Int: Int] = [:]
        for (lane, vals) in laneBuckets {
            perLaneMean[lane] = trimmedMean(vals.sorted(), trimFraction: 0.10)
            perLaneCounts[lane] = vals.count
        }
        let inferredLanes = expectedLaneCount ?? ((arrivals.map(\.lane).max() ?? 3) + 1)
        let silentLanes: [Int] = (hits.count >= 40)
            ? (0..<inferredLanes).filter { (perLaneCounts[$0] ?? 0) == 0 && (arrivalsByLane[$0]?.count ?? 0) >= 5 }
            : []

        // Per-lane visual visibility check (catches 1 missing/occluded lane like truncated gear width where
        // overall 75% match rate looks OK, while one active lane has 0%..50% detections and skews the average!).
        // Uses per-lane active non-long-hold key presses (merged across 5B dual center keys) so 70% long-note
        // charts stay clean while 40ms/200ms tap presses with missing lane visuals are reliably caught!
        var activeKeysByLane: [Int: Int] = [:]
        var activeExpectedTapKeysByLane: [Int: Int] = [:]
        for lane in 0..<inferredLanes {
            let lanePresses = (keyDownsByLane[lane] ?? []).filter { $0 >= activeKeyWindow.winLo && $0 <= activeKeyWindow.winHi }
            activeKeysByLane[lane] = lanePresses.count
            let laneLongHolds = (holdIntervalsByLane[lane] ?? []).filter { hold in
                hold.isExplicitRelease
                    && (hold.end - hold.start) >= 0.280
                    && hold.start >= activeKeyWindow.winLo
                    && hold.start <= activeKeyWindow.winHi
            }.count
            activeExpectedTapKeysByLane[lane] = max(0, lanePresses.count - laneLongHolds)
        }
        var laneMatchRates: [Int: Double] = [:]
        for lane in 0..<inferredLanes {
            let rawK = activeKeysByLane[lane] ?? 0
            let expK = activeExpectedTapKeysByLane[lane] ?? 0
            let denom = expK >= 20 ? expK : rawK
            if denom >= 20 {
                laneMatchRates[lane] = min(1.0, Double(perLaneCounts[lane] ?? 0) / Double(denom))
            }
        }
        var blindLanes: [Int] = []
        var hasPerLaneVisibilityDrop = false
        if hits.count >= 40 && laneMatchRates.count >= 2 {
            for lane in 0..<inferredLanes {
                guard let rate = laneMatchRates[lane] else { continue }
                let arrCount = arrivalsByLane[lane]?.count ?? 0
                let rawK = activeKeysByLane[lane] ?? 0
                let otherRates = laneMatchRates.filter { $0.key != lane }.map(\.value)
                let otherAvg = otherRates.isEmpty ? 0.0 : (otherRates.reduce(0.0, +) / Double(otherRates.count))
                // Severe blind lane: abundant physical presses (`>= 20`) with `< 25%` match rate OR zero arrivals
                // while other active lanes are being detected (`>= 50%`)!
                if otherAvg >= 0.50 && ((rawK >= 20 && arrCount == 0) || rate < 0.25) {
                    blindLanes.append(lane)
                } else if otherAvg >= 0.80 && rate < min(0.65, otherAvg * 0.70) {
                    // Partial per-lane drop (e.g. Lane 1 at 50% while Lanes 2-4 are at 100%) -> degrade confidence!
                    hasPerLaneVisibilityDrop = true
                }
            }
        }
        let effectiveLowDetectionWarning = isLowDetectionWarning || !blindLanes.isEmpty || hasPerLaneVisibilityDrop

        // Real DJMAX RATE (%) plateau recommendation & margins across -100 ... +100 (inspired by DmJudge `recommend()`).
        let rateRec = recommendTiming(
            alignedErrorsMs: alignedErrors,
            timingShiftMs: 0.0,
            playedTiming: currentInGameTiming,
            halfWindowMs: win
        )
        let delta = rateRec.delta
        let recommended = rateRec.recommendedTiming
        let curPct = rateRec.currentRatePct
        let projPct = rateRec.bestRatePct

        // Chatter sensitivity check: verify whether keeping vs dropping chatter shifts the recommendation by >= 2ms
        let isChatterSensitiveWarning: Bool = {
            guard chatterCount > 0 else { return false }
            let chatterRate = Double(chatterCount) / Double(max(1, rawKeyDownTimes.count))
            if chatterRate >= 0.05 { return true }
            guard mode == .autoCenter else { return false }
            let unfilteredHits = pairHits(centerMs: pass2Center, windowMs: centeredWindow, pressesByLane: unfilteredKeyDownsByLane)
            guard unfilteredHits.count >= 20 else { return false }
            let unfilteredAligned = unfilteredHits.map { $0.rawErrorMs + effectiveBias }
            let unfilteredRec = recommendTiming(
                alignedErrorsMs: unfilteredAligned,
                timingShiftMs: 0.0,
                playedTiming: currentInGameTiming,
                halfWindowMs: win
            )
            return abs(unfilteredRec.recommendedTiming - recommended) >= 2
        }()

        let hasTwoSidedCalibration = (matchedFastHits >= 8 && matchedSlowHits >= 8)
        let interiorBoundaryHits = alignedErrors.filter { abs($0) <= win + 8.0 }.count
        let mlCI = mlResult?.ciHalfWidthMs ?? 99.0
        let hasCaptureQualityDegradation = captureIssue != nil
        let isBaselineCalibrationReliable = (mode == .calibrateBaseline)
            && biasLocked
            && silentLanes.isEmpty
            && blindLanes.isEmpty
            && !isSevereDetectionFailure
            && !isSevereMatchFailure
            && !hasCaptureQualityDegradation
            && hasTwoSidedCalibration
            && mlCI <= 3.0
            && interiorBoundaryHits >= 6

        // Fail-closed: any stored Step-2 B₀ lacking a verified CI (`baselineCIHalfWidthMs == nil`) or marked manual/legacy
        // is treated as unverified so pre-upgrade / unverified baselines can NEVER report `.high` confidence!
        let isUnverifiedStoredBaseline = (!biasLocked && fallbackZeroBiasAtTimingZeroMs != nil)
            && (baselineWasManualLock || baselineIsUnverifiedLegacy || baselineCIHalfWidthMs == nil)
        let isBaselineUnverifiedWarning = (mode == .autoCenter && isUnverifiedStoredBaseline)
        let isBaselineEnvMismatchWarning = (mode == .autoCenter && !biasLocked && fallbackZeroBiasAtTimingZeroMs != nil && baselineEnvMismatch)
        let hasWideStoredBaseline = isUnverifiedStoredBaseline || baselineEnvMismatch || ((baselineCIHalfWidthMs ?? 99.0) > 3.0)
        let hasStrongZeroBias =
            (biasLocked && isBaselineCalibrationReliable)
            || (!biasLocked && fallbackZeroBiasAtTimingZeroMs != nil && !hasWideStoredBaseline)

        let confidence: SyncConfidenceLevel = {
            if !silentLanes.isEmpty || !blindLanes.isEmpty || isSevereDetectionFailure || isSevereMatchFailure || !hasCalibratedBias {
                return .low
            }
            if mode == .calibrateBaseline {
                if isBaselineCalibrationReliable {
                    return (effectiveLowDetectionWarning || isLowMatchRateWarning) ? .medium : .high
                } else if biasLocked && labeledHits.count >= 6 && mlCI <= 6.0 {
                    return .medium
                }
                return .low
            }
            if isPeriodicAmbiguityWarning {
                return .low
            }
            let hasAdvisoryDegrade = effectiveLowDetectionWarning
                || isLowMatchRateWarning
                || isChatterSensitiveWarning
                || hasCaptureQualityDegradation
                || hasWideStoredBaseline
            if hits.count >= 120 && robustJitter <= 22.0 && hasStrongZeroBias {
                return hasAdvisoryDegrade ? .medium : .high
            } else if hits.count >= 40 && robustJitter <= 30.0 {
                return .medium
            }
            return .low
        }()

        let diagnosis: String = {
            if !silentLanes.isEmpty {
                let laneStr = silentLanes.map { "L\($0 + 1)" }.joined(separator: ", ")
                return "키 설정 불일치 감지: \(laneStr) 레인에서 키 입력이 0회였습니다. 인게임 키 배열(예: D F K L)과 아래 '레인 키' 설정을 똑같이 맞춘 뒤 다시 측정해 주세요."
            }
            if !blindLanes.isEmpty {
                let laneStr = blindLanes.map { "L\($0 + 1)" }.joined(separator: ", ")
                return "특정 레인 노트 검출 누락: \(laneStr) 레인에 키 입력은 들어왔지만 화면 노트가 거의 감지되지 않았습니다. 기어 좌우 경계가 모든 레인을 정확히 감싸고 있는지 확인해 주세요."
            }
            if isSevereDetectionFailure {
                return "노트 감지율이 매우 낮습니다(감지 \(sortedArrivals.count)개 / 키 입력 \(totalKeyPresses)회). FADE IN 이펙터를 끄고 기어 위치와 노트 스킨을 확인한 뒤 다시 측정해 주세요."
            }
            if isSevereMatchFailure {
                let worstRatioPct = min(matchRatio, arrivalMatchRatio) * 100.0
                return String(
                    format: "실제 매칭률이 매우 낮습니다(매칭 %d개 · 입력 %.0f%% / 감지 %.0f%% · 최저 %.0f%%). 기어 위치·레인 키 설정·초기 판정 숫자가 크게 어긋났을 수 있으니 확인 후 다시 측정해 주세요.",
                    hits.count, matchRatio * 100.0, arrivalMatchRatio * 100.0, worstRatioPct
                )
            }
            if let issue = captureIssue {
                let action = mode == .calibrateBaseline ? "기준 눈금 자동 저장을 보류했습니다." : "이번 라운드는 통합 영점에서 제외됩니다."
                return issue.explanation + " " + action + " 안정된 상태에서 다시 측정해 주세요."
            }
            if mode == .calibrateBaseline {
                if isBaselineCalibrationReliable, let ml = mlResult {
                    return String(
                        format: "양쪽 경계(매칭 FAST %d회 / SLOW %d회, %@)로 기준 눈금 B₀(%+.1fms, 정밀도 ±%.1fms)을 고정했습니다. 이제 2단계 자동 중점으로 넘어가세요!",
                        matchedFastHits, matchedSlowHits, judgmentWindow.displayName, biasAtTimingZero, ml.ciHalfWidthMs
                    )
                }
                if hasTwoSidedCalibration, let ml = mlResult {
                    if interiorBoundaryHits < 6 {
                        return "판정 경계 근처 노트가 부족해 자동 저장을 보류했습니다. MAX 100%와 FAST/SLOW가 섞이도록 다시 쳐 주세요."
                    }
                    return String(
                        format: "양쪽 표본은 모였지만 경계 오차 범위(±%.1fms)가 넓어 자동 저장을 보류했습니다. 너무 극단적으로 빠르거나 늦지 않게, MAX 100%%와 FAST/SLOW 경계(±%.0fms 부근)를 걸쳐 치면 ±3ms 이내로 정밀하게 고정됩니다.",
                        ml.ciHalfWidthMs, win
                    )
                }
                if !hasCalibratedBias {
                    return "매칭된 FAST/SLOW 표본이 부족합니다(FAST \(matchedFastHits)회 / SLOW \(matchedSlowHits)회). 쉬운 곡에서 인게임 FAST/SLOW를 켜고 일부러 빠르게·늦게 각각 20회 목표(최소 8회 이상)로 쳐 주세요."
                }
                return "한쪽 경계 표본이 부족합니다(매칭 FAST \(matchedFastHits)회 / SLOW \(matchedSlowHits)회). 빠름과 늦음 양쪽을 각각 8회 이상(권장 20회) 채우면 기준 눈금이 더 정확해집니다."
            }
            if !hasCalibratedBias {
                return "기준 눈금(B₀)이 아직 설정되지 않았습니다. 먼저 1단계에서 기준 눈금을 1회 맞춰 주세요."
            }
            if isPeriodicAmbiguityWarning {
                return "반복 연타 위주가 많아 한 칸 어긋난 매칭과 구분이 모호합니다. 연타가 적은 일반 곡으로 1판 다시 측정해 주세요."
            }
            if hits.count < 80 || robustJitter > 30.0 {
                return "표본이 적거나(\(hits.count)개) 흔들림이 큽니다(±\(String(format: "%.1f", robustJitter))ms). 1곡을 끝까지 쳐 주세요."
            }
            let dirText: String
            if abs(effectiveMean) <= 1.0 && abs(delta) <= 1 {
                dirText = String(format: "기준 눈금(B₀) 대비 1ms 안으로 들어왔습니다! (%+.1fms) 지금 값(%@)을 확정 저장하세요.", effectiveMean, formatSigned(currentInGameTiming))
            } else if delta != 0 {
                let dirWord = effectiveMean < 0 ? "빠르게(FAST)" : "느리게(SLOW)"
                let moveWord = delta > 0 ? "올리세요" : "내리세요"
                dirText = String(format: "평균 %.1fms %@ 치고 있습니다. 게임 판정 타이밍을 %@ → %@ (%+d)으로 %@.", abs(effectiveMean), dirWord, formatSigned(currentInGameTiming), formatSigned(recommended), delta, moveWord)
            } else {
                dirText = String(format: "현재 값(%@)이 예상 정확도 최고점입니다 (평균 %+.1fms).", formatSigned(currentInGameTiming), effectiveMean)
            }
            let jitterNote = String(format: " 타점 흔들림은 ±%.1fms입니다.", robustJitter)
            return dirText + jitterNote
        }()

        let outOfRangeCount = outOfRangeCount(alignedErrors)

        return SyncAnalysisReport(
            sessionMode: mode,
            judgmentWindow: judgmentWindow,
            matchedNotes: hits.count,
            detectedArrivals: sortedArrivals.count,
            totalKeyPresses: totalKeyPresses,
            chatterCount: chatterCount,
            chatterByLane: chatterByLane,
            heldBodyDrops: heldBodyDrops,
            isLowDetectionWarning: effectiveLowDetectionWarning,
            isSevereDetectionFailure: isSevereDetectionFailure,
            observedFastLabels: fastLabels,
            observedSlowLabels: slowLabels,
            matchedFastLabelHits: matchedFastHits,
            matchedSlowLabelHits: matchedSlowHits,
            rawMedianErrorMs: rawMedian,
            rawTrimmedMeanErrorMs: rawTrimmedMean,
            captureZeroBiasMs: effectiveBias,
            captureZeroBiasAtTimingZeroMs: biasAtTimingZero,
            zeroBiasCIHalfWidthMs: mlResult?.ciHalfWidthMs,
            zeroBiasLockedFromLabels: biasLocked,
            hasCalibratedZeroBias: hasCalibratedBias,
            effectiveMeanErrorMs: effectiveMean,
            alignedErrorsMs: alignedErrors,
            jitterSDMs: sd,
            robustJitterMs: robustJitter,
            perLaneMeanMs: perLaneMean,
            perLaneMatchCounts: perLaneCounts,
            silentLaneIndices: silentLanes,
            blindLaneIndices: blindLanes,
            histogram: buildHistogram(alignedErrors),
            currentInGameTiming: currentInGameTiming,
            recommendedInGameTiming: recommended,
            timingDelta: delta,
            currentMax100RatioPct: curPct,
            projectedMax100RatioPct: projPct,
            marginEarlyMs: rateRec.marginEarlyMs,
            marginLateMs: rateRec.marginLateMs,
            matchRatio: matchRatio,
            arrivalMatchRatio: arrivalMatchRatio,
            isLowMatchRateWarning: isLowMatchRateWarning,
            isSevereMatchFailure: isSevereMatchFailure,
            isPeriodicAmbiguityWarning: isPeriodicAmbiguityWarning,
            isChatterSensitiveWarning: isChatterSensitiveWarning,
            isBaselineUnverifiedWarning: isBaselineUnverifiedWarning,
            isBaselineEnvMismatchWarning: isBaselineEnvMismatchWarning,
            isHighSpeedLowFPSWarning: isHighSpeedLowFPSWarning,
            isSustainedCaptureDropWarning: isSustainedCaptureDropWarning,
            captureQualityIssue: captureIssue,
            sessionAverageFPS: captureAverageFPS,
            captureAverageFPS: effectiveQualityFPS,
            captureGapStats: captureGapStats,
            outOfRangeHistogramCount: outOfRangeCount,
            isBaselineCalibrationReliable: isBaselineCalibrationReliable,
            confidence: confidence,
            diagnosisText: diagnosis
        )
    }

    /// Aggregates multiple Auto-Center rounds (even played at different in-game timings!) into a single
    /// universal recommended timing by normalizing each round onto the shared `판정 타이밍 조절 = 0` axis.
    public static func summarizePooledRounds(
        _ samples: [PooledRoundSample],
        halfWindowMs: Double = normalMax100HalfWindowMs,
        minTiming: Int = minInGameTiming,
        maxTiming: Int = maxInGameTiming
    ) -> PooledTimingSummary? {
        let valid = samples.filter { $0.matchedNotes > 0 }
        guard valid.count >= 2 else { return nil }

        let totalNotes = valid.reduce(0) { $0 + $1.matchedNotes }
        guard totalNotes > 0 else { return nil }

        let weightedSum = valid.reduce(0.0) { $0 + Double($1.matchedNotes) * $1.impliedOptimalTiming }
        let weightedMean = weightedSum / Double(totalNotes)
        let impliedValues = valid.map(\.impliedOptimalTiming)
        let minImplied = impliedValues.min() ?? weightedMean
        let maxImplied = impliedValues.max() ?? weightedMean
        let roundedBase = max(minTiming, min(maxTiming, Int(weightedMean.rounded())))

        let allNormalizedZeroErrors = valid.flatMap(\.normalizedZeroErrorsMs)
        let pooledJitter: Double? = {
            guard allNormalizedZeroErrors.count >= 20 else { return nil }
            let sorted = allNormalizedZeroErrors.sorted()
            return (percentile(sorted, 0.75) - percentile(sorted, 0.25)) / 1.3489795
        }()
        let finalTiming: Int
        if allNormalizedZeroErrors.count >= 40 {
            let rec = recommendTiming(
                alignedErrorsMs: allNormalizedZeroErrors,
                timingShiftMs: Double(roundedBase),
                playedTiming: roundedBase,
                halfWindowMs: halfWindowMs,
                minTiming: minTiming,
                maxTiming: maxTiming
            )
            finalTiming = rec.recommendedTiming
        } else {
            finalTiming = roundedBase
        }

        return PooledTimingSummary(
            roundCount: valid.count,
            totalMatchedNotes: totalNotes,
            weightedOptimalTiming: weightedMean,
            recommendedTiming: finalTiming,
            minImpliedTiming: minImplied,
            maxImpliedTiming: maxImplied,
            spreadMs: max(0.0, maxImplied - minImplied),
            robustJitterMs: pooledJitter
        )
    }

    /// Computes exact DJMAX RATE (%) using the official grade steps (`100%, 90%, ..., 10%, 1%, BREAK`, step = `0.4 * win`).
    public static func djmaxRatePct(errorsMs: [Double], halfWindowMs: Double = normalMax100HalfWindowMs) -> Double {
        guard !errorsMs.isEmpty else { return 0.0 }
        let step = halfWindowMs * 0.4
        var sum = 0.0
        for e in errorsMs {
            let a = abs(e)
            if a <= halfWindowMs {
                sum += 1.0
            } else {
                let lv = min(11, Int(ceil((a - halfWindowMs) / step)))
                sum += gradePoints[lv]
            }
        }
        return (sum / Double(errorsMs.count)) * 100.0
    }

    /// Simulates all integer in-game timings in `minTiming...maxTiming` with the real DJMAX RATE (%) formula,
    /// finds the statistically equivalent top-RATE plateau (`mean(diff) <= 2 * SE`), and returns the integer
    /// inside that plateau closest to the player's trimmed timing center along with head/tail margins.
    /// Algorithm adapted from DmJudge (`analysis.py` `recommend()`).
    public static func recommendTiming(
        alignedErrorsMs: [Double],
        timingShiftMs: Double = 0.0,
        playedTiming: Int,
        halfWindowMs: Double = normalMax100HalfWindowMs,
        minTiming: Int = minInGameTiming,
        maxTiming: Int = maxInGameTiming
    ) -> TimingRateRecommendation {
        let clampedPlayed = max(minTiming, min(maxTiming, playedTiming))
        guard !alignedErrorsMs.isEmpty else {
            return TimingRateRecommendation(
                recommendedTiming: clampedPlayed,
                delta: 0,
                currentRatePct: 0,
                bestRatePct: 0,
                marginEarlyMs: 0,
                marginLateMs: 0
            )
        }

        let rawShifted = (abs(timingShiftMs) < 1e-9) ? alignedErrorsMs : alignedErrorsMs.map { $0 + timingShiftMs }
        // Guard RATE simulation against extreme ghost-mismatch outliers (e.g. +65..+95ms) that would
        // otherwise yank the recommended timing 10+ ms away from the player's true trimmed center!
        let errors: [Double] = {
            guard rawShifted.count >= 20 else { return rawShifted }
            let sorted = rawShifted.sorted()
            let med = percentile(sorted, 0.5)
            let q25 = percentile(sorted, 0.25)
            let q75 = percentile(sorted, 0.75)
            let robustSD = (q75 - q25) / 1.3489795
            // Floor at 62.0ms (> Normal MAX 90% outer edge 58.33ms) so real MAX 90% skew tails are always
            // preserved for RATE optimization & margins, while +70..+95ms ghost mismatches are still rejected!
            let maxDev = max(62.0, 4.0 * robustSD)
            let inliers = rawShifted.filter { abs($0 - med) <= maxDev }
            return inliers.count >= Int(Double(rawShifted.count) * 0.80) ? inliers : rawShifted
        }()
        let n = errors.count
        let step = halfWindowMs * 0.4
        let countS = maxTiming - minTiming + 1

        // Evaluate per-note score vector for each candidate integer timing `s`
        var rates = [Double](repeating: 0.0, count: countS)
        var bestIdx = 0
        var bestRate = -1.0

        func scoreNote(_ err: Double) -> Double {
            let a = abs(err)
            if a <= halfWindowMs { return 1.0 }
            let lv = min(11, Int(ceil((a - halfWindowMs) / step)))
            return gradePoints[lv]
        }

        for idx in 0..<countS {
            let s = minTiming + idx
            let shift = Double(s - clampedPlayed)
            var sum = 0.0
            for e in errors {
                sum += scoreNote(e + shift)
            }
            let r = sum / Double(n)
            rates[idx] = r
            if r > bestRate {
                bestRate = r
                bestIdx = idx
            }
        }

        // Compute per-note points at bestIdx once, then find the paired-difference 2-SE plateau
        let bestS = minTiming + bestIdx
        let bestShift = Double(bestS - clampedPlayed)
        var bestPts = [Double]()
        bestPts.reserveCapacity(n)
        for e in errors {
            bestPts.append(scoreNote(e + bestShift))
        }

        let invN = 1.0 / Double(n)
        let sqrtN = sqrt(Double(n))
        var plateau: [Int] = []
        plateau.reserveCapacity(countS)
        for idx in 0..<countS {
            let s = minTiming + idx
            let shift = Double(s - clampedPlayed)
            var sumDiff = 0.0
            var sumDiffSq = 0.0
            for i in 0..<n {
                let d = bestPts[i] - scoreNote(errors[i] + shift)
                sumDiff += d
                sumDiffSq += d * d
            }
            let meanDiff = sumDiff * invN
            let variance = max(0.0, sumDiffSq * invN - meanDiff * meanDiff)
            let se = sqrt(variance) / sqrtN
            if meanDiff <= 2.0 * se + 1e-12 {
                plateau.append(s)
            }
        }

        // Inside the top-RATE plateau, pick the integer closest to the player's trimmed timing center
        let trimmedCenterErr = trimmedMean(errors.sorted(), trimFraction: 0.10)
        let centerTiming = Double(clampedPlayed) - trimmedCenterErr
        let chosenTiming: Int
        if plateau.isEmpty {
            chosenTiming = max(minTiming, min(maxTiming, Int(centerTiming.rounded())))
        } else {
            // Find the plateau value closest to `centerTiming`; on exact 0.5ms ties prefer the value closer to `clampedPlayed`
            var bestCandidate = plateau[0]
            var bestDist = abs(Double(bestCandidate) - centerTiming)
            for s in plateau {
                let d = abs(Double(s) - centerTiming)
                if d < bestDist - 1e-9 || (abs(d - bestDist) <= 1e-9 && abs(s - clampedPlayed) < abs(bestCandidate - clampedPlayed)) {
                    bestDist = d
                    bestCandidate = s
                }
            }
            chosenTiming = bestCandidate
        }

        let currentRatePct = rates[clampedPlayed - minTiming] * 100.0
        var finalTiming = chosenTiming
        var finalRatePct = rates[chosenTiming - minTiming] * 100.0
        // Statistically significant RATE non-regression guard: only revert to `clampedPlayed` if the
        // current timing beats `chosenTiming` by > 2 SE (prevents a 0.01% single-note edge fluke from
        // falsely locking a +4ms off-center play to delta == 0!).
        if finalRatePct < currentRatePct - 1e-9 {
            let chosenShift = Double(chosenTiming - clampedPlayed)
            var sumCurMinusChosen = 0.0
            var sumSqCurMinusChosen = 0.0
            for i in 0..<n {
                let d = scoreNote(errors[i]) - scoreNote(errors[i] + chosenShift)
                sumCurMinusChosen += d
                sumSqCurMinusChosen += d * d
            }
            let meanDiff = sumCurMinusChosen * invN
            let varDiff = max(0.0, sumSqCurMinusChosen * invN - meanDiff * meanDiff)
            let seDiff = sqrt(varDiff) / sqrtN
            if meanDiff > 2.0 * seDiff + 1e-12 {
                finalTiming = clampedPlayed
                finalRatePct = currentRatePct
            }
        }
        let finalShift = Double(finalTiming - clampedPlayed)

        var minErr = Double.greatestFiniteMagnitude
        var maxErr = -Double.greatestFiniteMagnitude
        for e in errors {
            let adj = e + finalShift
            if adj < minErr { minErr = adj }
            if adj > maxErr { maxErr = adj }
        }
        let marginEarly = halfWindowMs - (-minErr)
        let marginLate = halfWindowMs - maxErr

        return TimingRateRecommendation(
            recommendedTiming: finalTiming,
            delta: finalTiming - clampedPlayed,
            currentRatePct: currentRatePct,
            bestRatePct: finalRatePct,
            marginEarlyMs: marginEarly,
            marginLateMs: marginLate
        )
    }

    /// Computes inlier early/late MAX 100% margins (ms) at a specific shift from `alignedErrorsMs`.
    public static func computeMargins(
        alignedErrorsMs: [Double],
        timingShiftMs: Double,
        halfWindowMs: Double = normalMax100HalfWindowMs
    ) -> (earlyMs: Double, lateMs: Double) {
        guard !alignedErrorsMs.isEmpty else { return (0, 0) }
        let shifted = alignedErrorsMs.map { $0 + timingShiftMs }
        let errors: [Double] = {
            guard shifted.count >= 20 else { return shifted }
            let sorted = shifted.sorted()
            let med = percentile(sorted, 0.5)
            let q25 = percentile(sorted, 0.25)
            let q75 = percentile(sorted, 0.75)
            let robustSD = (q75 - q25) / 1.3489795
            let maxDev = max(62.0, 4.0 * robustSD)
            let inliers = shifted.filter { abs($0 - med) <= maxDev }
            return inliers.count >= Int(Double(shifted.count) * 0.80) ? inliers : shifted
        }()
        var minErr = Double.greatestFiniteMagnitude
        var maxErr = -Double.greatestFiniteMagnitude
        for e in errors {
            if e < minErr { minErr = e }
            if e > maxErr { maxErr = e }
        }
        return (earlyMs: halfWindowMs - (-minErr), lateMs: halfWindowMs - maxErr)
    }

    /// Solves the capture-to-game clock offset `bias` (in `-120.0 ... +180.0` ms, `0.25ms` steps)
    /// using properly normalized distribution-free profile maximum likelihood over OCR recall `q`, plus exact 95% CI width.
    /// Works accurately on intentional bimodal FAST+SLOW calibration sessions regardless of OCR capture rate!
    public static func solveCaptureZeroBiasMLResult(
        hits: [MatchedNoteHit],
        halfWindowMs: Double = normalMax100HalfWindowMs
    ) -> ZeroBiasMLResult? {
        let labeled = hits.filter { $0.gameLabel != 0 }
        guard labeled.count >= 3 else { return nil }

        let sigma = 3.5
        let r = 0.015
        let scale = 1.0 - 2.0 * r
        let logR = log(r)
        let logOneMinus2R = log(max(1e-9, 1.0 - 2.0 * r))
        // Fine 0.05-step recall grid (19 points: 0.05..0.95). Because FAST (-halfWin) and SLOW (+halfWin)
        // tails are >= 12 sigma apart for all DJMAX modes (halfWindowMs >= 20.8ms), optimizing (qFast, qSlow)
        // independently decomposes cleanly into two 1D maximizations (faster than a 5x5 nested loop AND
        // eliminates coarse-grid quantization bias & profile-LL jaggedness).
        // Keep tied q for one-sided sessions so the missing side stays properly constrained.
        let qFine: [Double] = stride(from: 0.05, through: 0.9501, by: 0.05).map { $0 }
        let fastLabeledRaw = hits.filter { $0.gameLabel < 0 }.map(\.rawErrorMs).sorted()
        let slowLabeledRaw = hits.filter { $0.gameLabel > 0 }.map(\.rawErrorMs).sorted()
        let useIndependentQ = !fastLabeledRaw.isEmpty && !slowLabeledRaw.isEmpty
        let useBalancedTwoWall = (fastLabeledRaw.count >= 8) && (slowLabeledRaw.count >= 8)
        let separable = halfWindowMs >= 15.0

        // Compute k-independent fixed half-weights so both FAST and SLOW walls have identical 50/50 total weight
        // when centering `K` (completely smooth in `k` with zero boundary discontinuities!), while `rawLL`
        // keeps exact unweighted likelihoods for the 95% profile-likelihood confidence interval.
        let hitWeights: [Double] = {
            guard useBalancedTwoWall else { return [Double](repeating: 1.0, count: hits.count) }
            let fastMed = percentile(fastLabeledRaw, 0.5)
            let slowMed = percentile(slowLabeledRaw, 0.5)
            let splitRaw = 0.5 * (fastMed + slowMed)
            let nFastSide = hits.filter { $0.rawErrorMs <= splitRaw }.count
            let nSlowSide = hits.count - nFastSide
            guard nFastSide >= 8, nSlowSide >= 8 else { return [Double](repeating: 1.0, count: hits.count) }
            let wFast = 0.5 * Double(hits.count) / Double(nFastSide)
            let wSlow = 0.5 * Double(hits.count) / Double(nSlowSide)
            return hits.map { $0.rawErrorMs <= splitRaw ? wFast : wSlow }
        }()

        func profileLogLikelihood(_ k: Double) -> (ll: Double, balancedLL: Double, bestQ: Double) {
            if useIndependentQ && separable {
                var constLL = 0.0
                var constBalLL = 0.0
                var fastProbs = [Double]()
                var fastLabels = [Int]()
                var fastWeights = [Double]()
                var slowProbs = [Double]()
                var slowLabels = [Int]()
                var slowWeights = [Double]()
                fastProbs.reserveCapacity(hits.count / 2)
                fastLabels.reserveCapacity(hits.count / 2)
                fastWeights.reserveCapacity(hits.count / 2)
                slowProbs.reserveCapacity(hits.count / 2)
                slowLabels.reserveCapacity(hits.count / 2)
                slowWeights.reserveCapacity(hits.count / 2)

                for (idx, h) in hits.enumerated() {
                    let g = h.rawErrorMs + k
                    let w = hitWeights[idx]
                    let pf = normalCDF((-halfWindowMs - g) / sigma)
                    let ps = 1.0 - normalCDF((halfWindowMs - g) / sigma)
                    if pf >= 1e-7 {
                        fastProbs.append(pf)
                        fastLabels.append(h.gameLabel)
                        fastWeights.append(w)
                    } else if ps >= 1e-7 {
                        slowProbs.append(ps)
                        slowLabels.append(h.gameLabel)
                        slowWeights.append(w)
                    } else {
                        let term = (h.gameLabel == 0) ? logOneMinus2R : logR
                        constLL += term
                        constBalLL += w * term
                    }
                }

                var bestFastLL = fastProbs.isEmpty ? 0.0 : -Double.greatestFiniteMagnitude
                var bestFastBalLL = fastProbs.isEmpty ? 0.0 : -Double.greatestFiniteMagnitude
                var bestQF = 0.50
                if !fastProbs.isEmpty {
                    for qF in qFine {
                        let sQF = scale * qF
                        var ll = 0.0
                        var balLL = 0.0
                        for i in fastProbs.indices {
                            let pF = sQF * fastProbs[i] + r
                            let lbl = fastLabels[i]
                            let term: Double
                            if lbl < 0 {
                                term = log(max(1e-9, pF))
                            } else if lbl > 0 {
                                term = logR
                            } else {
                                term = log(max(1e-9, 1.0 - pF - r))
                            }
                            ll += term
                            balLL += fastWeights[i] * term
                        }
                        if ll > bestFastLL {
                            bestFastLL = ll
                        }
                        if balLL > bestFastBalLL {
                            bestFastBalLL = balLL
                            bestQF = qF
                        }
                    }
                }

                var bestSlowLL = slowProbs.isEmpty ? 0.0 : -Double.greatestFiniteMagnitude
                var bestSlowBalLL = slowProbs.isEmpty ? 0.0 : -Double.greatestFiniteMagnitude
                var bestQS = 0.50
                if !slowProbs.isEmpty {
                    for qS in qFine {
                        let sQS = scale * qS
                        var ll = 0.0
                        var balLL = 0.0
                        for i in slowProbs.indices {
                            let pS = sQS * slowProbs[i] + r
                            let lbl = slowLabels[i]
                            let term: Double
                            if lbl > 0 {
                                term = log(max(1e-9, pS))
                            } else if lbl < 0 {
                                term = logR
                            } else {
                                term = log(max(1e-9, 1.0 - r - pS))
                            }
                            ll += term
                            balLL += slowWeights[i] * term
                        }
                        if ll > bestSlowLL {
                            bestSlowLL = ll
                        }
                        if balLL > bestSlowBalLL {
                            bestSlowBalLL = balLL
                            bestQS = qS
                        }
                    }
                }

                return (constLL + bestFastLL + bestSlowLL, constBalLL + bestFastBalLL + bestSlowBalLL, 0.5 * (bestQF + bestQS))
            }

            var pFasts = [Double]()
            var pSlows = [Double]()
            pFasts.reserveCapacity(hits.count)
            pSlows.reserveCapacity(hits.count)
            for h in hits {
                let g = h.rawErrorMs + k
                let pf = normalCDF((-halfWindowMs - g) / sigma)
                let ps = 1.0 - normalCDF((halfWindowMs - g) / sigma)
                pFasts.append(pf)
                pSlows.append(ps)
            }

            var bestLL = -Double.greatestFiniteMagnitude
            var bestQ = 0.50
            if useIndependentQ {
                let qCoarse: [Double] = [0.10, 0.25, 0.45, 0.68, 0.90]
                for qF in qCoarse {
                    for qS in qCoarse {
                        var ll = 0.0
                        for i in hits.indices {
                            let pF = scale * qF * pFasts[i] + r
                            let pS = scale * qS * pSlows[i] + r
                            let lbl = hits[i].gameLabel
                            if lbl < 0 {
                                ll += log(max(1e-9, pF))
                            } else if lbl > 0 {
                                ll += log(max(1e-9, pS))
                            } else {
                                ll += log(max(1e-9, 1.0 - pF - pS))
                            }
                        }
                        if ll > bestLL {
                            bestLL = ll
                            bestQ = 0.5 * (qF + qS)
                        }
                    }
                }
            } else {
                for q in qFine {
                    var ll = 0.0
                    for i in hits.indices {
                        let pF = scale * q * pFasts[i] + r
                        let pS = scale * q * pSlows[i] + r
                        let lbl = hits[i].gameLabel
                        if lbl < 0 {
                            ll += log(max(1e-9, pF))
                        } else if lbl > 0 {
                            ll += log(max(1e-9, pS))
                        } else {
                            ll += log(max(1e-9, 1.0 - pF - pS))
                        }
                    }
                    if ll > bestLL {
                        bestLL = ll
                        bestQ = q
                    }
                }
            }
            return (bestLL, bestLL, bestQ)
        }

        // Coarse pass (1.0ms) over wide [-120, +180] ms range (supports ±100 in-game timing & Bluetooth/TV lag)
        var coarseGrid: [(k: Double, ll: Double, q: Double)] = []
        coarseGrid.reserveCapacity(301)
        var bestBias = 0.0
        var bestBalLL = -Double.greatestFiniteMagnitude
        var bestRawLL = -Double.greatestFiniteMagnitude
        var bestQ = 0.50
        var k = -120.0
        while k <= 180.0001 {
            let res = profileLogLikelihood(k)
            coarseGrid.append((k, res.ll, res.bestQ))
            if res.ll > bestRawLL {
                bestRawLL = res.ll
            }
            if res.balancedLL > bestBalLL {
                bestBalLL = res.balancedLL
                bestBias = k
                bestQ = res.bestQ
            }
            k += 1.0
        }

        // Fine pass (0.25ms) around coarse optimum + 3-point parabolic vertex interpolation (inspired by DmJudge `fit_zero`)
        let lo = max(-120.0, bestBias - 3.0)
        let hi = min(180.0, bestBias + 3.0)
        var fineGrid: [(k: Double, ll: Double, balLL: Double)] = []
        var bestFineIdx = -1
        var bestFineBalLL = -Double.greatestFiniteMagnitude
        var kf = lo
        while kf <= hi + 0.0001 {
            let res = profileLogLikelihood(kf)
            fineGrid.append((kf, res.ll, res.balancedLL))
            if res.ll > bestRawLL {
                bestRawLL = res.ll
            }
            if res.balancedLL > bestFineBalLL {
                bestFineBalLL = res.balancedLL
                bestFineIdx = fineGrid.count - 1
            }
            if res.balancedLL >= bestBalLL {
                bestBalLL = res.balancedLL
                bestBias = kf
                bestQ = res.bestQ
            }
            kf += 0.25
        }
        if bestFineIdx > 0 && bestFineIdx < fineGrid.count - 1 {
            let a = fineGrid[bestFineIdx - 1].balLL
            let b = fineGrid[bestFineIdx].balLL
            let c = fineGrid[bestFineIdx + 1].balLL
            let denom = a - 2.0 * b + c
            if denom < -1e-9 {
                let offset = max(-0.25, min(0.25, 0.25 * 0.5 * (a - c) / denom))
                bestBias = fineGrid[bestFineIdx].k + offset
            }
        }

        // 95% profile-likelihood confidence interval (`rawLL >= bestRawLL - 1.92`, chi-squared 1-df threshold)
        let ciThreshold = bestRawLL - 1.92
        let ciCoarse = coarseGrid.filter { $0.ll >= ciThreshold }.map(\.k)
        let ciFine = fineGrid.filter { $0.ll >= ciThreshold }.map(\.k)
        let allCI = ciCoarse + ciFine
        let ciMin = min(bestBias, allCI.min() ?? bestBias)
        let ciMax = max(bestBias, allCI.max() ?? bestBias)
        let ciHalfWidth = max(0.25, (ciMax - ciMin) * 0.5)

        return ZeroBiasMLResult(biasMs: bestBias, ciHalfWidthMs: ciHalfWidth, fittedRecall: bestQ)
    }

    public static func solveCaptureZeroBiasML(
        hits: [MatchedNoteHit],
        halfWindowMs: Double = normalMax100HalfWindowMs
    ) -> Double? {
        solveCaptureZeroBiasMLResult(hits: hits, halfWindowMs: halfWindowMs)?.biasMs
    }

    private static func normalCDF(_ x: Double) -> Double {
        0.5 * (1.0 + erf(x / sqrt(2.0)))
    }

    private static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let pos = max(0.0, min(Double(sorted.count - 1), p * Double(sorted.count - 1)))
        let lo = Int(floor(pos))
        let hi = Int(ceil(pos))
        if lo == hi { return sorted[lo] }
        let frac = pos - Double(lo)
        return sorted[lo] * (1.0 - frac) + sorted[hi] * frac
    }

    private static func trimmedMean(_ sorted: [Double], trimFraction: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let k = Int(Double(sorted.count) * trimFraction)
        let slice = (k * 2 < sorted.count) ? sorted[k..<(sorted.count - k)] : sorted[...]
        return slice.reduce(0, +) / Double(slice.count)
    }

    private static func standardDeviation(_ values: [Double]) -> Double {
        guard values.count >= 2 else { return 0 }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count - 1)
        return sqrt(variance)
    }

    private static func makeEmptyHistogram() -> [TimingHistogramBin] {
        stride(from: -50, to: 50, by: 5).map { lo in
            TimingHistogramBin(lowerBoundMs: lo, upperBoundMs: lo + 5, count: 0)
        }
    }

    public static func buildHistogram(_ values: [Double], shiftMs: Double = 0.0) -> [TimingHistogramBin] {
        var counts = [Int](repeating: 0, count: 20) // -50..-45 .. +45..+50
        for v in values {
            let idx = Int(floor((v + shiftMs + 50.0) / 5.0))
            if idx >= 0 && idx < 20 {
                counts[idx] += 1
            }
        }
        return (0..<20).map { i in
            let lo = -50 + i * 5
            return TimingHistogramBin(lowerBoundMs: lo, upperBoundMs: lo + 5, count: counts[i])
        }
    }

    public static func outOfRangeCount(_ values: [Double], shiftMs: Double = 0.0) -> Int {
        var count = 0
        for v in values {
            let shifted = v + shiftMs
            if shifted < -50.0 || shifted >= 50.0 {
                count += 1
            }
        }
        return count
    }

    private static func formatSigned(_ n: Int) -> String {
        n > 0 ? "+\(n)" : "\(n)"
    }
}
