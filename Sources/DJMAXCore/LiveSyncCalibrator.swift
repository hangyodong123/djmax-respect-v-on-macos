import Foundation
import AppKit
import CoreGraphics
import CoreMedia
import CoreVideo
@preconcurrency import ScreenCaptureKit
import Vision

public enum LiveSyncError: LocalizedError {
    case screenRecordingPermissionDenied
    case inputMonitoringPermissionDenied
    case gameWindowNotFound
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .screenRecordingPermissionDenied:
            return "macOS '화면 기록' 권한이 필요합니다. 시스템 설정 > 개인정보 보호 및 보안 > 화면 및 시스템 오디오 녹음에서 DJMAX Mac Launcher를 허용한 뒤 앱을 다시 열어 주세요."
        case .inputMonitoringPermissionDenied:
            return "macOS '입력 모니터링' 권한이 필요합니다. 시스템 설정 > 개인정보 보호 및 보안 > 입력 모니터링에서 DJMAX Mac Launcher를 허용한 뒤 앱을 다시 열어 주세요."
        case .gameWindowNotFound:
            return "실행 중인 'DJMAX RESPECT V' 창을 찾을 수 없습니다. 먼저 게임을 실행하고 창이 화면에 보이도록 띄운 뒤 다시 시도해 주세요."
        case .captureFailed(let detail):
            return "화면 캡처 오류: \(detail)"
        }
    }
}

public struct LiveSyncTelemetry: Sendable {
    public let isRunning: Bool
    public let elapsedSec: Double
    public let framesProcessed: Int
    public let detectedArrivals: Int
    public let recordedKeyPresses: Int
    public let observedFastLabels: Int
    public let observedSlowLabels: Int
    public let currentScrollSpeedPxPerSec: Double?
}

public struct CapturedGameSnapshot: @unchecked Sendable {
    public let image: CGImage
    public let windowTitle: String
    public let windowWidth: Int
    public let windowHeight: Int
    public let ownerPID: pid_t
}

/// Manages macOS permission checks, one-click DJMAX window snapshots, automatic gear detection,
/// and live zero-overlay precision sync measurement (`ScreenCaptureKit` + `CGEventTap` + `Vision`).
public final class LiveSyncCalibrator: NSObject, @unchecked Sendable {
    // MARK: - macOS Permissions

    public static func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    public static func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public static func hasInputMonitoringPermission() -> Bool {
        CGPreflightListenEventAccess()
    }

    @discardableResult
    public static func requestInputMonitoringPermission() -> Bool {
        CGRequestListenEventAccess()
    }

    public static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    public static func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Window Discovery & Snapshot

    public struct CaptureWindowCandidate: Sendable, Equatable {
        public let title: String
        public let ownerAppName: String
        public let ownerPID: Int32
        public let width: Double
        public let height: Double
        public let windowLayer: Int

        public init(
            title: String,
            ownerAppName: String,
            ownerPID: Int32,
            width: Double,
            height: Double,
            windowLayer: Int = 0
        ) {
            self.title = title
            self.ownerAppName = ownerAppName
            self.ownerPID = ownerPID
            self.width = width
            self.height = height
            self.windowLayer = windowLayer
        }
    }

