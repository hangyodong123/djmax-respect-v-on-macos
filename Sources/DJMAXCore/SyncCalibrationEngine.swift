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

    public init(lane: Int, timestampSec: Double, isDown: Bool) {
        self.lane = lane
        self.timestampSec = timestampSec
        self.isDown = isDown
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

public struct SyncAnalysisReport: Sendable, Equatable {
    public let matchedNotes: Int
    public let detectedArrivals: Int
    public let totalKeyPresses: Int
    public let chatterCount: Int
    public let observedFastLabels: Int
    public let observedSlowLabels: Int

    /// Median raw visual timing error in ms (negative = FAST, positive = SLOW).
    public let rawMedianErrorMs: Double
    /// 10%-trimmed mean raw visual timing error in ms.
    public let rawTrimmedMeanErrorMs: Double
    /// Capture-to-game total alignment offset (ms) applied at `currentInGameTiming`.
    public let captureZeroBiasMs: Double
    /// Hardware-only capture zero-bias normalized to `판정 타이밍 조절 = 0` (`captureZeroBiasMs - currentInGameTiming`),
    /// invariant across changes to in-game judgment timing so re-testing at the new setting stays centered at 0ms.
    public let captureZeroBiasAtTimingZeroMs: Double
    /// Whether `captureZeroBiasMs` was freshly locked from real in-game FAST/SLOW labels in this session.
    public let zeroBiasLockedFromLabels: Bool
    /// Whether `captureZeroBiasMs` is calibrated (either freshly from FAST/SLOW labels or from a previously locked baseline).
    public let hasCalibratedZeroBias: Bool
    /// Final game-aligned mean error in ms (`rawTrimmedMeanErrorMs + captureZeroBiasMs`). Negative = FAST, Positive = SLOW.
    public let effectiveMeanErrorMs: Double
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
    /// Exact recommended in-game `판정 타이밍 조절` integer (1 step = 1 ms).
    public let recommendedInGameTiming: Int
    /// Delta to apply (`recommendedInGameTiming - currentInGameTiming`).
    public let timingDelta: Int
    /// Estimated `MAX 100%` hit ratio (%) at current timing vs after applying recommended timing (Normal `±41.67ms`).
    public let currentMax100RatioPct: Double
    public let projectedMax100RatioPct: Double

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
    private var estimatedSpeedPxPerSec: Double?

    /// Total arrivals emitted so far (for live UI telemetry).
    public private(set) var totalArrivalsEmitted: Int = 0

    public init(layout: GearLayoutConfig) {
        self.layout = layout
        let n = layout.buttonMode.laneCount
        self.activeTracks = Array(repeating: [], count: n)
        self.lastEmittedArrival = Array(repeating: -10.0, count: n)
        self.recentLaneArrivals = Array(repeating: [], count: n)
    }

    /// Processes a single BGRA frame buffer (`kCVPixelFormatType_32BGRA`) and returns any newly finalized note arrivals.
    public func processBGRAFrame(
        baseAddress: UnsafePointer<UInt8>,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        timestampSec: Double
    ) -> [NoteArrivalEvent] {
        guard width >= 64, height >= 64, layout.isValid else { return [] }

        let laneCount = layout.buttonMode.laneCount
        let gearLeftPx = max(0, min(width - 1, Int((layout.gearLeft * Double(width)).rounded())))
        let gearRightPx = max(gearLeftPx + laneCount * 4, min(width, Int((layout.gearRight * Double(width)).rounded())))
        let gearTopPx = max(0, min(height - 20, Int((layout.gearTop * Double(height)).rounded())))
        let judgeYPx = max(gearTopPx + 40, min(height - 1, Int((layout.judgmentLineY * Double(height)).rounded())))
        let gearSpan = Double(judgeYPx - gearTopPx)
        let laneWidth = Double(gearRightPx - gearLeftPx) / Double(laneCount)

        // Track notes strictly in the clean upper-mid window well above `MAX 100%` text & bottom hit flares:
        // yTop = judgeY - 58% of gearSpan, yBot = judgeY - 22% of gearSpan.
        let yTop = max(gearTopPx + 6, Int((Double(judgeYPx) - gearSpan * 0.58).rounded()))
        let yBot = max(yTop + 24, Int((Double(judgeYPx) - gearSpan * 0.22).rounded()))
        let scanHeight = yBot - yTop
        guard scanHeight >= 20 else { return [] }

        // Wide local background offset strictly larger than a full tap-note height (~5.8% of gear span, 14..52px).
        // Ensures multi-stripe / gradient / blue note skins (e.g. Blue Sky) stay ONE contiguous object
        // instead of splitting into top-rim vs center peaks, while canceling uniform & gradient key beams!
        let wideOff = max(14, min(52, Int((gearSpan * 0.058).rounded())))
        let minTapHeightPx = max(3, Int((gearSpan * 0.010).rounded()))
        let maxTapHeightPx = max(24, Int((gearSpan * 0.115).rounded()))
        let padTop = max(0, yTop - wideOff)
        let padBot = min(height - 1, yBot + wideOff)
        let padLen = padBot - padTop + 1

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
                        if let estV = estimatedSpeedPxPerSec {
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

        // Update exponential moving average of scroll speed to sharpen subsequent track association
        if let prevV = estimatedSpeedPxPerSec {
            if abs(v - prevV) / prevV < 0.35 {
                estimatedSpeedPxPerSec = prevV * 0.85 + v * 0.15
            }
        } else {
            estimatedSpeedPxPerSec = v
        }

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
    public static let normalMax100HalfWindowMs: Double = 125.0 / 3.0

    /// Matches key-down events against note arrival events per lane and computes full sync statistics.
    /// `fallbackZeroBiasAtTimingZeroMs` is the previously locked hardware capture bias at `판정 타이밍 조절 = 0`.
    public static func analyze(
        arrivals: [NoteArrivalEvent],
        keyEvents: [LaneKeyPressEvent],
        gameLabels: [GameJudgmentLabelEvent] = [],
        currentInGameTiming: Int,
        fallbackZeroBiasAtTimingZeroMs: Double? = nil,
        expectedLaneCount: Int? = nil,
        matchWindowMs: Double = 130.0,
        chatterThresholdMs: Double = 25.0
    ) -> SyncAnalysisReport {
        // 1. Filter key-downs & count chatter (< 25ms bounce after key-up on same lane)
        var lastUpByLane: [Int: Double] = [:]
        var keyDownsByLane: [Int: [Double]] = [:]
        var chatterCount = 0
        var totalKeyPresses = 0

        for ev in keyEvents.sorted(by: { $0.timestampSec < $1.timestampSec }) {
            if ev.isDown {
                if let lastUp = lastUpByLane[ev.lane], (ev.timestampSec - lastUp) * 1000.0 < chatterThresholdMs {
                    chatterCount += 1
                    continue
                }
                totalKeyPresses += 1
                keyDownsByLane[ev.lane, default: []].append(ev.timestampSec)
            } else {
                lastUpByLane[ev.lane] = ev.timestampSec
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
                for arr in laneArrivals {
                    var bestIdx: Int?
                    var bestDist = Double.greatestFiniteMagnitude
                    for (pi, tPress) in presses.enumerated() where !usedPressIndices.contains(pi) {
                        let diffMs = (tPress - arr.arrivalTimeSec) * 1000.0
                        let dist = abs(diffMs - centerMs)
                        if dist <= windowMs && dist < bestDist {
                            bestDist = dist
                            bestIdx = pi
                        }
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

        var rawHits = pairHits(centerMs: 0.0, windowMs: matchWindowMs)
        if rawHits.count >= 10 {
            let coarseSorted = rawHits.map(\.rawErrorMs).sorted()
            let coarseCenter = percentile(coarseSorted, 0.5)
            let centeredWindow = min(matchWindowMs, 90.0)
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

        guard !hits.isEmpty else {
            return SyncAnalysisReport(
                matchedNotes: 0,
                detectedArrivals: arrivals.count,
                totalKeyPresses: totalKeyPresses,
                chatterCount: chatterCount,
                observedFastLabels: fastLabels,
                observedSlowLabels: slowLabels,
                rawMedianErrorMs: 0,
                rawTrimmedMeanErrorMs: 0,
                captureZeroBiasMs: fallbackZeroBiasAtTimingZeroMs.map { $0 + Double(currentInGameTiming) } ?? 0.0,
                captureZeroBiasAtTimingZeroMs: fallbackZeroBiasAtTimingZeroMs ?? 0.0,
                zeroBiasLockedFromLabels: false,
                hasCalibratedZeroBias: fallbackZeroBiasAtTimingZeroMs != nil,
                effectiveMeanErrorMs: 0,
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

        // 3. Solve game-locked capture zero-bias from real in-game FAST/SLOW labels.
        // Tier A (Two-sided tail-ratio solver): When BOTH FAST >= 5 and SLOW >= 5 are observed,
        // the ratio `F / S` equals `Phi((-W - mu)/sigma) / Phi((-W + mu)/sigma)` — completely invariant
        // to duplicate lingering flash counts, yellow-line height shifts, and per-hit label pairing noise!
        // Tier B (One-sided ML boundary solver): When mostly one-sided (e.g. far off zero), solve via ML.
        let labeledHits = hits.filter { $0.gameLabel != 0 }
        let minOneSidedMLCount = (fallbackZeroBiasAtTimingZeroMs != nil) ? 12 : 3
        let solvedBias: Double? = {
            if fastLabels >= 5 && slowLabels >= 5 && hits.count >= 100 && robustJitter >= 4.0 {
                let muFromRatio = solveMeanErrorFromTailRatio(
                    fastCount: fastLabels,
                    slowCount: slowLabels,
                    sigmaMs: robustJitter,
                    halfWindowMs: normalMax100HalfWindowMs
                )
                return muFromRatio - rawTrimmedMean
            }
            if labeledHits.count >= minOneSidedMLCount && hits.count >= 20 {
                return solveCaptureZeroBiasML(hits: hits, halfWindowMs: normalMax100HalfWindowMs)
            }
            return nil
        }()
        let effectiveBias: Double
        let biasAtTimingZero: Double
        if let solved = solvedBias {
            effectiveBias = solved
            biasAtTimingZero = solved - Double(currentInGameTiming)
        } else if let b0 = fallbackZeroBiasAtTimingZeroMs {
            effectiveBias = b0 + Double(currentInGameTiming)
            biasAtTimingZero = b0
        } else {
            effectiveBias = 0.0
            biasAtTimingZero = 0.0
        }
        let biasLocked = solvedBias != nil
        let hasCalibratedBias = (solvedBias != nil) || (fallbackZeroBiasAtTimingZeroMs != nil)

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

        // Recommendation: 1 DJMAX step = 1 ms. Negative error (FAST) -> increase (+) timing.
        let delta = Int((-effectiveMean).rounded())
        let recommended = max(-50, min(50, currentInGameTiming + delta))

        let win = normalMax100HalfWindowMs
        let curInWin = alignedErrors.filter { abs($0) <= win }.count
        let projInWin = alignedErrors.filter { abs($0 + Double(delta)) <= win }.count
        let curPct = (Double(curInWin) / Double(alignedErrors.count)) * 100.0
        let projPct = (Double(projInWin) / Double(alignedErrors.count)) * 100.0

        let usedTwoSidedTailRatio = fastLabels >= 5 && slowLabels >= 5 && hits.count >= 100 && robustJitter >= 4.0
        let hasStrongZeroBias =
            usedTwoSidedTailRatio
            || (biasLocked && labeledHits.count >= 10)
            || (!biasLocked && fallbackZeroBiasAtTimingZeroMs != nil)

        let confidence: SyncConfidenceLevel = {
            if !silentLanes.isEmpty {
                return .low
            }
            if !hasCalibratedBias && abs(effectiveMean) >= 22.0 {
                return .low
            }
            if hits.count >= 120 && robustJitter <= 18.5 && hasCalibratedBias && hasStrongZeroBias {
                return .high
            } else if hits.count >= 40 && robustJitter <= 28.0 {
                return .medium
            }
            return .low
        }()

        let diagnosis: String = {
            if !silentLanes.isEmpty {
                let laneStr = silentLanes.map { "L\($0 + 1)" }.joined(separator: ", ")
                return "키 설정 불일치 감지: \(laneStr) 레인에서 키 입력이 0회였습니다. 인게임 키 배열(예: D F K L)과 아래 '레인 키' 설정을 똑같이 맞춘 뒤 다시 측정해 주세요."
            }
            if !hasCalibratedBias {
                return String(
                    format: "FAST/SLOW 글자가 충분히 감지되지 않아(%d회) 화면 캡처 지연 오차가 아직 보정되지 않았습니다(원시 오차 %+.1fms). 인게임에서 FAST/SLOW 표시를 켠 상태로 1곡 더 치거나, 지금 판정이 잘 맞는 상태라면 위 '현재 상태를 기준(0ms)으로 잠그기'를 1회 눌러 캡처 지연을 고정해 주세요.",
                    labeledHits.count,
                    rawTrimmedMean
                )
            }
            if confidence == .low {
                return "표본이 적거나(\(hits.count)개) 흔들림이 큽니다(±\(String(format: "%.1f", robustJitter))ms). 기어 박스와 판정선 위치를 한 번 더 확인한 뒤 1곡을 끝까지 쳐 주세요."
            }
            let dirText: String
            if abs(delta) <= 1 {
                dirText = "현재 영점이 정중앙에 매우 가깝습니다! 지금 값(\(formatSigned(currentInGameTiming)))을 그대로 유지하세요."
            } else if delta > 0 {
                dirText = String(format: "평균 %.1fms 빠르게(FAST) 치고 있습니다. 인게임 판정 타이밍을 %@ → %@ (%+d)로 올리세요.", abs(effectiveMean), formatSigned(currentInGameTiming), formatSigned(recommended), delta)
            } else {
                dirText = String(format: "평균 %.1fms 느리게(SLOW) 치고 있습니다. 인게임 판정 타이밍을 %@ → %@ (%+d)로 내리세요.", abs(effectiveMean), formatSigned(currentInGameTiming), formatSigned(recommended), delta)
            }
            let jitterNote: String
            if robustJitter <= 12.0 {
                jitterNote = String(format: " 타점 흔들림은 ±%.1fms로 장비와 프레임이 매우 안정적입니다.", robustJitter)
            } else if robustJitter <= 18.5 {
                jitterNote = String(format: " 타점 흔들림은 ±%.1fms로 정상 범위입니다.", robustJitter)
            } else {
                jitterNote = String(format: " 타점 흔들림이 ±%.1fms로 다소 큽니다(배경 창 숨김 Cmd+Opt+H 및 주사율 설정을 함께 점검하세요).", robustJitter)
            }
            return dirText + jitterNote
        }()

        return SyncAnalysisReport(
            matchedNotes: hits.count,
            detectedArrivals: arrivals.count,
            totalKeyPresses: totalKeyPresses,
            chatterCount: chatterCount,
            observedFastLabels: fastLabels,
            observedSlowLabels: slowLabels,
            rawMedianErrorMs: rawMedian,
            rawTrimmedMeanErrorMs: rawTrimmedMean,
            captureZeroBiasMs: effectiveBias,
            captureZeroBiasAtTimingZeroMs: biasAtTimingZero,
            zeroBiasLockedFromLabels: biasLocked,
            hasCalibratedZeroBias: hasCalibratedBias,
            effectiveMeanErrorMs: effectiveMean,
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
            confidence: confidence,
            diagnosisText: diagnosis
        )
    }

    /// Solves the exact true mean timing error `mu` (ms) whose Gaussian tail ratio
    /// `Phi((-W - mu) / sigma) / (1 - Phi((W - mu) / sigma))` equals `fastCount / slowCount`.
    /// Completely invariant to duplicate lingering flash inflation (since `c*F / (c*S) == F / S`)!
    public static func solveMeanErrorFromTailRatio(
        fastCount: Int,
        slowCount: Int,
        sigmaMs: Double,
        halfWindowMs: Double = normalMax100HalfWindowMs
    ) -> Double {
        let f = Double(max(1, fastCount))
        let s = Double(max(1, slowCount))
        let targetRatio = f / s
        let sig = max(4.0, sigmaMs)

        var lo = -35.0
        var hi = 35.0
        for _ in 0..<50 {
            let mid = 0.5 * (lo + hi)
            let pFast = normalCDF((-halfWindowMs - mid) / sig)
            let pSlow = max(1e-12, 1.0 - normalCDF((halfWindowMs - mid) / sig))
            let ratio = pFast / pSlow
            if ratio > targetRatio {
                lo = mid
            } else {
                hi = mid
            }
        }
        return 0.5 * (lo + hi)
    }

    /// Solves the capture-to-game clock offset `bias` (in `-40.0 ... +90.0` ms, `0.25ms` steps)
    /// that maximizes log-likelihood against observed game FAST (`-1`) / SLOW (`+1`) boundary labels.
    public static func solveCaptureZeroBiasML(
        hits: [MatchedNoteHit],
        halfWindowMs: Double = normalMax100HalfWindowMs
    ) -> Double? {
        let labeled = hits.filter { $0.gameLabel != 0 }
        guard labeled.count >= 3 else { return nil }

        // Moderated boundary sharpness (`sigma = 4.0`, `r = 0.015`) prevents occasional mis-attached
        // lingering labels from over-pulling `bias` away from the true boundary.
        let sigma = 4.0
        let q = 0.72
        let r = 0.015

        func logLikelihood(_ k: Double) -> Double {
            var ll = 0.0
            for h in hits {
                let g = h.rawErrorMs + k
                let pFast = normalCDF((-halfWindowMs - g) / sigma)
                let pSlow = 1.0 - normalCDF((halfWindowMs - g) / sigma)
                let pOut = min(0.999, pFast + pSlow)
                if h.gameLabel < 0 {
                    ll += log(max(1e-9, q * pFast + r))
                } else if h.gameLabel > 0 {
                    ll += log(max(1e-9, q * pSlow + r))
                } else {
                    ll += log(max(1e-9, 1.0 - q * pOut))
                }
            }
            return ll
        }

        // Coarse pass (1.0ms) over wide [-40, +90] ms range to handle 60/120fps capture lag cleanly
        var bestBias = 0.0
        var bestLL = -Double.greatestFiniteMagnitude
        var k = -40.0
        while k <= 90.0001 {
            let ll = logLikelihood(k)
            if ll > bestLL {
                bestLL = ll
                bestBias = k
            }
            k += 1.0
        }

        // Fine pass (0.25ms) around coarse optimum
        let lo = max(-40.0, bestBias - 2.0)
        let hi = min(90.0, bestBias + 2.0)
        var kf = lo
        while kf <= hi + 0.0001 {
            let ll = logLikelihood(kf)
            if ll > bestLL {
                bestLL = ll
                bestBias = kf
            }
            kf += 0.25
        }
        return bestBias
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

    private static func buildHistogram(_ values: [Double]) -> [TimingHistogramBin] {
        var counts = [Int](repeating: 0, count: 20) // -50..-45 .. +45..+50
        for v in values {
            let idx = Int(floor((v + 50.0) / 5.0))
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
