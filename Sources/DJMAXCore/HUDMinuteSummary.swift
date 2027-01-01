import Foundation

/// Offline comparison. stderr gives one wall time per batch, not a timestamp
/// for each present. Work backwards in hundredths of a millisecond and group
/// the first 100 ms of each quarter minute. Never join different processes.
package struct HUDMinuteSummary: Equatable, Sendable {
    private struct Window: Equatable, Sendable {
        var count = 0
        var peak = 0.0
        var hasOnePeriod = false
        var first = 10_000
        var last = 0
    }
    private var windows: [Int: Window] = [:]
    private let onePeriodMs: Double?
    private var longGapEndsMs: [Int] = []

    /// Look for a repeated position in the wall clock's 30-second cycle. Count
    /// distinct cycles, not adjacent long frames from a single loading screen.
    /// This is a descriptive offline comparison, not evidence of a specific timer.
    package var recurringLongGaps: (startMs: Int, endMs: Int, cycles: Int)? {
        let period = 30_000, tolerance = 50
        guard longGapEndsMs.count >= 3 else { return nil }
        let samples = longGapEndsMs.map { time -> (phase: Int, cycle: Int) in
            let phase = (time % period + period) % period
            return (phase, (time - phase) / period)
        }.sorted { $0.phase < $1.phase }
        // Unwrap the first 50 ms across the period boundary.
        let extended = samples + samples.prefix(while: { $0.phase < tolerance }).map {
            (phase: $0.phase + period, cycle: $0.cycle - 1)
        }
        var counts: [Int: Int] = [:]
        var left = 0
        var best = (startMs: 0, endMs: 0, cycles: 0)
        for point in extended {
            counts[point.cycle, default: 0] += 1
            while point.phase - extended[left].phase > tolerance {
                let old = extended[left].cycle
                counts[old, default: 0] -= 1
                if counts[old] == 0 { counts[old] = nil }
                left += 1
            }
            if counts.count > best.cycles {
                best = (extended[left].phase % period, point.phase % period, counts.count)
            }
        }
        return best.cycles >= 3 ? best : nil
    }

    init(onePeriodMs: Double?) {
        self.onePeriodMs = onePeriodMs
    }

    static func timestampParser() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // Treat printed wall times as a fixed timeline, independent of the
        // timezone of the computer reading a copied log.
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }

    mutating func record(end: Date, pairs: [(present: Double, gpu: Double)]) {
        var tick = Int((end.timeIntervalSince1970 * 100_000).rounded())
        for pair in pairs.reversed() {
            if pair.present >= 25 { longGapEndsMs.append(tick / 100) }
            let offset = tick % 1_500_000
            if (0..<10_000).contains(offset) {
                let key = tick / 1_500_000
                var w = windows[key, default: Window()]
                w.count += 1
                w.peak = max(w.peak, pair.present)
                // Compare at the HUD's printed precision (0.01 ms).
                if pair.present == onePeriodMs { w.hasOnePeriod = true }
                w.first = min(w.first, offset)
                w.last = max(w.last, offset)
                windows[key] = w
            }
            tick -= Int((pair.present * 100).rounded())
        }
    }

    /// Ignore sparsely sampled and truncated windows. This does not identify
    /// gameplay, so loading screens and menus can still be included.
    package func counts(minuteStart: Bool) -> (long: Int, onePeriod: Int, total: Int) {
        var total = 0
        var long = 0
        var onePeriod = 0
        for (key, w) in windows where (key % 4 == 0) == minuteStart {
            guard w.count >= 5, w.first < 2_500, w.last >= 7_500 else { continue }
            total += 1
            if w.peak >= 12 { long += 1 }
            if w.hasOnePeriod { onePeriod += 1 }
        }
        return (long, onePeriod, total)
    }
}