    /// Deterministically selects the true `DJMAX RESPECT V` game window index, never matching IDEs, browsers, or the launcher.
    public static func selectDJMAXWindowIndex(
        candidates: [CaptureWindowCandidate],
        gamePIDs: Set<Int32>
    ) -> Int? {
        let validIndices = candidates.indices.filter { idx in
            let c = candidates[idx]
            return c.windowLayer == 0 && c.width >= 640 && c.height >= 360
        }

        // Tier 1: Exact process ID match from `DJMAX RESPECT V.exe` (immune to any other app's window title)
        if !gamePIDs.isEmpty {
            let pidMatches = validIndices.filter { gamePIDs.contains(candidates[$0].ownerPID) }
            if let best = pidMatches.max(by: { a, b in
                let ca = candidates[a]
                let cb = candidates[b]
                let aTitleBonus = ca.title.uppercased().contains("DJMAX RESPECT V") ? 1 : 0
                let bTitleBonus = cb.title.uppercased().contains("DJMAX RESPECT V") ? 1 : 0
                if aTitleBonus != bTitleBonus { return aTitleBonus < bTitleBonus }
                return (ca.width * ca.height) < (cb.width * cb.height)
            }) {
                return best
            }
        }

        // Tier 2: Fallback ONLY when game PID lookup returned empty — strictly require Wine owner + exact game title
        let strictWineMatches = validIndices.filter { idx in
            let c = candidates[idx]
            let appLower = c.ownerAppName.lowercased()
            let cleanTitle = c.title.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let isWineOwner = appLower.contains("wine")
            let isExactGameTitle = (cleanTitle == "DJMAX RESPECT V")
            return isWineOwner && isExactGameTitle
        }
        return strictWineMatches.max(by: {
            (candidates[$0].width * candidates[$0].height) < (candidates[$1].width * candidates[$1].height)
        })
    }

    private static func findDJMAXWindow() async throws -> SCWindow {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let gamePIDs = Set(BottleManager.matchingProcessIDs(matching: "DJMAX RESPECT V.exe"))
        let candidates = content.windows.map { win in
            CaptureWindowCandidate(
                title: win.title ?? "",
                ownerAppName: win.owningApplication?.applicationName ?? "",
                ownerPID: win.owningApplication?.processID ?? 0,
                width: Double(win.frame.width),
                height: Double(win.frame.height),
                windowLayer: win.windowLayer
            )
        }
        if let idx = selectDJMAXWindowIndex(candidates: candidates, gamePIDs: gamePIDs) {
            return content.windows[idx]
        }
        throw LiveSyncError.gameWindowNotFound
    }

