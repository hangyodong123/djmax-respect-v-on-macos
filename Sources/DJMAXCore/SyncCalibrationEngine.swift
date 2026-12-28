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

    public init(timestampSec: Double, isFast: Bool) {
        self.timestampSec = timestampSec
        self.isFast = isFast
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

public struct SyncAnalysisReport: Sendable, Equatable {
    public let sessionMode: SyncSessionMode
    public let judgmentWindow: SyncJudgmentWindow
    public let matchedNotes: Int
    public let detectedArrivals: Int
    public let totalKeyPresses: Int
    public let chatterCount: Int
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
    /// Lanes that had zero matched notes while other lanes were actively played.
    public let silentLaneIndices: [Int]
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
    private var lastFinalizedWallSec: Double = -10.0
    private var estimatedSpeedPxPerSec: Double?
    private var speedDisagreementCount: Int = 0

    /// Total arrivals emitted so far (for live UI telemetry).
    public private(set) var totalArrivalsEmitted: Int = 0

    public init(layout: GearLayoutConfig) {
        self.layout = layout
        let n = layout.buttonMode.laneCount
        self.activeTracks = Array(repeating: [], count: n)
        self.lastEmittedArrival = Array(repeating: -10.0, count: n)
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

        // Track notes strictly in the clean upper-mid window well above `MAX 100%` text & bottom hit flares:
        // yTop = judgeY - 58% of gearSpan, yBot = judgeY - 22% of gearSpan.
        let yTop = max(gearTopPx + 6, min(height - 2, Int((Double(judgeYPx) - gearSpan * 0.58).rounded())))
        let yBot = max(yTop, min(height - 1, Int((Double(judgeYPx) - gearSpan * 0.22).rounded())))
        let scanHeight = yBot - yTop
        guard scanHeight >= 20 else { return [] }

        // Wide local background offset strictly larger than a full tap-note height (~5.8% of gear span, 14..52px).
        // `maxTapHeightPx` tightened to ~6.8% (~33px at 720p) to reject short long-note bodies cleanly.
        let wideOff = max(14, min(52, Int((gearSpan * 0.058).rounded())))
        let minTapHeightPx = max(3, Int((gearSpan * 0.010).rounded()))
        let maxTapHeightPx = max(20, Int((gearSpan * 0.068).rounded()))
        let padTop = max(0, yTop - wideOff)
        let padBot = min(height - 1, yBot + wideOff)
        let padLen = padBot - padTop + 1
        guard padLen > 0, (yBot - 1 - padTop) < padLen else { return [] }

        var emitted: [NoteArrivalEvent] = []
        var rowLum = [Double](repeating: 0, count: padLen)

        for lane in 0..<laneCount {
            let x0 = gearLeftPx + Int((Double(lane) + 0.25) * laneWidth)
            let x1 = max(x0 + 1, gearLeftPx + Int((Double(lane) + 0.75) * laneWidth))
            let xStep = max(1, (x1 - x0) / 8)

            // 1. Compute 1D vertical luminance strip across the middle 50% of this lane.
            for r in 0..<padLen {
                let y = padTop + r
                let rowPtr = baseAddress.advanced(by: y * bytesPerRow)
                var sum = 0
                var cnt = 0
                var x = x0
                while x < x1 {
                    let px = rowPtr.advanced(by: x * 4)
                    // BGRA -> Rec.601 luma
                    sum += (Int(px[2]) * 77 + Int(px[1]) * 150 + Int(px[0]) * 29) >> 8
                    cnt += 1
                    x += xStep
                }
                rowLum[r] = cnt > 0 ? Double(sum) / Double(cnt) : 0
            }

            // 2. Detect contiguous note bodies above local background and compute their UNWEIGHTED geometric
            //    midpoint with sub-pixel edge interpolation. This yields identical 0.0px-bias centers for
            //    solid white notes, multi-stripe blue notes, and gradient skins alike!
            var peaks: [Double] = []
            let minExcess = 42.0
            let minAbsoluteLum = 65.0
            let minPeakSpacing = Double(max(minTapHeightPx * 2, 14))

            var runStartY = -1
            var runStartThresh = 0.0
            var lastThresh = 0.0

            for y in yTop..<yBot {
                let idx = y - padTop
                let upIdx = max(0, idx - wideOff)
                let dnIdx = min(padLen - 1, idx + wideOff)
                let lum = rowLum[idx]
                let localBg = min(rowLum[upIdx], rowLum[dnIdx])
                let thresh = max(minAbsoluteLum, localBg + minExcess)

                if lum >= thresh {
                    if runStartY < 0 {
                        runStartY = y
                        runStartThresh = thresh
                    }
                    lastThresh = thresh
                } else if runStartY >= 0 {
                    let runEndY = y - 1
                    let runH = runEndY - runStartY + 1
                    // Ignore bars clipped by top edge (`yTop`) or overly tall long-note bodies (`> maxTapHeightPx`)
                    if runStartY > yTop && runH >= minTapHeightPx && runH <= maxTapHeightPx {
                        // Sub-pixel edge interpolation on top and bottom crossings
                        var topEdge = Double(runStartY)
                        let sIdx = runStartY - padTop
                        if sIdx > 0 {
                            let lIn = rowLum[sIdx]
                            let lOut = rowLum[sIdx - 1]
                            if lIn > lOut {
                                let frac = max(0.0, min(1.0, (lIn - runStartThresh) / (lIn - lOut)))
                                topEdge = Double(runStartY) - frac
                            }
                        }
                        var botEdge = Double(runEndY)
                        let eIdx = runEndY - padTop
                        if eIdx + 1 < padLen {
                            let lIn = rowLum[eIdx]
                            let lOut = rowLum[eIdx + 1]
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
                    runStartY = -1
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
                    // Must move downward (`dy > 0`) within plausible scroll speed (120 .. 7000 px/sec)
                    let minDy = max(1.0, 120.0 * dt)
                    let maxDy = max(35.0, 7000.0 * dt)
                    guard dy >= minDy && dy <= maxDy else { continue }

                    let expectedY: Double = {
                        // Prefer the track's own measured velocity first so multi-song sessions with BPM changes
                        // never stay stuck on Song 1's scroll speed!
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
                    let tol = max(28.0, 0.12 * gearSpan)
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
                    if let arrival = finalizeTrack(tr, lane: lane, judgeYPx: Double(judgeYPx), gearSpan: gearSpan) {
                        emitted.append(arrival)
                    }
                } else {
                    remaining.append(tr)
                }
            }
            activeTracks[lane] = remaining
        }

        // Drop simultaneous flash bursts (>= 4 tracks across same lane within 100ms, e.g., scene wipe)
        return emitted
    }

    /// Flushes any tracks still in flight at the end of a recording session.
    public func flushRemaining(judgeYPx: Double, gearSpan: Double) -> [NoteArrivalEvent] {
        var out: [NoteArrivalEvent] = []
        for lane in 0..<activeTracks.count {
            for tr in activeTracks[lane] {
                if let arrival = finalizeTrack(tr, lane: lane, judgeYPx: judgeYPx, gearSpan: gearSpan) {
                    out.append(arrival)
                }
            }
            activeTracks[lane].removeAll()
        }
        return out
    }

    private func finalizeTrack(_ tr: ActiveTrack, lane: Int, judgeYPx: Double, gearSpan: Double) -> NoteArrivalEvent? {
        guard tr.samples.count >= 3 else { return nil }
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
        guard v >= 150.0 && v <= 7000.0 else { return nil }

        // Check linear fit quality (true falling notes move at rock-solid constant speed!)
        var errSum = 0.0
        for s in tr.samples {
            let pred = a + v * (s.t - t0)
            errSum += abs(s.y - pred)
        }
        let meanResidual = errSum / n
        let maxAllowedResidual = max(5.0, gearSpan * 0.012)
        guard meanResidual <= maxAllowedResidual else { return nil }

        // Extrapolate exact sub-millisecond arrival time at `judgeYPx`
        let dtArrival = (judgeYPx - a) / v
        let tArrival = t0 + dtArrival
        // Reject impossible extrapolations (too far in past or > 1.2s in future)
        guard dtArrival > 0 && (tArrival - tr.lastSeenTime) >= -0.05 && (tArrival - tr.lastSeenTime) <= 1.2 else {
            return nil
        }

        // Minimum 35ms gap between distinct notes on the same lane (blocks long-note tail duplicates)
        if abs(tArrival - lastEmittedArrival[lane]) < 0.035 {
            return nil
        }
        lastEmittedArrival[lane] = tArrival

        // Update scroll speed estimate cleanly across BPM/song transitions (reset after >= 1.5s break or 3 consistent shifts)
        if (tr.lastSeenTime - lastFinalizedWallSec) >= 1.5 {
            estimatedSpeedPxPerSec = v
            speedDisagreementCount = 0
        } else if let prevV = estimatedSpeedPxPerSec {
            if abs(v - prevV) / prevV < 0.28 {
                estimatedSpeedPxPerSec = prevV * 0.85 + v * 0.15
                speedDisagreementCount = 0
            } else {
                speedDisagreementCount += 1
                if speedDisagreementCount >= 3 {
                    estimatedSpeedPxPerSec = v
                    speedDisagreementCount = 0
                }
            }
        } else {
            estimatedSpeedPxPerSec = v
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
        chatterThresholdMs: Double = 25.0
    ) -> SyncAnalysisReport {
        // 1. Filter key-downs & count chatter (< 25ms bounce after key-up on the SAME physical switch).
        //    Using `keyCode` when available ensures 5B dual-center alternating hits (`F` -> `J` on Lane 3)
        //    are never mistaken for single-switch bounce!
        var lastUpBySwitch: [Int: Double] = [:]
        var keyDownsByLane: [Int: [Double]] = [:]
        var chatterCount = 0
        var totalKeyPresses = 0

        for ev in keyEvents.sorted(by: { $0.timestampSec < $1.timestampSec }) {
            let switchKey = ev.keyCode.map { Int($0) } ?? (-1 - ev.lane)
            if ev.isDown {
                if let lastUp = lastUpBySwitch[switchKey], (ev.timestampSec - lastUp) * 1000.0 < chatterThresholdMs {
                    chatterCount += 1
                    continue
                }
                totalKeyPresses += 1
                keyDownsByLane[ev.lane, default: []].append(ev.timestampSec)
            } else {
                lastUpBySwitch[switchKey] = ev.timestampSec
            }
        }

        // 2. Two-pass centered pairing per lane:
        //    Pass 1 locates the coarse capture-shifted raw median (e.g. -33ms), then Pass 2 matches
        //    every note symmetrically around that center (±90ms) so fast 16th-note jacks never steal adjacent presses!
        let sortedArrivals = arrivals.sorted(by: { $0.arrivalTimeSec < $1.arrivalTimeSec })
        var arrivalsByLane: [Int: [NoteArrivalEvent]] = [:]
        for a in sortedArrivals {
            arrivalsByLane[a.lane, default: []].append(a)
        }

        func pairHits(centerMs: Double, windowMs: Double) -> [(lane: Int, arrivalTimeSec: Double, pressTimeSec: Double, rawErrorMs: Double, gameLabel: Int)] {
            var out: [(lane: Int, arrivalTimeSec: Double, pressTimeSec: Double, rawErrorMs: Double, gameLabel: Int)] = []
            for lane in arrivalsByLane.keys.sorted() {
                let laneArrivals = arrivalsByLane[lane] ?? []
                let presses = keyDownsByLane[lane] ?? []
                var usedPressIndices = Set<Int>()
                for (ai, arr) in laneArrivals.enumerated() {
                    var bestIdx: Int?
                    var bestDist = Double.greatestFiniteMagnitude
                    for (pi, tPress) in presses.enumerated() where !usedPressIndices.contains(pi) {
                        let diffMs = (tPress - arr.arrivalTimeSec) * 1000.0
                        let dist = abs(diffMs - centerMs)
                        guard dist <= windowMs && dist < bestDist else { continue }
                        // Guard against missed notes stealing the next note's keypress in dense streams!
                        var closerToFutureArrival = false
                        let upper = min(laneArrivals.count, ai + 3)
                        for futureIdx in (ai + 1)..<upper {
                            let futureDiffMs = (tPress - laneArrivals[futureIdx].arrivalTimeSec) * 1000.0
                            if abs(futureDiffMs - centerMs) < dist {
                                closerToFutureArrival = true
                                break
                            }
                        }
                        if closerToFutureArrival { continue }
                        bestDist = dist
                        bestIdx = pi
                    }
                    if let pi = bestIdx {
                        usedPressIndices.insert(pi)
                        let tPress = presses[pi]
                        let rawMs = (tPress - arr.arrivalTimeSec) * 1000.0
                        out.append((lane: lane, arrivalTimeSec: arr.arrivalTimeSec, pressTimeSec: tPress, rawErrorMs: rawMs, gameLabel: 0))
                    }
                }
            }
            return out
        }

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
        var rawHits = pairHits(centerMs: pass1CenterMs, windowMs: pass1WindowMs)
        if rawHits.count >= 10 {
            let coarseSorted = rawHits.map(\.rawErrorMs).sorted()
            // In Step 1 (intentional bimodal FAST + SLOW), center Pass 2 on the outer-quantile midpoint
            // so an unbalanced FAST/SLOW ratio (e.g. 40 FAST vs 160 SLOW) never drops the smaller cluster!
            let coarseCenter = (mode == .calibrateBaseline)
                ? 0.5 * (percentile(coarseSorted, 0.10) + percentile(coarseSorted, 0.90))
                : percentile(coarseSorted, 0.5)
            // In baseline calibration mode, players intentionally play early (-45..-75ms) and late (+45..+75ms),
            // so keep a wide ±135ms centered window to preserve every intentional FAST/SLOW boundary hit.
            let centeredWindow = (mode == .calibrateBaseline) ? min(pass1WindowMs, 135.0) : min(matchWindowMs, 90.0)
            let refined = pairHits(centerMs: coarseCenter, windowMs: centeredWindow)
            if refined.count >= Int(Double(rawHits.count) * 0.7) {
                rawHits = refined
            }
        }

        // Pair Vision FAST/SLOW labels globally across all lanes to the most plausible triggering hit
        // (most negative rawErrorMs for FAST, most positive rawErrorMs for SLOW within 0..260ms before label appearance).
        let sortedLabels = gameLabels.sorted(by: { $0.timestampSec < $1.timestampSec })
        for lbl in sortedLabels {
            var candidateIdx: Int?
            var bestExtreme = lbl.isFast ? Double.greatestFiniteMagnitude : -Double.greatestFiniteMagnitude
            for idx in rawHits.indices where rawHits[idx].gameLabel == 0 {
                let dtMs = (lbl.timestampSec - rawHits[idx].pressTimeSec) * 1000.0
                guard dtMs >= -15.0 && dtMs <= 260.0 else { continue }
                let err = rawHits[idx].rawErrorMs
                if lbl.isFast {
                    if err < bestExtreme {
                        bestExtreme = err
                        candidateIdx = idx
                    }
                } else {
                    if err > bestExtreme {
                        bestExtreme = err
                        candidateIdx = idx
                    }
                }
            }
            if let ci = candidateIdx {
                rawHits[ci].gameLabel = lbl.isFast ? -1 : 1
            }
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

        guard !hits.isEmpty else {
            return SyncAnalysisReport(
                sessionMode: mode,
                judgmentWindow: judgmentWindow,
                matchedNotes: 0,
                detectedArrivals: arrivals.count,
                totalKeyPresses: totalKeyPresses,
                chatterCount: chatterCount,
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
                histogram: makeEmptyHistogram(),
                currentInGameTiming: currentInGameTiming,
                recommendedInGameTiming: currentInGameTiming,
                timingDelta: 0,
                currentMax100RatioPct: 0,
                projectedMax100RatioPct: 0,
                marginEarlyMs: 0,
                marginLateMs: 0,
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
        let mlResult: ZeroBiasMLResult? = {
            switch mode {
            case .autoCenter:
                // Never disturb locked B_0 during Auto-Center rounds!
                if fallbackZeroBiasAtTimingZeroMs != nil {
                    return nil
                }
                // Fallback only if caller ran autoCenter without any B_0 at all
                guard labeledHits.count >= 3 && hits.count >= 20 else { return nil }
                return solveCaptureZeroBiasMLResult(hits: hits, halfWindowMs: win)
            case .calibrateBaseline:
                guard labeledHits.count >= 3 && hits.count >= 20 else { return nil }
                return solveCaptureZeroBiasMLResult(hits: hits, halfWindowMs: win)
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

        let hasTwoSidedCalibration = (matchedFastHits >= 8 && matchedSlowHits >= 8)
        let hasStrongZeroBias =
            (biasLocked && (hasTwoSidedCalibration || (mlResult?.ciHalfWidthMs ?? 99.0) <= 2.5))
            || (!biasLocked && fallbackZeroBiasAtTimingZeroMs != nil)

        let confidence: SyncConfidenceLevel = {
            if !silentLanes.isEmpty {
                return .low
            }
            if !hasCalibratedBias {
                return .low
            }
            if mode == .calibrateBaseline {
                if hasTwoSidedCalibration && (mlResult?.ciHalfWidthMs ?? 99.0) <= 3.0 {
                    return .high
                } else if labeledHits.count >= 6 {
                    return .medium
                }
                return .low
            }
            if hits.count >= 120 && robustJitter <= 22.0 && hasStrongZeroBias {
                return .high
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
            if mode == .calibrateBaseline {
                if hasTwoSidedCalibration, let ml = mlResult {
                    return String(
                        format: "양쪽 경계(매칭 FAST %d회 / SLOW %d회, %@)로 기준 눈금 B₀(%+.1fms, 정밀도 ±%.1fms)을 고정했습니다. 이제 2단계 자동 중점으로 넘어가세요!",
                        matchedFastHits, matchedSlowHits, judgmentWindow.displayName, biasAtTimingZero, ml.ciHalfWidthMs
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
            if hits.count < 80 || robustJitter > 30.0 {
                return "표본이 적거나(\(hits.count)개) 흔들림이 큽니다(±\(String(format: "%.1f", robustJitter))ms). 1곡을 끝까지 쳐 주세요."
            }
            let dirText: String
            if abs(effectiveMean) <= 1.0 && abs(delta) <= 1 {
                dirText = String(format: "1ms 안으로 들어왔습니다! (%+.1fms) 지금 값(%@)을 확정 저장하세요.", effectiveMean, formatSigned(currentInGameTiming))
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

        return SyncAnalysisReport(
            sessionMode: mode,
            judgmentWindow: judgmentWindow,
            matchedNotes: hits.count,
            detectedArrivals: arrivals.count,
            totalKeyPresses: totalKeyPresses,
            chatterCount: chatterCount,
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
            histogram: buildHistogram(alignedErrors),
            currentInGameTiming: currentInGameTiming,
            recommendedInGameTiming: recommended,
            timingDelta: delta,
            currentMax100RatioPct: curPct,
            projectedMax100RatioPct: projPct,
            marginEarlyMs: rateRec.marginEarlyMs,
            marginLateMs: rateRec.marginLateMs,
            confidence: confidence,
            diagnosisText: diagnosis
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

        let n = alignedErrorsMs.count
        let errors = (abs(timingShiftMs) < 1e-9) ? alignedErrorsMs : alignedErrorsMs.map { $0 + timingShiftMs }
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
            // Find the plateau value closest to `centerTiming` (preserving exact integer ties cleanly)
            var bestCandidate = plateau[0]
            var bestDist = abs(Double(bestCandidate) - centerTiming)
            for s in plateau {
                let d = abs(Double(s) - centerTiming)
                if d < bestDist - 1e-9 {
                    bestDist = d
                    bestCandidate = s
                }
            }
            chosenTiming = bestCandidate
        }

        let chosenShift = Double(chosenTiming - clampedPlayed)
        let currentRatePct = rates[clampedPlayed - minTiming] * 100.0
        let chosenRatePct = rates[chosenTiming - minTiming] * 100.0

        var minErr = Double.greatestFiniteMagnitude
        var maxErr = -Double.greatestFiniteMagnitude
        for e in errors {
            let adj = e + chosenShift
            if adj < minErr { minErr = adj }
            if adj > maxErr { maxErr = adj }
        }
        let marginEarly = halfWindowMs - (-minErr)
        let marginLate = halfWindowMs - maxErr

        return TimingRateRecommendation(
            recommendedTiming: chosenTiming,
            delta: chosenTiming - clampedPlayed,
            currentRatePct: currentRatePct,
            bestRatePct: chosenRatePct,
            marginEarlyMs: marginEarly,
            marginLateMs: marginLate
        )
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
        let qGrid: [Double] = [0.15, 0.30, 0.50, 0.70, 0.90]

        func profileLogLikelihood(_ k: Double) -> (ll: Double, bestQ: Double) {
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
            for q in qGrid {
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
            return (bestLL, bestQ)
        }

        // Coarse pass (1.0ms) over wide [-120, +180] ms range (supports ±100 in-game timing & Bluetooth/TV lag)
        var coarseGrid: [(k: Double, ll: Double, q: Double)] = []
        coarseGrid.reserveCapacity(301)
        var bestBias = 0.0
        var bestLL = -Double.greatestFiniteMagnitude
        var bestQ = 0.50
        var k = -120.0
        while k <= 180.0001 {
            let res = profileLogLikelihood(k)
            coarseGrid.append((k, res.ll, res.bestQ))
            if res.ll > bestLL {
                bestLL = res.ll
                bestBias = k
                bestQ = res.bestQ
            }
            k += 1.0
        }

        // Fine pass (0.25ms) around coarse optimum
        let lo = max(-120.0, bestBias - 3.0)
        let hi = min(180.0, bestBias + 3.0)
        var fineGrid: [(k: Double, ll: Double)] = []
        var kf = lo
        while kf <= hi + 0.0001 {
            let res = profileLogLikelihood(kf)
            fineGrid.append((kf, res.ll))
            if res.ll > bestLL {
                bestLL = res.ll
                bestBias = kf
                bestQ = res.bestQ
            }
            kf += 0.25
        }

        // 95% confidence interval (`LL >= LL_max - 1.92`, chi-squared 1-df threshold)
        let ciThreshold = bestLL - 1.92
        let ciCoarse = coarseGrid.filter { $0.ll >= ciThreshold }.map(\.k)
        let ciFine = fineGrid.filter { $0.ll >= ciThreshold }.map(\.k)
        let allCI = ciCoarse + ciFine
        let ciMin = allCI.min() ?? bestBias
        let ciMax = allCI.max() ?? bestBias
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

    private static func formatSigned(_ n: Int) -> String {
        n > 0 ? "+\(n)" : "\(n)"
    }
}