    /// Captures a single clean screenshot of the running `DJMAX RESPECT V` window for visual gear setup.
    public static func captureGameSnapshot() async throws -> CapturedGameSnapshot {
        guard hasScreenRecordingPermission() else {
            _ = requestScreenRecordingPermission()
            throw LiveSyncError.screenRecordingPermissionDenied
        }
        let window = try await findDJMAXWindow()
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let cfg = SCStreamConfiguration()
        cfg.showsCursor = false
        cfg.width = max(640, min(1600, Int(window.frame.width)))
        cfg.height = max(360, min(1000, Int(window.frame.height)))
        let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        let rawTitle = (window.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return CapturedGameSnapshot(
            image: img,
            windowTitle: rawTitle.isEmpty ? "DJMAX RESPECT V" : rawTitle,
            windowWidth: Int(window.frame.width),
            windowHeight: Int(window.frame.height),
            ownerPID: window.owningApplication?.processID ?? 0
        )
    }

    /// Attempts to auto-detect the dark play gear horizontal boundaries (`gearLeft`, `gearRight`) from a gameplay snapshot.
    /// Rejects outer window margins/sidebars and prefers the pitch-black interior gear bounded by side rails.
    public static func autoDetectGearHorizontalBounds(from image: CGImage) -> (left: Double, right: Double)? {
        let w = image.width
        let h = image.height
        guard w >= 320, h >= 200 else { return nil }
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        let bytes = data.assumingMemoryBound(to: UInt8.self)

        // Compute median-like vertical luminance (trimmed lower half to ignore falling bright notes!)
        // across y = 18%..60% of window height so active notes don't break the dark lane span.
        let y0 = Int(Double(h) * 0.18)
        let y1 = Int(Double(h) * 0.60)
        let sampleCount = 32
        let yStep = max(1, (y1 - y0) / sampleCount)
        var colLum = [Double](repeating: 255, count: w)
        var colMean = [Double](repeating: 255, count: w)
        var samples: [Int] = []
        samples.reserveCapacity(sampleCount + 2)

        for x in 0..<w {
            samples.removeAll(keepingCapacity: true)
            var sum = 0
            var y = y0
            while y < y1 {
                let off = (y * w + x) * 4
                let lum = (Int(bytes[off + 2]) * 77 + Int(bytes[off + 1]) * 150 + Int(bytes[off]) * 29) >> 8
                samples.append(lum)
                sum += lum
                y += yStep
            }
            if !samples.isEmpty {
                samples.sort()
                // 35th percentile rejects falling bright notes while preserving bright gear side rails!
                let p35 = samples[min(samples.count - 1, Int(Double(samples.count) * 0.35))]
                colLum[x] = Double(p35)
                colMean[x] = Double(sum) / Double(samples.count)
            }
        }

        let edgeMargin = max(4, Int(Double(w) * 0.02))
        let railProbe = max(6, Int(Double(w) * 0.015))

        func findBestSpan(darkThreshold: Double) -> (start: Int, end: Int, score: Double)? {
            var spans: [(Int, Int)] = []
            var curStart = -1
            for x in 0..<w {
                if colLum[x] < darkThreshold {
                    if curStart < 0 { curStart = x }
                } else if curStart >= 0 {
                    spans.append((curStart, x))
                    curStart = -1
                }
            }
            if curStart >= 0 {
                spans.append((curStart, w))
            }

            var best: (start: Int, end: Int, score: Double)?
            for (s, e) in spans {
                // Reject outer window borders/letterboxes touching left or right edge
                if s <= edgeMargin || e >= (w - edgeMargin) { continue }
                let len = e - s
                let frac = Double(len) / Double(w)
                guard frac >= 0.16, frac <= 0.56 else { continue }

                // Check for brighter gear frame/rails immediately outside [s, e]
                let leftRailStart = max(0, s - railProbe)
                let rightRailEnd = min(w, e + railProbe)
                let leftRailPeak = (leftRailStart..<s).map { colMean[$0] }.max() ?? 0
                let rightRailPeak = (e..<rightRailEnd).map { colMean[$0] }.max() ?? 0
                let railBonus = min(leftRailPeak, rightRailPeak)

                // Prefer centered/standard gear spans with strong side rails
                let centerDist = abs((Double(s + e) * 0.5 / Double(w)) - 0.5)
                let score = railBonus * 2.0 + frac * 100.0 - centerDist * 25.0
                if best == nil || score > best!.score {
                    best = (s, e, score)
                }
            }
            return best
        }

        // First try strict pitch-black gear interior (separates gear from dark BGA-OFF background),
        // then relax slightly for brighter gear themes.
        let picked = findBestSpan(darkThreshold: 12.0) ?? findBestSpan(darkThreshold: 22.0)
        guard let picked else { return nil }
        return (Double(picked.start) / Double(w), Double(picked.end) / Double(w))
    }

    /// Auto-detects horizontal gear boundaries (`left`, `right`) AND the vertical `judgmentLineY` center
    /// by locating the full-width horizontal judgment bar right below the dark note track.
    public static func autoDetectGearGeometry(from image: CGImage) -> (left: Double, right: Double, judgmentLineY: Double?)? {
        guard let horiz = autoDetectGearHorizontalBounds(from: image) else { return nil }
        let w = image.width
        let h = image.height
        guard w >= 320, h >= 200 else { return (horiz.left, horiz.right, nil) }
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ), let data = ctx.data else {
            return (horiz.left, horiz.right, nil)
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let bytes = data.assumingMemoryBound(to: UInt8.self)

        let gearW = horiz.right - horiz.left
        let x0 = max(0, Int((horiz.left + gearW * 0.06) * Double(w)))
        let x1 = min(w, Int((horiz.right - gearW * 0.06) * Double(w)))
        guard x1 > x0 + 16 else { return (horiz.left, horiz.right, nil) }
        let xStep = max(1, (x1 - x0) / 80)

        let yMin = Int(Double(h) * 0.48)
        let yMax = min(h - 2, Int(Double(h) * 0.88))
        var rowMean = [Double](repeating: 0, count: h)
        var rowDarkFrac = [Double](repeating: 1, count: h)

        for y in yMin...yMax {
            var sum = 0
            var dark = 0
            var cnt = 0
            var x = x0
            while x < x1 {
                let off = (y * w + x) * 4
                let lum = (Int(bytes[off + 2]) * 77 + Int(bytes[off + 1]) * 150 + Int(bytes[off]) * 29) >> 8
                sum += lum
                if lum < 26 { dark += 1 }
                cnt += 1
                x += xStep
            }
            if cnt > 0 {
                rowMean[y] = Double(sum) / Double(cnt)
                rowDarkFrac[y] = Double(dark) / Double(cnt)
            }
        }

        // Walk downward from y = 55%..85% looking for the first full-width bright bar (`darkFrac <= 0.25`)
        // at least ~0.8% tall (ignores thin 1-2px horizontal beat lines above the bar!)
        // immediately below a predominantly dark lane track (`aboveDarkFrac >= 0.50`, `meanLum` jump >= +25).
        let lookbackPx = max(8, Int(Double(h) * 0.035))
        let minBarHeight = max(4, Int(Double(h) * 0.008))
        let maxBarHeight = max(8, Int(Double(h) * 0.045))
        let scanStart = max(yMin + lookbackPx, Int(Double(h) * 0.55))
        let scanEnd = min(yMax - 4, Int(Double(h) * 0.85))
        var barStartY: Int?
        var barEndY: Int?

        var y = scanStart
        while y <= scanEnd {
            let aboveStart = max(yMin, y - lookbackPx)
            let aboveEnd = max(aboveStart + 1, y - max(2, lookbackPx / 4))
            var aboveLumSum = 0.0
            var aboveDarkSum = 0.0
            var aboveCnt = 0
            for ay in aboveStart..<aboveEnd {
                aboveLumSum += rowMean[ay]
                aboveDarkSum += rowDarkFrac[ay]
                aboveCnt += 1
            }
            let aboveLum = aboveCnt > 0 ? aboveLumSum / Double(aboveCnt) : 255
            let aboveDark = aboveCnt > 0 ? aboveDarkSum / Double(aboveCnt) : 0

            let isFullWidthBar = rowDarkFrac[y] <= 0.25 && rowMean[y] >= max(42.0, aboveLum + 25.0)
            if isFullWidthBar && aboveDark >= 0.48 && aboveLum <= 30.0 {
                var e = y
                while e + 1 <= scanEnd && (e - y) < maxBarHeight && rowDarkFrac[e + 1] <= 0.30 && rowMean[e + 1] >= 40.0 {
                    e += 1
                }
                if (e - y + 1) >= minBarHeight {
                    barStartY = y
                    barEndY = e
                    break
                } else {
                    // Thin beat line / transient flash — skip and keep scanning down to the real judgment bar
                    y = e + 1
                    continue
                }
            }
            y += 1
        }

        if let s = barStartY, let e = barEndY {
            let centerY = (Double(s + e) * 0.5) / Double(h)
            return (horiz.left, horiz.right, centerY)
        }
        return (horiz.left, horiz.right, nil)
    }

    // MARK: - Live Measurement State

    private let stateLock = NSLock()
    private let videoQueue = DispatchQueue(label: "org.djmaxmac.sync.video", qos: .userInitiated)
    private let visionQueue = DispatchQueue(label: "org.djmaxmac.sync.vision", qos: .utility)

    private var stream: SCStream?
    private var eventTap: CFMachPort?
    private var eventTapRunLoopSource: CFRunLoopSource?
    private var eventTapThread: Thread?
    private var eventTapRunLoop: CFRunLoop?

    private var tracker: LaneNoteTracker?
    private var layout: GearLayoutConfig = GearLayoutConfig()
    private var targetPID: pid_t = 0
    private var isGameFocused = true
    private var focusObserver: NSObjectProtocol?
    private var keyCodeToLane: [UInt16: Int] = [:]

    private var isRunningSession = false
    private var enableVisionOCR = true
    private var sessionStartHostSec: Double = 0
    private var framesProcessed = 0
    private var lastCapturedHeight: Int = 720
    private var lastScrollSpeed: Double?
    private var lastVisionScanSec: Double = 0
    private var lastVisionLabelSec: Double = -10
    private var lastGameplayActivitySec: Double = -10
    private var lastVisionSawFast = false
    private var lastVisionSawSlow = false
    private var isVisionBusy = false

    private var arrivals: [NoteArrivalEvent] = []
    private var keyEvents: [LaneKeyPressEvent] = []
    private var gameLabels: [GameJudgmentLabelEvent] = []
    private var telemetryTimer: DispatchSourceTimer?
    private var onTelemetry: (@Sendable (LiveSyncTelemetry) -> Void)?

    /// Current monotonic host time in seconds (exact same `mach_absolute_time` domain as `ScreenCaptureKit` & `CGEvent`).
    private static let timebaseNumer: Double = {
        var info = mach_timebase_info_data_t(numer: 1, denom: 1)
        mach_timebase_info(&info)
        return Double(info.numer) / Double(max(info.denom, 1))
    }()

    public static func currentHostTimeSec() -> Double {
        Double(mach_absolute_time()) * timebaseNumer / 1_000_000_000.0
    }

    /// Starts live zero-overlay precision measurement on the active `DJMAX RESPECT V` window.
    public func start(
        layout: GearLayoutConfig,
        enableVisionOCR: Bool = true,
        onTelemetry: @escaping @Sendable (LiveSyncTelemetry) -> Void
    ) async throws {
        guard Self.hasScreenRecordingPermission() else {
            _ = Self.requestScreenRecordingPermission()
            throw LiveSyncError.screenRecordingPermissionDenied
        }
        guard Self.hasInputMonitoringPermission() else {
            _ = Self.requestInputMonitoringPermission()
            throw LiveSyncError.inputMonitoringPermissionDenied
        }

        let window = try await Self.findDJMAXWindow()
        let ownerPID = window.owningApplication?.processID ?? 0
        let frontPID = await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0 }

        stateLock.withLock {
            self.layout = layout
            self.tracker = LaneNoteTracker(layout: layout)
            self.targetPID = ownerPID
            self.isGameFocused = (ownerPID == 0 || frontPID == ownerPID)
            self.keyCodeToLane = Dictionary(uniqueKeysWithValues: layout.laneKeyCodes.enumerated().map { ($1, $0) })
            self.arrivals.removeAll()
            self.keyEvents.removeAll()
            self.gameLabels.removeAll()
            self.framesProcessed = 0
            self.lastScrollSpeed = nil
            self.lastVisionScanSec = 0
            self.lastVisionLabelSec = -10
            self.lastGameplayActivitySec = -10
            self.lastVisionSawFast = false
            self.lastVisionSawSlow = false
            self.isVisionBusy = false
            self.sessionStartHostSec = Self.currentHostTimeSec()
            self.enableVisionOCR = enableVisionOCR
            self.isRunningSession = true
            self.onTelemetry = onTelemetry
        }

        await startFocusObserver(targetPID: ownerPID)

        // 1. Start CGEventTap on dedicated background thread so key timestamps stay sub-millisecond accurate
        do {
            try startKeyEventTap()
        } catch {
            await stopFocusObserver()
            stateLock.withLock { self.isRunningSession = false }
            throw error
        }

        // 2. Start ScreenCaptureKit stream at 120fps, capped at 720p height for <0.15ms/frame low-latency tracking
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let cfg = SCStreamConfiguration()
        cfg.showsCursor = false
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 120)
        cfg.queueDepth = 2
        let aspect = max(0.5, window.frame.width / max(1.0, window.frame.height))
        let capH = min(720, max(480, Int(window.frame.height)))
        let capW = (Int((Double(capH) * aspect).rounded()) & ~1)
        cfg.width = max(640, capW)
        cfg.height = capH
        stateLock.withLock { self.lastCapturedHeight = capH }

        let scStream = SCStream(filter: filter, configuration: cfg, delegate: self)
        try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        do {
            try await scStream.startCapture()
        } catch {
            stopKeyEventTap()
            await stopFocusObserver()
            stateLock.withLock { self.isRunningSession = false }
            throw LiveSyncError.captureFailed(error.localizedDescription)
        }

        stateLock.withLock {
            self.stream = scStream
        }

        startTelemetryTimer()
    }

    /// Stops live capture cleanly and returns the full precision `SyncAnalysisReport`.
    public func stopAndAnalyze(
        mode: SyncSessionMode = .autoCenter,
        currentInGameTiming: Int,
        fallbackZeroBiasAtTimingZeroMs: Double? = nil
    ) async -> SyncAnalysisReport {
        stopTelemetryTimer()
        stopKeyEventTap()
        await stopFocusObserver()

        let activeStream: SCStream? = stateLock.withLock {
            self.isRunningSession = false
            let s = self.stream
            self.stream = nil
            return s
        }

        if let activeStream {
            try? await activeStream.stopCapture()
        }

        // Flush any remaining in-flight tracks and snapshot collected events
        let (finalArrivals, finalKeys, finalLabels, laneCount, judgmentWindow): ([NoteArrivalEvent], [LaneKeyPressEvent], [GameJudgmentLabelEvent], Int, SyncJudgmentWindow) = stateLock.withLock {
            if let tr = self.tracker {
                let h = Double(self.lastCapturedHeight)
                let judgeY = self.layout.judgmentLineY * h
                let gearSpan = max(40.0, (self.layout.judgmentLineY - self.layout.gearTop) * h)
                self.arrivals.append(contentsOf: tr.flushRemaining(judgeYPx: judgeY, gearSpan: gearSpan))
            }
            return (self.arrivals, self.keyEvents, self.gameLabels, self.layout.buttonMode.laneCount, self.layout.activeJudgmentWindow)
        }

        return SyncEstimator.analyze(
            arrivals: finalArrivals,
            keyEvents: finalKeys,
            gameLabels: finalLabels,
            mode: mode,
            judgmentWindow: judgmentWindow,
            currentInGameTiming: currentInGameTiming,
            fallbackZeroBiasAtTimingZeroMs: fallbackZeroBiasAtTimingZeroMs,
            expectedLaneCount: laneCount
        )
    }

    @MainActor
    private func startFocusObserver(targetPID: pid_t) {
        stopFocusObserver()
        guard targetPID > 0 else { return }
        focusObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            let focused = (app.processIdentifier == targetPID)
            self.stateLock.withLock {
                self.isGameFocused = focused
            }
        }
    }

    @MainActor
    private func stopFocusObserver() {
        if let obs = focusObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            focusObserver = nil
        }
    }

    // MARK: - Telemetry Timer

    private func startTelemetryTimer() {
        stopTelemetryTimer()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let (snapshot, cb): (LiveSyncTelemetry, (@Sendable (LiveSyncTelemetry) -> Void)?) = {
                self.stateLock.lock()
                defer { self.stateLock.unlock() }
                let now = Self.currentHostTimeSec()
                let t = LiveSyncTelemetry(
                    isRunning: self.isRunningSession,
                    elapsedSec: self.isRunningSession ? max(0, now - self.sessionStartHostSec) : 0,
                    framesProcessed: self.framesProcessed,
                    detectedArrivals: self.arrivals.count,
                    recordedKeyPresses: self.keyEvents.filter { $0.isDown }.count,
                    observedFastLabels: self.gameLabels.filter { $0.isFast }.count,
                    observedSlowLabels: self.gameLabels.filter { !$0.isFast }.count,
                    currentScrollSpeedPxPerSec: self.lastScrollSpeed
                )
                return (t, self.onTelemetry)
            }()
            cb?(snapshot)
        }
        telemetryTimer = timer
        timer.resume()
    }

    private func stopTelemetryTimer() {
        telemetryTimer?.cancel()
        telemetryTimer = nil
    }

    // MARK: - CGEventTap Key Timestamp Capture

    private func startKeyEventTap() throws {
        stopKeyEventTap()

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let calibrator = Unmanaged<LiveSyncCalibrator>.fromOpaque(userInfo).takeUnretainedValue()
                calibrator.handleCGEvent(type: type, event: event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ) else {
            throw LiveSyncError.inputMonitoringPermissionDenied
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.eventTap = tap
        self.eventTapRunLoopSource = source

        let sem = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            guard let self else {
                sem.signal()
                return
            }
            let (src, machTap): (CFRunLoopSource?, CFMachPort?) = self.stateLock.withLock {
                (self.eventTapRunLoopSource, self.eventTap)
            }
            guard let src, let machTap else {
                sem.signal()
                return
            }
            let rl = CFRunLoopGetCurrent()
            self.stateLock.withLock {
                self.eventTapRunLoop = rl
            }
            CFRunLoopAddSource(rl, src, .commonModes)
            CGEvent.tapEnable(tap: machTap, enable: true)
            sem.signal()
            CFRunLoopRun()
            CFRunLoopRemoveSource(rl, src, .commonModes)
        }
        thread.qualityOfService = .userInteractive
        thread.name = "DJMAXSyncKeyTap"
        self.eventTapThread = thread
        thread.start()
        _ = sem.wait(timeout: .now() + 2.0)
    }

    private func stopKeyEventTap() {
        stateLock.lock()
        let rl = eventTapRunLoop
        let tap = eventTap
        eventTapRunLoop = nil
        eventTap = nil
        eventTapRunLoopSource = nil
        eventTapThread = nil
        stateLock.unlock()

        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let rl {
            CFRunLoopStop(rl)
        }
    }

    private func handleCGEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return
        }

        // Ignore OS key-repeat events; only real physical press/release edges matter
        if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
            return
        }

        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let isDown: Bool
        if type == .keyDown {
            isDown = true
        } else if type == .keyUp {
            isDown = false
        } else if type == .flagsChanged {
            // Support Shift / modifier keys if mapped
            let flags = event.flags
            if keyCode == 56 || keyCode == 60 {
                isDown = flags.contains(.maskShift)
            } else {
                return
            }
        } else {
            return
        }

        // CGEvent timestamp is in nanoseconds on the exact same mach_absolute_time clock as ScreenCaptureKit
        let tsSec = Double(event.timestamp) / 1_000_000_000.0

        stateLock.withLock {
            guard isRunningSession, isGameFocused, let lane = keyCodeToLane[keyCode] else {
                return
            }
            if isDown {
                lastGameplayActivitySec = max(lastGameplayActivitySec, tsSec)
            }
            keyEvents.append(LaneKeyPressEvent(lane: lane, timestampSec: tsSec, isDown: isDown))
        }
    }

    // MARK: - Throttled Vision FAST/SLOW Label Cross-Check (Neural Engine)

    private func maybeScheduleVisionLabelScan(pixelBuffer: CVPixelBuffer, timestampSec: Double, layout: GearLayoutConfig) {
        stateLock.lock()
        guard enableVisionOCR else {
            stateLock.unlock()
            return
        }
        // Only run Vision OCR while actively playing (recent note arrival or lane key press within 1.2s)
        // so song-select menus, pause overlays, and result screens between songs never emit fake FAST/SLOW labels!
        let isActivelyPlaying = (timestampSec - lastGameplayActivitySec) <= 1.2
        let shouldRun = isActivelyPlaying && !isVisionBusy && (timestampSec - lastVisionScanSec >= 0.065)
        if shouldRun {
            isVisionBusy = true
            lastVisionScanSec = timestampSec
        } else if !isActivelyPlaying {
            lastVisionSawFast = false
            lastVisionSawSlow = false
        }
        stateLock.unlock()
        guard shouldRun else { return }

        // Crop the entire gear column from TOP (4%) down to judgmentLineY + 4% so FAST/SLOW labels
        // are detected regardless of HUD preset (Default, CUSTOM 1 top/mid/bottom).
        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        let gearW = (layout.gearRight - layout.gearLeft) * Double(w)
        let cropX = max(0, Int(((layout.gearLeft * Double(w)) - gearW * 0.06).rounded()))
        let cropW = max(80, min(w - cropX, Int((gearW * 1.12).rounded())))
        let cropY = max(0, Int((0.04 * Double(h)).rounded()))
        let cropH = max(100, min(h - cropY, Int(((layout.judgmentLineY + 0.04 - 0.04) * Double(h)).rounded())))

        guard let croppedCG = copyCroppedCGImage(from: pixelBuffer, rect: CGRect(x: cropX, y: cropY, width: cropW, height: cropH)) else {
            stateLock.lock()
            isVisionBusy = false
            stateLock.unlock()
            return
        }

        visionQueue.async { [weak self] in
            defer {
                self?.stateLock.lock()
                self?.isVisionBusy = false
                self?.stateLock.unlock()
            }
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.recognitionLanguages = ["en-US"]
            req.usesLanguageCorrection = false
            req.customWords = ["FAST", "SLOW"]
            req.minimumTextHeight = 0.012
            let handler = VNImageRequestHandler(cgImage: croppedCG, options: [:])
            guard (try? handler.perform([req])) != nil,
                  let observations = req.results else {
                return
            }
            var sawFast = false
            var sawSlow = false
            for obs in observations {
                guard let text = obs.topCandidates(1).first?.string.uppercased() else { continue }
                if text.contains("FAST") { sawFast = true }
                if text.contains("SLOW") { sawSlow = true }
            }
            guard let self else { return }
            self.stateLock.lock()
            let prevFast = self.lastVisionSawFast
            let prevSlow = self.lastVisionSawSlow
            self.lastVisionSawFast = sawFast
            self.lastVisionSawSlow = sawSlow
            if sawFast != sawSlow && self.isRunningSession {
                // Rising-edge trigger prevents a single lingering flash from double-counting,
                // while capturing consecutive intentional FAST/SLOW boundary hits cleanly every >= 240ms.
                let isRisingEdge = sawFast ? !prevFast : !prevSlow
                let dt = timestampSec - self.lastVisionLabelSec
                if (isRisingEdge && dt >= 0.12) || dt >= 0.24 {
                    self.lastVisionLabelSec = timestampSec
                    self.gameLabels.append(GameJudgmentLabelEvent(timestampSec: timestampSec, isFast: sawFast))
                }
            }
            self.stateLock.unlock()
        }
    }

    private func copyCroppedCGImage(from pixelBuffer: CVPixelBuffer, rect: CGRect) -> CGImage? {
        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        let bpr = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let rx = max(0, min(w - 1, Int(rect.origin.x)))
        let ry = max(0, min(h - 1, Int(rect.origin.y)))
        let rw = max(1, min(w - rx, Int(rect.size.width)))
        let rh = max(1, min(h - ry, Int(rect.size.height)))

        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let outBpr = rw * 4
        guard let ctx = CGContext(
            data: nil,
            width: rw,
            height: rh,
            bitsPerComponent: 8,
            bytesPerRow: outBpr,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ), let dst = ctx.data else { return nil }

        let srcBytes = base.assumingMemoryBound(to: UInt8.self)
        let dstBytes = dst.assumingMemoryBound(to: UInt8.self)
        for row in 0..<rh {
            let srcRow = srcBytes.advanced(by: (ry + row) * bpr + rx * 4)
            let dstRow = dstBytes.advanced(by: row * outBpr)
            memcpy(dstRow, srcRow, outBpr)
        }
        return ctx.makeImage()
    }
}

extension LiveSyncCalibrator: SCStreamOutput, SCStreamDelegate {
    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, CMSampleBufferIsValid(sampleBuffer) else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let ptsSec = CMTimeGetSeconds(pts)
        guard ptsSec.isFinite && ptsSec > 0 else { return }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        let bpr = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer)?.assumingMemoryBound(to: UInt8.self) else { return }

        stateLock.lock()
        guard isRunningSession, let activeTracker = self.tracker else {
            stateLock.unlock()
            return
        }
        let currentLayout = self.layout
        self.lastCapturedHeight = h
        let newArrivals = activeTracker.processBGRAFrame(
            baseAddress: base,
            width: w,
            height: h,
            bytesPerRow: bpr,
            timestampSec: ptsSec
        )
        self.framesProcessed += 1
        if !newArrivals.isEmpty {
            self.arrivals.append(contentsOf: newArrivals)
            self.lastScrollSpeed = newArrivals.last?.scrollSpeedPxPerSec
            self.lastGameplayActivitySec = max(self.lastGameplayActivitySec, ptsSec)
        }
        stateLock.unlock()

        maybeScheduleVisionLabelScan(pixelBuffer: pixelBuffer, timestampSec: ptsSec, layout: currentLayout)
    }
}
