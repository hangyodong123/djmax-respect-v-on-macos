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
    case invalidGearLayout(String)
    case captureFailed(String)
    case visionWarmupTimedOut
    case visionWarmupFailed(String)

    public var errorDescription: String? {
        switch self {
        case .screenRecordingPermissionDenied:
            return "macOS '화면 기록' 권한이 필요합니다. 시스템 설정 > 개인정보 보호 및 보안 > 화면 및 시스템 오디오 녹음에서 DJMAX Mac Launcher를 허용한 뒤 앱을 다시 열어 주세요."
        case .inputMonitoringPermissionDenied:
            return "macOS '입력 모니터링' 권한이 필요합니다. 시스템 설정 > 개인정보 보호 및 보안 > 입력 모니터링에서 DJMAX Mac Launcher를 허용한 뒤 앱을 다시 열어 주세요."
        case .gameWindowNotFound:
            return "실행 중인 'DJMAX RESPECT V' 창을 찾을 수 없습니다. 먼저 게임을 실행하고 창이 화면에 보이도록 띄운 뒤 다시 시도해 주세요."
        case .invalidGearLayout(let detail):
            return "기어/키 설정이 올바르지 않습니다: \(detail)"
        case .captureFailed(let detail):
            return "화면 캡처 오류: \(detail)"
        case .visionWarmupTimedOut:
            return "1단계 OCR 엔진 최초 준비가 평소보다 오래 걸리고 있습니다. 백그라운드에서 계속 준비 중이니 잠시 후 다시 시작해 주세요."
        case .visionWarmupFailed(let detail):
            return "1단계 OCR 엔진 초기화에 실패했습니다(\(detail)). 다시 시도해 주세요."
        }
    }
}

public enum VisionWarmupOutcome: Sendable, Equatable {
    case ready
    case cancelled
    case timedOut
    case failed(String)
}

/// Process-wide single-flight coordinator for Vision OCR warmup.
/// Shared across `LiveSyncCalibrator` instances so closing and reopening the calibration sheet never
/// re-runs warmup or spawns duplicate overlapping `VNRecognizeTextRequest` compilations.
public final class VisionOCRWarmupCoordinator: @unchecked Sendable {
    public static let shared = VisionOCRWarmupCoordinator()

    public final class CancelToken: @unchecked Sendable {
        private let lock = NSLock()
        private var _wasHardCancelled = false
        private var onCancelHandler: (() -> Void)?

        public var wasHardCancelled: Bool {
            lock.withLock { _wasHardCancelled }
        }

        public func setOnCancel(_ handler: @escaping () -> Void) {
            let fireNow: Bool = lock.withLock {
                if _wasHardCancelled { return true }
                onCancelHandler = handler
                return false
            }
            if fireNow { handler() }
        }

        public func triggerHardCancel() {
            let handler: (() -> Void)? = lock.withLock {
                guard !_wasHardCancelled else { return nil }
                _wasHardCancelled = true
                let h = onCancelHandler
                onCancelHandler = nil
                return h
            }
            handler?()
        }
    }

    public typealias WarmupRunner = @Sendable (CancelToken) -> Result<Void, Error>

    private struct Waiter {
        let resume: (VisionWarmupOutcome) -> Void
        let timeoutWorkItem: DispatchWorkItem
    }

    private let lock = NSLock()
    private let warmupQueue = DispatchQueue(label: "org.djmaxmac.sync.vision.warmup", qos: .userInitiated)
    private var _isWarmedUp = false
    private var _isInFlight = false
    private var waiters: [UUID: Waiter] = [:]
    private var hardCancelWorkItem: DispatchWorkItem?
    private var currentCancelToken: CancelToken?

    /// Testable/configurable runner and safety timeout (defaults to real Vision OCR dummy request + 35s hard safety bound).
    var runner: WarmupRunner = VisionOCRWarmupCoordinator.defaultVisionWarmupRunner
    var hardCancelSeconds: Double = 35.0

    public init() {}

    public var isWarmedUp: Bool {
        lock.withLock { _isWarmedUp }
    }

    public var isInFlight: Bool {
        lock.withLock { _isInFlight }
    }

    /// Resets warmup state (intended exclusively for deterministic unit tests).
    func resetForTesting(
        runner: WarmupRunner? = nil,
        hardCancelSeconds: Double = 35.0
    ) {
        let staleWaiters: [Waiter]
        let oldHardCancel: DispatchWorkItem?
        let oldToken: CancelToken?
        (staleWaiters, oldHardCancel, oldToken) = lock.withLock {
            let w = Array(waiters.values)
            waiters.removeAll()
            let hc = hardCancelWorkItem
            hardCancelWorkItem = nil
            let tok = currentCancelToken
            currentCancelToken = nil
            _isWarmedUp = false
            _isInFlight = false
            self.runner = runner ?? Self.defaultVisionWarmupRunner
            self.hardCancelSeconds = hardCancelSeconds
            return (w, hc, tok)
        }
        oldHardCancel?.cancel()
        oldToken?.triggerHardCancel()
        for w in staleWaiters {
            w.timeoutWorkItem.cancel()
            w.resume(.cancelled)
        }
    }

    /// Ensures Vision OCR is warmed up via process-wide single-flight execution.
    /// - UI `timeoutSeconds` detaches only the caller so the UI never freezes, while allowing an in-flight
    ///   OS warmup to finish in the background instead of restarting from 0% on every retry.
    /// - A separate `hardCancelSeconds` (default 35s) cancels a genuinely wedged Vision request while keeping
    ///   `isInFlight == true` until the worker actually exits so duplicate overlapping requests never launch.
    public func warmupIfNeeded(
        timeoutSeconds: Double = 10.0,
        registerCancelHook: ((@escaping @Sendable () -> Void) -> Void)? = nil
    ) async -> VisionWarmupOutcome {
        if lock.withLock({ _isWarmedUp }) {
            return .ready
        }

        let waiterID = UUID()
        return await withCheckedContinuation { (continuation: CheckedContinuation<VisionWarmupOutcome, Never>) in
            var shouldStartWorker = false
            var workerRunner: WarmupRunner?
            var workerToken: CancelToken?
            var workerHardCancelSec: Double = 35.0
            var immediateOutcome: VisionWarmupOutcome?

            let timeoutWork = DispatchWorkItem { [weak self] in
                self?.finishSingleWaiter(id: waiterID, outcome: .timedOut)
            }

            lock.withLock {
                if _isWarmedUp {
                    immediateOutcome = .ready
                    return
                }
                waiters[waiterID] = Waiter(
                    resume: { outcome in continuation.resume(returning: outcome) },
                    timeoutWorkItem: timeoutWork
                )
                if !_isInFlight {
                    _isInFlight = true
                    shouldStartWorker = true
                    workerRunner = self.runner
                    let token = CancelToken()
                    self.currentCancelToken = token
                    workerToken = token
                    workerHardCancelSec = self.hardCancelSeconds
                }
            }

            if let immediateOutcome {
                timeoutWork.cancel()
                continuation.resume(returning: immediateOutcome)
                return
            }

            registerCancelHook? { [weak self] in
                self?.finishSingleWaiter(id: waiterID, outcome: .cancelled)
            }

            if timeoutSeconds > 0 {
                let delay = DispatchTimeInterval.milliseconds(max(10, Int((timeoutSeconds * 1000.0).rounded())))
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay, execute: timeoutWork)
            }

            if shouldStartWorker, let activeRunner = workerRunner, let token = workerToken {
                let hardItem = DispatchWorkItem {
                    token.triggerHardCancel()
                }
                lock.withLock {
                    self.hardCancelWorkItem = hardItem
                }
                if workerHardCancelSec > 0 {
                    let hardDelay = DispatchTimeInterval.milliseconds(max(50, Int((workerHardCancelSec * 1000.0).rounded())))
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + hardDelay, execute: hardItem)
                }

                warmupQueue.async { [weak self] in
                    let result = activeRunner(token)
                    guard let self else { return }
                    let outcome: VisionWarmupOutcome
                    switch result {
                    case .success:
                        outcome = token.wasHardCancelled
                            ? .failed("초기화 시간 초과로 중단되었습니다")
                            : .ready
                    case .failure(let err):
                        outcome = .failed(err.localizedDescription)
                    }
                    self.completeWorker(outcome: outcome, token: token)
                }
            }
        }
    }

    private func finishSingleWaiter(id: UUID, outcome: VisionWarmupOutcome) {
        let waiter: Waiter? = lock.withLock {
            waiters.removeValue(forKey: id)
        }
        guard let waiter else { return }
        waiter.timeoutWorkItem.cancel()
        waiter.resume(outcome)
    }

    private func completeWorker(outcome: VisionWarmupOutcome, token: CancelToken) {
        let pendingWaiters: [Waiter]
        let hardItem: DispatchWorkItem?
        (pendingWaiters, hardItem) = lock.withLock {
            if outcome == .ready && !token.wasHardCancelled {
                _isWarmedUp = true
            }
            _isInFlight = false
            if currentCancelToken === token {
                currentCancelToken = nil
            }
            let hc = hardCancelWorkItem
            hardCancelWorkItem = nil
            let all = Array(waiters.values)
            waiters.removeAll()
            return (all, hc)
        }
        hardItem?.cancel()
        for w in pendingWaiters {
            w.timeoutWorkItem.cancel()
            w.resume(outcome)
        }
    }

    private static let defaultVisionWarmupRunner: WarmupRunner = { cancelToken in
        // Synthesize a neutral 360x480 dark image matching the real Step 1 gear crop size so Vision warms up
        // the exact `.accurate` English text recognition pipeline before the first note arrives.
        let w = 360
        let h = 480
        let bpr = w * 4
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bpr,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else {
            return .failure(NSError(domain: "VisionOCRWarmup", code: -1, userInfo: [NSLocalizedDescriptionKey: "더미 이미지 버퍼 생성 실패"]))
        }
        ctx.setFillColor(gray: 16.0 / 255.0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        guard let dummyCG = ctx.makeImage() else {
            return .failure(NSError(domain: "VisionOCRWarmup", code: -1, userInfo: [NSLocalizedDescriptionKey: "더미 이미지 생성 실패"]))
        }

        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages = ["en-US"]
        req.usesLanguageCorrection = false
        req.customWords = ["FAST", "SLOW"]
        req.minimumTextHeight = 0.012
        cancelToken.setOnCancel {
            req.cancel()
        }
        if cancelToken.wasHardCancelled {
            return .failure(NSError(domain: "VisionOCRWarmup", code: -2, userInfo: [NSLocalizedDescriptionKey: "워밍업 시간 초과"]))
        }
        let handler = VNImageRequestHandler(cgImage: dummyCG, options: [:])
        do {
            try handler.perform([req])
            return .success(())
        } catch {
            return .failure(error)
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
    public let windowID: CGWindowID
    public let windowTitle: String
    public let windowWidth: Int
    public let windowHeight: Int
    public let ownerPID: pid_t
    public let displayName: String?
    public let displayRefreshHz: Int?
    public var displayUID: String? = nil

    func hasSameSource(as other: Self) -> Bool {
        windowID == other.windowID && ownerPID == other.ownerPID
            && windowWidth == other.windowWidth && windowHeight == other.windowHeight
            && displayName == other.displayName && displayRefreshHz == other.displayRefreshHz && displayUID == other.displayUID
    }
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
            return nil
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

    /// Computes aspect-preserving even capture dimensions shared by both one-shot snapshots and live 120fps streams
    /// so normalized gear/judgment-line coordinates (`0.0...1.0`) align identically with zero letterboxing across any aspect ratio.
    public static func captureDimensions(windowWidth: Double, windowHeight: Double, maxHeight: Int) -> (width: Int, height: Int) {
        let safeW = max(1.0, windowWidth)
        let safeH = max(1.0, windowHeight)
        let aspect = max(0.5, safeW / safeH)
        let capH = max(360, min(maxHeight, Int(safeH.rounded()))) & ~1
        let rawW = Int((Double(capH) * aspect).rounded()) & ~1
        if rawW < 640 {
            let scaledH = max(360, Int((640.0 / aspect).rounded()) & ~1)
            return (640, scaledH)
        }
        return (rawW, capH)
    }

    /// Detects mid-session window resizes or aspect changes that invalidate normalized gear coordinates and pixel scroll speed.
    public static func hasSignificantFrameResize(
        initialWidth: Int,
        initialHeight: Int,
        currentWidth: Int,
        currentHeight: Int
    ) -> Bool {
        guard initialWidth > 0, initialHeight > 0, currentWidth > 0, currentHeight > 0 else { return false }
        if abs(currentWidth - initialWidth) >= 16 || abs(currentHeight - initialHeight) >= 16 {
            return true
        }
        let initAspect = Double(initialWidth) / Double(initialHeight)
        let curAspect = Double(currentWidth) / Double(currentHeight)
        return abs(curAspect - initAspect) / max(0.1, initAspect) >= 0.02
    }

    /// Distinguishes Left Shift (`keyCode == 56`, `NX_DEVICELSHIFTKEYMASK = 0x2`) from Right Shift
    /// (`keyCode == 60`, `NX_DEVICERSHIFTKEYMASK = 0x4`) so releasing one Shift while holding the other
    /// reports an accurate `isDown == false` release edge.
    public static func shiftKeyIsDown(keyCode: UInt16, rawFlags: UInt64) -> Bool {
        let leftMask: UInt64 = 0x0000_0002
        let rightMask: UInt64 = 0x0000_0004
        let hasDeviceSideBits = (rawFlags & (leftMask | rightMask)) != 0
        switch keyCode {
        case 56:
            return hasDeviceSideBits
                ? ((rawFlags & leftMask) != 0)
                : ((rawFlags & CGEventFlags.maskShift.rawValue) != 0)
        case 60:
            return hasDeviceSideBits
                ? ((rawFlags & rightMask) != 0)
                : ((rawFlags & CGEventFlags.maskShift.rawValue) != 0)
        default:
            return false
        }
    }

    /// Lightweight metadata-only probe of the running `DJMAX RESPECT V` window's host display and dimensions
    /// (zero pixel capture, never triggers a macOS permission dialog). Resolves dual-monitor mismatches as soon
    /// as the Sync Calibrator sheet opens.
    public static func probeGameWindowContext() async -> (
        displayName: String?,
        displayRefreshHz: Int?,
        displayUID: String?,
        windowSize: (width: Int, height: Int),
        windowAspect: Double
    )? {
        guard hasScreenRecordingPermission() else { return nil }
        guard let window = try? await findDJMAXWindow() else { return nil }
        let w = Int(window.frame.width)
        let h = Int(window.frame.height)
        guard w > 0, h > 0 else { return nil }
        let aspect = Double(w) / Double(h)
        let hostDisplay = await MainActor.run {
            HardwareDetector.displayInfo(forWindowFrameCG: window.frame)
        }
        return (hostDisplay?.name, hostDisplay?.maxRefreshHz, hostDisplay?.uid, (w, h), aspect)
    }

    /// Captures a single clean screenshot of the running `DJMAX RESPECT V` window for visual gear setup.
    public static func captureGameSnapshot() async throws -> CapturedGameSnapshot {
        try Task.checkCancellation()
        guard hasScreenRecordingPermission() else {
            _ = requestScreenRecordingPermission()
            throw LiveSyncError.screenRecordingPermissionDenied
        }
        let window = try await findDJMAXWindow()
        try Task.checkCancellation()
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let cfg = SCStreamConfiguration()
        cfg.showsCursor = false
        let dims = captureDimensions(
            windowWidth: Double(window.frame.width),
            windowHeight: Double(window.frame.height),
            maxHeight: 900
        )
        cfg.width = dims.width
        cfg.height = dims.height
        let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        try Task.checkCancellation()
        let rawTitle = (window.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hostDisplay = await MainActor.run {
            HardwareDetector.displayInfo(forWindowFrameCG: window.frame)
        }
        return CapturedGameSnapshot(
            image: img,
            windowID: window.windowID,
            windowTitle: rawTitle.isEmpty ? "DJMAX RESPECT V" : rawTitle,
            windowWidth: Int(window.frame.width),
            windowHeight: Int(window.frame.height),
            ownerPID: window.owningApplication?.processID ?? 0,
            displayName: hostDisplay?.name,
            displayRefreshHz: hostDisplay?.maxRefreshHz,
            displayUID: hostDisplay?.uid
        )
    }

    /// Attempts to auto-detect the dark play gear horizontal boundaries (`gearLeft`, `gearRight`) from a gameplay snapshot.
    /// Rejects outer window margins/sidebars and prefers the pitch-black interior gear bounded by side rails.
    public static func autoDetectGearHorizontalBounds(from image: CGImage) -> (left: Double, right: Double)? {
        withGearPixels(from: image, detectHorizontalBounds)
    }

    // Share one BGRA conversion across both axes. The context owns the bytes for the duration of the scan.
    private static func withGearPixels<Result>(
        from image: CGImage,
        _ scan: (UnsafePointer<UInt8>, Int, Int) -> Result?
    ) -> Result? {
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
        return withExtendedLifetime(ctx) {
            scan(data.assumingMemoryBound(to: UInt8.self), w, h)
        }
    }

    private static func detectHorizontalBounds(
        _ bytes: UnsafePointer<UInt8>, width w: Int, height h: Int
    ) -> (left: Double, right: Double)? {
        // Compute low-percentile vertical luminance across y = 8%..65% of window height so long notes,
        // COMBO digits, and bright key beams don't break the dark lane span while preserving gear side rails.
        let y0 = Int(Double(h) * 0.08)
        let y1 = Int(Double(h) * 0.65)
        let sampleCount = 48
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
                // 15th percentile rejects tall long notes & COMBO digits while preserving bright gear side rails!
                let p15 = samples[min(samples.count - 1, Int(Double(samples.count) * 0.15))]
                colLum[x] = Double(p15)
                colMean[x] = Double(sum) / Double(samples.count)
            }
        }

        let edgeMargin = max(4, Int(Double(w) * 0.02))
        let railProbe = max(6, Int(Double(w) * 0.015))
        // Bridge single-lane bright obstructions (full-height long notes, key beams, HUD digits) up to ~9.5% of window width.
        let maxInteriorGap = max(12, Int(Double(w) * 0.095))
        let maxRailBridgeWidth = max(4, Int(Double(w) * 0.032))

        func findBestSpan(darkThreshold: Double) -> (start: Int, end: Int, score: Double)? {
            var rawSpans: [(Int, Int)] = []
            var curStart = -1
            for x in 0..<w {
                if colLum[x] < darkThreshold {
                    if curStart < 0 { curStart = x }
                } else if curStart >= 0 {
                    rawSpans.append((curStart, x))
                    curStart = -1
                }
            }
            if curStart >= 0 {
                rawSpans.append((curStart, w))
            }

            // Reject outer window borders/letterboxes before bridging, while keeping narrow (`>= 4px`) dark
            // inner-lane margins right inside the gear side rail so a full-height long note on Lane 1 or the
            // rightmost lane can still bridge cleanly back to the true outer rail!
            let minAnchorWidth = max(4, Int(Double(w) * 0.006))
            let innerSpans = rawSpans.filter { s, e in
                s > edgeMargin && e < (w - edgeMargin) && (e - s) >= minAnchorWidth
            }

            // Build candidate spans: raw inner spans plus gap-bridged contiguous runs.
            // Critically, NEVER bridge across a narrow, top-to-bottom bright gear side rail (`p15 >= 75` & narrow width),
            // which prevents dark outer BGA-OFF backgrounds from fusing across the rail into the lanes!
            var candidates: [(Int, Int)] = innerSpans
            if innerSpans.count >= 2 {
                for startIdx in 0..<innerSpans.count {
                    let mergedStart = innerSpans[startIdx].0
                    var mergedEnd = innerSpans[startIdx].1
                    if startIdx + 1 < innerSpans.count {
                        for i in (startIdx + 1)..<innerSpans.count {
                            let (ns, ne) = innerSpans[i]
                            let gap = ns - mergedEnd
                            guard gap <= maxInteriorGap else { break }
                            let gapPeakP15 = (mergedEnd..<ns).map { colLum[$0] }.max() ?? 0.0
                            let isOuterGearRail = (gapPeakP15 >= 75.0 && gap <= maxRailBridgeWidth)
                            if isOuterGearRail { break }
                            mergedEnd = ne
                            candidates.append((mergedStart, mergedEnd))
                        }
                    }
                }
            }

            var best: (start: Int, end: Int, score: Double)?
            for (s, e) in candidates {
                if s <= edgeMargin || e >= (w - edgeMargin) { continue }
                let len = e - s
                let frac = Double(len) / Double(w)
                guard frac >= 0.16, frac <= 0.56 else { continue }

                // Check for brighter gear frame/rails immediately outside [s, e]
                let leftRailStart = max(0, s - railProbe)
                let rightRailEnd = min(w, e + railProbe)
                let leftRailPeak = (leftRailStart..<s).map { colMean[$0] }.max() ?? 0
                let rightRailPeak = (e..<rightRailEnd).map { colMean[$0] }.max() ?? 0
                let leftRailP15 = (leftRailStart..<s).map { colLum[$0] }.max() ?? 0
                let rightRailP15 = (e..<rightRailEnd).map { colLum[$0] }.max() ?? 0
                // Cap rail brightness bonuses at 110 so a real bright gear rail (lum ~120-160) is never outscored
                // by a glowing 255-luminance full-height long note masquerading as an interior "rail"!
                let railBonus = min(110.0, min(leftRailPeak, rightRailPeak))
                let solidRailBonus = min(110.0, min(leftRailP15, rightRailP15))
                let cappedLeftRail = min(120.0, leftRailPeak)
                let cappedRightRail = min(120.0, rightRailPeak)

                // Use median interior `colLum` (p50 across columns) instead of mean so a single bright full-height
                // long note covering 1 of 4 lanes does not penalize the full 4-lane gear behind a 3-lane crop!
                let sortedInterior = colLum[s..<e].sorted()
                let interiorP15 = sortedInterior.isEmpty ? 255.0 : sortedInterior[sortedInterior.count / 2]

                // Prefer centered/standard gear spans bounded on BOTH sides by genuine continuous gear side rails
                let centerDist = abs((Double(s + e) * 0.5 / Double(w)) - 0.5)
                let symmetryPenalty = abs(cappedLeftRail - cappedRightRail) * 0.35
                let railFloorBonus = railBonus >= 45.0 ? 80.0 : 0.0
                let solidRailFloorBonus = solidRailBonus >= 60.0 ? 75.0 : 0.0
                let score = railBonus * 2.2
                    + solidRailBonus * 1.1
                    + railFloorBonus
                    + solidRailFloorBonus
                    + frac * 115.0
                    - interiorP15 * 4.5
                    - centerDist * 55.0
                    - symmetryPenalty
                if best == nil || score > best!.score {
                    best = (s, e, score)
                }
            }
            return best
        }

        // Evaluate multiple interior darkness thresholds (12..38) and pick the highest-scoring bounded gear
        // so a subtle key-beam glow (p15 = 13) on one lane never truncates a 4-lane gear to 3 lanes,
        // while brighter gear skins still work cleanly.
        let thresholds: [Double] = [12.0, 18.0, 22.0, 28.0, 38.0]
        var picked: (start: Int, end: Int, score: Double)?
        for th in thresholds {
            if let cand = findBestSpan(darkThreshold: th) {
                if picked == nil || cand.score > picked!.score {
                    picked = cand
                }
            }
        }
        guard let picked else { return nil }
        return (Double(picked.start) / Double(w), Double(picked.end) / Double(w))
    }

    /// Auto-detects horizontal gear boundaries (`left`, `right`) AND the vertical `judgmentLineY` center
    /// by locating the full-width horizontal judgment bar right below the dark note track.
    public static func autoDetectGearGeometry(from image: CGImage) -> (left: Double, right: Double, judgmentLineY: Double?)? {
        guard let detailed = detectGearGeometryDetailed(from: image) else { return nil }
        return (detailed.left, detailed.right, detailed.judgmentLineY)
    }

    private struct DetailedGearGeometry {
        let left: Double
        let right: Double
        let judgmentLineY: Double?
        let lowerThinBandYs: [Double]
    }

    private static func detectGearGeometryDetailed(from image: CGImage) -> DetailedGearGeometry? {
        withGearPixels(from: image, detectGearGeometry)
    }

    private static func detectGearGeometry(
        _ bytes: UnsafePointer<UInt8>, width w: Int, height h: Int
    ) -> DetailedGearGeometry? {
        guard let horiz = detectHorizontalBounds(bytes, width: w, height: h) else { return nil }
        let gearW = horiz.right - horiz.left
        let x0 = max(0, Int((horiz.left + gearW * 0.05) * Double(w)))
        let x1 = min(w, Int((horiz.right - gearW * 0.05) * Double(w)))
        guard x1 > x0 + 16 else {
            return DetailedGearGeometry(left: horiz.left, right: horiz.right, judgmentLineY: nil, lowerThinBandYs: [])
        }
        let xStep = max(1, (x1 - x0) / 80)

        let yMin = Int(Double(h) * 0.44)
        let yMax = min(h - 2, Int(Double(h) * 0.88))
        var rowMean = [Double](repeating: 0, count: h)
        var rowDarkFrac = [Double](repeating: 1, count: h)
        var rowP20 = [Double](repeating: 0, count: h)
        var rowVals: [Int] = []
        rowVals.reserveCapacity(90)

        for y in yMin...yMax {
            rowVals.removeAll(keepingCapacity: true)
            var sum = 0
            var dark = 0
            var x = x0
            while x < x1 {
                let off = (y * w + x) * 4
                let lum = (Int(bytes[off + 2]) * 77 + Int(bytes[off + 1]) * 150 + Int(bytes[off]) * 29) >> 8
                rowVals.append(lum)
                sum += lum
                if lum < 26 { dark += 1 }
                x += xStep
            }
            if !rowVals.isEmpty {
                rowMean[y] = Double(sum) / Double(rowVals.count)
                rowDarkFrac[y] = Double(dark) / Double(rowVals.count)
                rowVals.sort()
                rowP20[y] = Double(rowVals[min(rowVals.count - 1, Int(Double(rowVals.count) * 0.20))])
            }
        }

        // Score every row in y = 58%..84% using `rowP20` (horizontal 20th-percentile luminance across the entire gear).
        // Because a single-lane or two-lane bright hit flare never covers >=80% of the gear width, `rowP20` stays
        // rock-solid on the true full-width judgment bar (`p20 = 80..230`), drops sharply immediately below it
        // (`y + 2%..5%` onto the key deck, `p20 = 30..45`), and stays dark in the upper note track (`y - 18%..5%`)!
        let scanStart = max(yMin + 24, Int(Double(h) * 0.58))
        let scanEnd = min(yMax - 12, Int(Double(h) * 0.84))
        let belowOffLo = max(6, Int(Double(h) * 0.020))
        let belowOffHi = max(belowOffLo + 4, Int(Double(h) * 0.055))
        let trackOffLo = max(16, Int(Double(h) * 0.045))
        let trackOffHi = max(trackOffLo + 12, Int(Double(h) * 0.19))

        struct RowBandCandidate {
            let y: Int
            let score: Double
            let p20: Double
            let belowDrop: Double
            let trackP20: Double

            // Keep the key deck outside a dim stripe even when it exceeds the absolute
            // brightness floor. Use the same local midpoint for thickness and centering.
            static func bandThreshold(p20: Double, belowDrop: Double) -> Double {
                max(36.0, p20 * 0.72, p20 - belowDrop * 0.5)
            }

            var bandThreshold: Double { Self.bandThreshold(p20: p20, belowDrop: belowDrop) }
        }

        func brightnessDropBelow(_ y: Int) -> Double {
            let start = min(yMax, y + belowOffLo)
            let end = min(yMax, y + belowOffHi)
            guard end > start else { return 0 }
            var sum = 0.0
            for by in start..<end { sum += rowP20[by] }
            return rowP20[y] - sum / Double(end - start)
        }

        let minimumBarMean = 48.0
        let minimumBarDrop = 10.0
        var rawCandidates: [RowBandCandidate] = []
        rawCandidates.reserveCapacity(scanEnd - scanStart + 1)
        var trackP20Vals: [Double] = []
        trackP20Vals.reserveCapacity(trackOffHi - trackOffLo)
        for y in scanStart...scanEnd {
            let p20 = rowP20[y]
            guard p20 >= 36.0 && rowDarkFrac[y] <= 0.18 && rowMean[y] >= minimumBarMean else { continue }

            // Measure immediate brightness below this row (key deck below the true judgment bar is much dimmer in p20,
            // whereas a hit flare ABOVE the judgment bar has the even brighter bar right below it -> negative drop!).
            let belowDrop = brightnessDropBelow(y)
            guard belowDrop >= minimumBarDrop else { continue }

            // Verify there is genuinely darker play track above this bar (rejects lower key-deck stripes below the bar)
            let aStart = max(yMin, y - trackOffHi)
            let aEnd = max(aStart + 1, y - trackOffLo)
            var trackDarkSum = 0.0
            trackP20Vals.removeAll(keepingCapacity: true)
            for ay in aStart..<aEnd {
                trackDarkSum += rowDarkFrac[ay]
                trackP20Vals.append(rowP20[ay])
            }
            trackP20Vals.sort()
            let trackMedP20 = trackP20Vals[trackP20Vals.count / 2]
            let trackDarkFrac = trackDarkSum / Double(aEnd - aStart)
            // Must sit below a track whose median p20 is distinctly darker than the bar itself (unless momentary 4-lane flare)
            guard (p20 - trackMedP20) >= 22.0 || trackDarkFrac >= 0.30 else { continue }

            let fracY = Double(y) / Double(h)
            let positionBonus = (fracY >= 0.67 && fracY <= 0.78) ? 35.0 : 0.0
            let coverageBonus = (1.0 - rowDarkFrac[y]) * 45.0

            // Penalize lower key-deck stripes when a much brighter judgment bar already appeared above them in
            // `y - 8%..y - 2%` WITH NO dark note track between them. If a genuine dark note track separates an
            // upper floating overlay (such as a song-start key-guide box at ~62%) from the lower bar (~70%),
            // do NOT penalize the lower bar!
            let priorBarLo = max(scanStart, y - Int(Double(h) * 0.08))
            let priorBarHi = max(priorBarLo, y - max(4, Int(Double(h) * 0.018)))
            var priorPeakY: Int?
            var priorPeakP20 = 0.0
            for py in priorBarLo..<priorBarHi where rowP20[py] > priorPeakP20 {
                priorPeakP20 = rowP20[py]
                priorPeakY = py
            }
            var separatedByDarkTrack = false
            if let py = priorPeakY, (y - py) >= max(8, Int(Double(h) * 0.025)) {
                let gapLo = py + max(3, Int(Double(h) * 0.012))
                let gapHi = y - max(3, Int(Double(h) * 0.012))
                if gapHi > gapLo {
                    var darkGapRows = 0
                    for gy in gapLo..<gapHi {
                        if rowDarkFrac[gy] >= 0.40 || rowP20[gy] <= 24.0 {
                            darkGapRows += 1
                        }
                    }
                    separatedByDarkTrack = Double(darkGapRows) / Double(gapHi - gapLo) >= 0.35
                }
            }
            let shadowPenalty = (!separatedByDarkTrack && priorPeakP20 > p20 * 1.15)
                ? (priorPeakP20 - p20) * 1.5
                : 0.0

            let score = p20 * 1.35 + belowDrop * 1.45 + max(0.0, p20 - trackMedP20) * 0.55 + coverageBonus + positionBonus - shadowPenalty
            rawCandidates.append(RowBandCandidate(y: y, score: score, p20: p20, belowDrop: belowDrop, trackP20: trackMedP20))
        }

        // Non-maximum suppression into distinct vertical horizontal-band peaks (separated by >= 3.5% height)
        let nmsRadius = max(12, Int(Double(h) * 0.035))
        let sortedCandidates = rawCandidates.sorted { $0.score > $1.score }
        var distinctPeaks: [RowBandCandidate] = []
        for cand in sortedCandidates {
            if distinctPeaks.allSatisfy({ abs($0.y - cand.y) > nmsRadius }) {
                distinctPeaks.append(cand)
            }
        }

        // Reject ambiguous frames where two distinct strong full-width horizontal bands compete across a dark
        // note track (e.g. song-start key-guide box at ~62% competing with the actual judgment bar at ~70%).
        // This avoids hardcoding any skin-specific Y height or color while preventing key-guide false locks!
        // A broad key-deck panel can also end in a strong edge. Only a thin
        // stripe can challenge the winning band on edge strength alone.
        func bandThickness(at y: Int, threshold: Double) -> Int {
            var start = y
            var end = y
            while start > yMin && rowP20[start - 1] >= threshold { start -= 1 }
            while end + 1 < yMax && rowP20[end + 1] >= threshold { end += 1 }
            return end - start + 1
        }
        func isThinBand(_ candidate: RowBandCandidate) -> Bool {
            bandThickness(at: candidate.y, threshold: candidate.bandThreshold) <= nmsRadius
        }
        var lowerThinBandYs: [Double] = distinctPeaks.compactMap { cand in
            let frac = Double(cand.y) / Double(h)
            guard frac >= 0.665, isThinBand(cand) else { return nil }
            return frac
        }

        var bestPeak = distinctPeaks.first
        if let top1 = distinctPeaks.first {
            let topIsUpperZone = Double(top1.y) / Double(h) < 0.67
            // An isolated guide can sit in the middle of an unbroken lane. Require a
            // visible transition to the key deck for a candidate above the usual band.
            let deckP20 = top1.p20 - top1.belowDrop
            if topIsUpperZone && abs(deckP20 - top1.trackP20) < 10 {
                bestPeak = nil
            }
            for rival in distinctPeaks.dropFirst() {
                let minSep = max(18, Int(Double(h) * 0.04))
                guard abs(top1.y - rival.y) >= minSep else { continue }
                // A very bright overlay above the usual band (`< 67%`) can dwarf even a dim real judgment bar
                // (e.g. lum 48..53 over a lum 32 deck -> belowDrop 16..21). When `top1` is in the upper guide zone,
                // ANY valid thin lower bar candidate (`belowDrop >= 10`, already verified in `rawCandidates`) must
                // participate in the ambiguity test; when `top1` is already in the normal `>= 67%` bar zone, keep
                // the stricter `belowDrop >= 22` threshold so faint key-deck stripes below a real bar never interfere.
                let lowerMinDrop: Double = topIsUpperZone ? minimumBarDrop : 22.0
                let strongLowerEdge = rival.y > top1.y && rival.belowDrop >= lowerMinDrop && isThinBand(rival)
                guard strongLowerEdge || rival.score >= top1.score * 0.60 else { continue }
                let upperY = min(top1.y, rival.y)
                let lowerY = max(top1.y, rival.y)
                let gapLo = upperY + max(4, Int(Double(h) * 0.014))
                let gapHi = lowerY - max(4, Int(Double(h) * 0.014))
                guard gapHi > gapLo else { continue }
                // For an upper-zone candidate challenged by a dimmer thin lower bar, require a distinct darker
                // valley (>= 12 lum below the dimmer band) rather than 22 lum so dim bars (lum 48..53) over
                // mid-dark BGA gaps (lum 22..30) still register as two distinct separated bands.
                let valleyMargin: Double = (topIsUpperZone && strongLowerEdge) ? 12.0 : 22.0
                let gapCeiling = max(24.0, min(top1.p20, rival.p20) - valleyMargin)
                var darkGapRows = 0
                for gy in gapLo..<gapHi {
                    if rowDarkFrac[gy] >= 0.40 || rowP20[gy] <= gapCeiling {
                        darkGapRows += 1
                    }
                }
                let hasDarkTrackBetween = Double(darkGapRows) / Double(gapHi - gapLo) >= 0.35
                if hasDarkTrackBetween {
                    bestPeak = nil
                    break
                }
            }
        }

        if let bestPeak {
            // Refine to the geometric vertical center of the contiguous bright judgment-bar band around `peakY`
            let peakY = bestPeak.y
            let bandThresh = bestPeak.bandThreshold
            let maxHalfBand = max(3, Int(Double(h) * 0.018))
            var topY = peakY
            while topY > scanStart && (peakY - topY) < maxHalfBand && rowP20[topY - 1] >= bandThresh && rowDarkFrac[topY - 1] <= 0.18 {
                topY -= 1
            }
            var botY = peakY
            while botY < scanEnd && (botY - peakY) < maxHalfBand && rowP20[botY + 1] >= bandThresh && rowDarkFrac[botY + 1] <= 0.18 {
                botY += 1
            }
            let centerY = (Double(topY + botY) * 0.5) / Double(h)
            // Only an upper winner can be a guide. A faint lower stripe is evidence
            // for the three-frame veto only, never a candidate for the actual Y.
            if centerY < 0.67 {
                let firstRow = Int(ceil(max(0.665, centerY + 0.04) * Double(h)))
                let gap = max(4, Int(Double(h) * 0.014))
                for y in stride(from: firstRow, through: scanEnd, by: 1) {
                    let p20 = rowP20[y]
                    guard p20 >= 36, rowDarkFrac[y] <= 0.18,
                          p20 - rowP20[y - 1] >= 12, p20 - rowP20[y - gap] >= 12 else { continue }
                    let drop = brightnessDropBelow(y)
                    guard drop >= minimumBarDrop * 0.5,
                          drop < minimumBarDrop || rowMean[y] < minimumBarMean else { continue }
                    let cutoff = RowBandCandidate.bandThreshold(p20: p20, belowDrop: drop)
                    let thickness = bandThickness(at: y, threshold: cutoff)
                    guard (2...nmsRadius).contains(thickness) else { continue }
                    lowerThinBandYs.append(Double(y) / Double(h))
                }
            }
            return DetailedGearGeometry(left: horiz.left, right: horiz.right, judgmentLineY: centerY, lowerThinBandYs: lowerThinBandYs)
        }
        return DetailedGearGeometry(left: horiz.left, right: horiz.right, judgmentLineY: nil, lowerThinBandYs: lowerThinBandYs)
    }

    /// Multi-frame consensus gear & judgment-line auto-detection: runs single-frame detection across a short
    /// burst of frames and computes separate X (left/right) and Y (judgment-line) consensus clusters.
    /// Keep the three-frame minimum even if some of the requested snapshots failed.
    public static func autoDetectConsensusGearGeometry(
        from images: [CGImage]
    ) -> (left: Double, right: Double, judgmentLineY: Double?, agreedFrames: Int, judgmentLineAgreedFrames: Int)? {
        guard !images.isEmpty else { return nil }
        var samples: [DetailedGearGeometry] = []
        samples.reserveCapacity(images.count)
        for img in images {
            if let g = detectGearGeometryDetailed(from: img) {
                samples.append(g)
            }
        }
        guard !samples.isEmpty else { return nil }
        // Find the largest mutually-consistent horizontal gear cluster (left & right within ±2.5% of anchor)
        var bestCluster: [DetailedGearGeometry] = []
        for anchor in samples {
            let cluster = samples.filter {
                abs($0.left - anchor.left) <= 0.025 && abs($0.right - anchor.right) <= 0.025
            }
            if cluster.count > bestCluster.count {
                bestCluster = cluster
            } else if cluster.count == bestCluster.count {
                // Tie-break toward wider (full-lane) cluster rather than a truncated 3-lane span
                let curW = cluster.map { $0.right - $0.left }.reduce(0, +) / Double(max(1, cluster.count))
                let bestW = bestCluster.map { $0.right - $0.left }.reduce(0, +) / Double(max(1, bestCluster.count))
                if curW > bestW { bestCluster = cluster }
            }
        }
        guard !bestCluster.isEmpty else { return nil }
        let sortedL = bestCluster.map(\.left).sorted()
        let sortedR = bestCluster.map(\.right).sorted()
        let medL = sortedL[sortedL.count / 2]
        let medR = sortedR[sortedR.count / 2]

        let validJ = bestCluster.compactMap(\.judgmentLineY).sorted()
        let requiredYAgreement = 3
        let (medJ, yAgreed): (Double?, Int) = {
            guard !validJ.isEmpty else { return (nil, 0) }
            var bestJCluster: [Double] = []
            for a in validJ {
                let c = validJ.filter { abs($0 - a) <= 0.015 }
                if c.count > bestJCluster.count {
                    bestJCluster = c
                }
            }
            guard !bestJCluster.isEmpty else { return (nil, 0) }
            let winMed = bestJCluster[bestJCluster.count / 2]
            // Measure largest competing disjoint Y cluster outside ±1.5% of winning median to reject ties (e.g. 2:2)
            let outside = validJ.filter { abs($0 - winMed) > 0.015 }
            var rivalCount = 0
            for a in outside {
                let cCount = outside.filter { abs($0 - a) <= 0.015 }.count
                if cCount > rivalCount { rivalCount = cCount }
            }
            guard bestJCluster.count >= requiredYAgreement && bestJCluster.count > rivalCount else {
                return (nil, bestJCluster.count)
            }
            // Multi-frame repeated lower thin-band safeguard: if the winning consensus sits above the normal
            // judgment-bar band (`< 67%`) while a consistent thin lower band repeats across `>= 3` frames at least
            // 4% below it, defer Y rather than auto-confirming a persistent song-start key-guide overlay!
            if winMed < 0.67 {
                let lowerPerFrame = bestCluster.map { sample in
                    sample.lowerThinBandYs.filter { $0 >= winMed + 0.04 }
                }
                let allLowerYs = lowerPerFrame.flatMap { $0 }
                for anchorY in allLowerYs {
                    let agreeingFrames = lowerPerFrame.filter { frameYs in
                        frameYs.contains { abs($0 - anchorY) <= 0.015 }
                    }.count
                    if agreeingFrames >= requiredYAgreement {
                        return (nil, 0)
                    }
                }
            }
            return (winMed, bestJCluster.count)
        }()
        return (medL, medR, medJ, bestCluster.count, yAgreed)
    }

    /// Captures a short multi-frame burst (~0.40s, 5 frames) of the live DJMAX window for consensus auto-detection,
    /// returning the first snapshot alongside the multi-frame consensus geometry.
    public static func captureMultiFrameConsensusSnapshot(
        frameCount: Int = 5
    ) async throws -> (
        snapshot: CapturedGameSnapshot,
        consensus: (left: Double, right: Double, judgmentLineY: Double?, agreedFrames: Int, judgmentLineAgreedFrames: Int)?
    ) {
        let count = max(1, min(7, frameCount))
        let first = try await captureGameSnapshot()
        var images: [CGImage] = [first.image]
        if count > 1 {
            for _ in 1..<count {
                try await Task.sleep(for: .milliseconds(100))
                // A missing frame can be skipped. A different source invalidates
                // the burst, even if three earlier samples already agreed.
                guard let next = try? await captureGameSnapshot() else { continue }
                guard next.hasSameSource(as: first) else {
                    throw LiveSyncError.captureFailed("감지 중 게임 창이나 모니터가 바뀌었습니다. 창을 고정하고 다시 감지해 주세요.")
                }
                images.append(next.image)
            }
        }
        try Task.checkCancellation()
        let consensus = autoDetectConsensusGearGeometry(from: images)
        return (first, consensus)
    }

    // MARK: - Live Measurement State

    /// Guards video/vision/session state on `videoQueue`, `visionQueue`, and telemetry timer.
    /// Never acquired while holding `keyLock` (zero lock nesting = zero deadlock or priority inversion).
    private let stateLock = NSLock()
    /// Dedicated fast lock exclusively for the `.userInteractive` `CGEventTap` thread and focus state,
    /// isolating key-press timestamp recording from `videoQueue` pixel scanning.
    private let keyLock = NSLock()
    private let videoQueue = DispatchQueue(label: "org.djmaxmac.sync.video", qos: .userInitiated)
    private let visionQueue = DispatchQueue(label: "org.djmaxmac.sync.vision", qos: .utility)

    private var stream: SCStream?
    // The thread owns its context until its own run loop has returned. A
    // timed-out stop cannot free a refcon still in use by Core Graphics.
    final class TapContext: @unchecked Sendable {
        weak var owner: LiveSyncCalibrator?
        let generation: UInt64
        init(owner: LiveSyncCalibrator, generation: UInt64) {
            self.owner = owner
            self.generation = generation
        }
    }
    private var eventTap: CFMachPort?
    private var eventTapRunLoopSource: CFRunLoopSource?
    private var eventTapThread: Thread?
    private var eventTapRunLoop: CFRunLoop?
    private var eventTapStoppedSem: DispatchSemaphore?
    private var eventTapGeneration: UInt64 = 0

    private var tracker: LaneNoteTracker?
    private var layout: GearLayoutConfig = GearLayoutConfig()
    private var targetPID: pid_t = 0
    private var isGameFocused = true
    private var isKeySessionActive = false
    private var focusCenter: NotificationCenter?
    private var focusObserver: NSObjectProtocol?
    private var focusObserverGeneration: UInt64 = 0
    private var keyCodeToLane: [UInt16: Int] = [:]
    private var openDownKeyCodes: Set<UInt16> = []
    private var recordedKeyDownCount = 0

    // Telemetry only. No extra key events are retained and the timestamps used
    // for note matching are untouched. A key after a pause starts a new run.
    struct ActiveKeyRun {
        static let activityWindowSec = 0.50
        private(set) var latestSec = -Double.infinity
        private var beganSec = -Double.infinity

        mutating func record(_ time: Double) {
            guard time > latestSec else { return }
            if time - latestSec > Self.activityWindowSec { beganSec = time }
            latestSec = time
        }

        func spansStall(from previousFrame: Double, to currentFrame: Double) -> Bool {
            // A key event can already be newer than a delayed capture callback.
            // Require a continuous run reaching both sides of the missing interval.
            currentFrame - previousFrame >= SyncCaptureQualityThresholds.severeStallGapMs / 1000
                && latestSec > previousFrame && latestSec >= currentFrame - Self.activityWindowSec
                && beganSec <= previousFrame + Self.activityWindowSec
        }
    }
    private var keyRun = ActiveKeyRun()

    private var sessionGeneration: UInt64 = 0
    private var isRunningSession = false
    private var enableVisionOCR = true
    private var sessionStartHostSec: Double = 0
    private var framesProcessed = 0
    private var firstFramePtsSec: Double?
    private var lastFramePtsSec: Double?
    // Active-gameplay-only O(1) frame-gap histogram (1ms buckets for 0..<500ms, zero per-frame allocation/sorting)
    private var prevFramePtsForGap: Double?
    private var prevFrameWasActivePlay = false
    private var activePlayIntervalCount = 0
    private var activePlayDurationSec: Double = 0
    private var activePlayMaxGapMs: Double = 0
    private var activePlayLongGapCount = 0
    private var activePlaySevereStallCount = 0
    private var activePlayMaxSevereStallMs: Double = 0
    private var activePlayGapHistogram = [Int](repeating: 0, count: 500)
    private var lastCapturedHeight: Int = 720
    private var lastWindowSize: (width: Int, height: Int)?
    private var initialContentWidth: Int = 0
    private var initialContentHeight: Int = 0
    private var initialBufferWidth: Int = 0
    private var initialBufferHeight: Int = 0
    private var lastScrollSpeed: Double?
    private var lastVisionScanSec: Double = 0
    private var lastVisionLabelSec: Double = -10
    private var lastArrivalActivitySec: Double = -10
    private var lastVisionSawFast = false
    private var lastVisionSawSlow = false
    private var isVisionBusy = false
    private var activeGameplayVisionRequest: VNRecognizeTextRequest?
    private var activeWarmupWaiterCancel: (@Sendable () -> Void)?
    private var observedFastCount = 0
    private var observedSlowCount = 0

    /// Process-wide Vision OCR warmup readiness (shared across sheet reopenings).
    public static var isVisionOCRWarmedUp: Bool {
        VisionOCRWarmupCoordinator.shared.isWarmedUp
    }

    private var arrivals: [NoteArrivalEvent] = []
    private var keyEvents: [LaneKeyPressEvent] = []
    private var gameLabels: [GameJudgmentLabelEvent] = []
    private var telemetryTimer: DispatchSourceTimer?
    private var onTelemetry: (@Sendable (LiveSyncTelemetry) -> Void)?
    private var onStreamError: (@Sendable (String) -> Void)?

    /// Window size `(width, height)` observed when live capture started.
    public var capturedWindowSize: (width: Int, height: Int)? {
        stateLock.withLock { lastWindowSize }
    }

    /// Monotonic session generation identifier used to guard against stale async cancel/stop calls.
    public var currentSessionGeneration: UInt64 {
        stateLock.withLock { sessionGeneration }
    }

    deinit {
        telemetryTimer?.cancel()
        if let focusObserver { focusCenter?.removeObserver(focusObserver) }
        stopKeyEventTap()
    }

    private func isGenerationCurrent(_ gen: UInt64) -> Bool {
        stateLock.withLock { self.sessionGeneration == gen }
    }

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
        visionWarmupTimeoutSeconds: Double = 15.0,
        onPreparationPhaseChanged: (@Sendable (String) -> Void)? = nil,
        onGameWindowContext: (@MainActor @Sendable (_ displayName: String?, _ displayRefreshHz: Int?, _ displayUID: String?, _ windowAspect: Double) throws -> Void)? = nil,
        onStreamError: (@Sendable (String) -> Void)? = nil,
        onTelemetry: @escaping @Sendable (LiveSyncTelemetry) -> Void
    ) async throws {
        guard layout.isValid else {
            throw LiveSyncError.invalidGearLayout("중복된 레인 키가 있거나 기어 영역 범위를 벗어났습니다.")
        }
        guard Self.hasScreenRecordingPermission() else {
            _ = Self.requestScreenRecordingPermission()
            throw LiveSyncError.screenRecordingPermissionDenied
        }
        guard Self.hasInputMonitoringPermission() else {
            _ = Self.requestInputMonitoringPermission()
            throw LiveSyncError.inputMonitoringPermissionDenied
        }

        // Clean up any prior session, claim a fresh generation token, AND clear prior buffers immediately
        // BEFORE awaiting Vision warmup or `findDJMAXWindow()` so a fast Start->Stop tap can NEVER analyze stale arrays!
        await cancel()
        keyLock.withLock {
            self.openDownKeyCodes.removeAll()
            self.keyEvents.removeAll()
            self.recordedKeyDownCount = 0
            self.keyRun = ActiveKeyRun()
            self.isKeySessionActive = false
        }
        let myGen: UInt64 = stateLock.withLock {
            self.sessionGeneration &+= 1
            self.arrivals.removeAll()
            self.gameLabels.removeAll()
            self.tracker = nil
            self.observedFastCount = 0
            self.observedSlowCount = 0
            self.framesProcessed = 0
            self.firstFramePtsSec = nil
            self.lastFramePtsSec = nil
            self.prevFramePtsForGap = nil
            self.prevFrameWasActivePlay = false
            self.activePlayIntervalCount = 0
            self.activePlayDurationSec = 0
            self.activePlayMaxGapMs = 0
            self.activePlayLongGapCount = 0
            self.activePlaySevereStallCount = 0
            self.activePlayMaxSevereStallMs = 0
            self.activePlayGapHistogram = [Int](repeating: 0, count: 500)
            return self.sessionGeneration
        }

        // Step 1 ONLY: pre-warm Vision OCR via process-wide single-flight before starting capture so the
        // first note of the song never absorbs Vision's cold-start initialization latency.
        if enableVisionOCR && !VisionOCRWarmupCoordinator.shared.isWarmedUp {
            onPreparationPhaseChanged?("1단계 OCR 엔진 초기화 중... (최초 1회, 준비 취소 가능)")
            let warmupOutcome = await VisionOCRWarmupCoordinator.shared.warmupIfNeeded(
                timeoutSeconds: visionWarmupTimeoutSeconds,
                registerCancelHook: { [weak self] cancelWaiter in
                    guard let self else {
                        cancelWaiter()
                        return
                    }
                    let alreadyStale: Bool = self.stateLock.withLock {
                        if self.sessionGeneration != myGen { return true }
                        self.activeWarmupWaiterCancel = cancelWaiter
                        return false
                    }
                    if alreadyStale {
                        cancelWaiter()
                    }
                }
            )
            stateLock.withLock {
                if self.sessionGeneration == myGen {
                    self.activeWarmupWaiterCancel = nil
                }
            }
            guard isGenerationCurrent(myGen) else { return }
            switch warmupOutcome {
            case .ready:
                break
            case .cancelled:
                return
            case .timedOut:
                throw LiveSyncError.visionWarmupTimedOut
            case .failed(let detail):
                throw LiveSyncError.visionWarmupFailed(detail)
            }
        }

        onPreparationPhaseChanged?("DJMAX 게임 창과 캡처 스트림을 준비 중...")
        let window = try await Self.findDJMAXWindow()
        guard isGenerationCurrent(myGen) else { return }
        let ownerPID = window.owningApplication?.processID ?? 0
        let windowAspect = Double(window.frame.width) / max(1.0, Double(window.frame.height))
        let hostDisplay = await MainActor.run {
            HardwareDetector.displayInfo(forWindowFrameCG: window.frame)
        }
        guard isGenerationCurrent(myGen) else { return }
        // Validate the actual game screen before attaching input or starting a
        // tracker with geometry captured on a different monitor.
        try await onGameWindowContext?(hostDisplay?.name, hostDisplay?.maxRefreshHz, hostDisplay?.uid, windowAspect)
        guard isGenerationCurrent(myGen) else { return }

        let keyMap = layout.effectiveKeyCodeToLaneMap

        keyLock.withLock {
            self.eventTapGeneration = myGen
            self.targetPID = ownerPID
            self.keyCodeToLane = keyMap
            self.openDownKeyCodes.removeAll()
            self.keyEvents.removeAll()
            self.recordedKeyDownCount = 0
            self.keyRun = ActiveKeyRun()
            self.isGameFocused = true
            self.isKeySessionActive = true
        }

        stateLock.withLock {
            self.layout = layout
            self.tracker = LaneNoteTracker(layout: layout)
            self.arrivals.removeAll()
            self.gameLabels.removeAll()
            self.observedFastCount = 0
            self.observedSlowCount = 0
            self.framesProcessed = 0
            self.firstFramePtsSec = nil
            self.lastFramePtsSec = nil
            self.lastWindowSize = (width: Int(window.frame.width), height: Int(window.frame.height))
            self.initialContentWidth = 0
            self.initialContentHeight = 0
            self.initialBufferWidth = 0
            self.initialBufferHeight = 0
            self.lastScrollSpeed = nil
            self.lastVisionScanSec = 0
            self.lastVisionLabelSec = -10
            self.lastArrivalActivitySec = -10
            self.lastVisionSawFast = false
            self.lastVisionSawSlow = false
            self.isVisionBusy = false
            self.sessionStartHostSec = Self.currentHostTimeSec()
            self.enableVisionOCR = enableVisionOCR
            self.isRunningSession = true
            self.onTelemetry = onTelemetry
            self.onStreamError = onStreamError
        }

        // Register focus observer BEFORE sampling frontmost app to eliminate TOCTOU focus race
        await startFocusObserver(targetPID: ownerPID, generation: myGen)
        guard isGenerationCurrent(myGen) else {
            return
        }

        // 1. Start CGEventTap on dedicated background thread so key timestamps stay sub-millisecond accurate
        do {
            try startKeyEventTap(generation: myGen)
            guard isGenerationCurrent(myGen) else { return }
        } catch {
            if isGenerationCurrent(myGen) {
                await stopFocusObserver(expectedGeneration: myGen)
                keyLock.withLock {
                    if self.eventTapGeneration == myGen { self.isKeySessionActive = false }
                }
                stateLock.withLock {
                    if self.sessionGeneration == myGen {
                        self.isRunningSession = false
                        self.onTelemetry = nil
                        self.onStreamError = nil
                    }
                }
            }
            throw error
        }

        // 2. Start ScreenCaptureKit stream at 120fps, capped at 720p height with exact aspect preservation
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let cfg = SCStreamConfiguration()
        cfg.showsCursor = false
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 120)
        cfg.queueDepth = 2
        let dims = Self.captureDimensions(
            windowWidth: Double(window.frame.width),
            windowHeight: Double(window.frame.height),
            maxHeight: 720
        )
        cfg.width = dims.width
        cfg.height = dims.height
        stateLock.withLock {
            if self.sessionGeneration == myGen {
                self.lastCapturedHeight = dims.height
            }
        }

        let scStream = SCStream(filter: filter, configuration: cfg, delegate: self)
        do {
            try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
            try await scStream.startCapture()
        } catch {
            if isGenerationCurrent(myGen) {
                stopKeyEventTap(expectedGeneration: myGen)
                await stopFocusObserver(expectedGeneration: myGen)
                keyLock.withLock {
                    if self.eventTapGeneration == myGen { self.isKeySessionActive = false }
                }
                stateLock.withLock {
                    if self.sessionGeneration == myGen {
                        self.isRunningSession = false
                        self.onTelemetry = nil
                        self.onStreamError = nil
                    }
                }
            }
            throw LiveSyncError.captureFailed(error.localizedDescription)
        }

        let committed: Bool = stateLock.withLock {
            guard self.sessionGeneration == myGen else { return false }
            self.stream = scStream
            startTelemetryTimerLocked(forGeneration: myGen)
            return true
        }
        guard committed else {
            // Only tear down our own stale stream & tap (never touch a newer session's tap/focus!)
            stopKeyEventTap(expectedGeneration: myGen)
            try? await scStream.stopCapture()
            return
        }
    }

    /// Immediately cancels any in-flight or active capture session without running analysis.
    /// If `expectedGeneration` is provided, only cancels when that exact session generation is still active.
    public func cancel(expectedGeneration: UInt64? = nil) async {
        let cancelResult: (shouldCancel: Bool, stream: SCStream?, timer: DispatchSourceTimer?, visionReq: VNRecognizeTextRequest?, warmupCancel: (@Sendable () -> Void)?) = stateLock.withLock {
            if let expected = expectedGeneration, self.sessionGeneration != expected {
                return (false, nil, nil, nil, nil)
            }
            self.sessionGeneration &+= 1
            self.isRunningSession = false
            self.onTelemetry = nil
            self.onStreamError = nil
            let s = self.stream
            self.stream = nil
            let t = self.telemetryTimer
            self.telemetryTimer = nil
            let vReq = self.activeGameplayVisionRequest
            self.activeGameplayVisionRequest = nil
            let wCancel = self.activeWarmupWaiterCancel
            self.activeWarmupWaiterCancel = nil
            return (true, s, t, vReq, wCancel)
        }
        guard cancelResult.shouldCancel else { return }
        cancelResult.warmupCancel?()
        cancelResult.visionReq?.cancel()
        cancelResult.timer?.cancel()
        keyLock.withLock {
            if expectedGeneration == nil || self.eventTapGeneration == expectedGeneration {
                self.isKeySessionActive = false
            }
        }
        stopKeyEventTap(expectedGeneration: expectedGeneration)
        await stopFocusObserver(expectedGeneration: expectedGeneration)
        if let activeStream = cancelResult.stream {
            try? await activeStream.stopCapture()
        }
    }

    /// Stops live capture cleanly and returns the full precision `SyncAnalysisReport`.
    /// If `expectedGeneration` is provided and no longer matches the active session, returns an empty report
    /// without disturbing the newly started capture session!
    public func stopAndAnalyze(
        mode: SyncSessionMode = .autoCenter,
        currentInGameTiming: Int,
        fallbackZeroBiasAtTimingZeroMs: Double? = nil,
        baselineCIHalfWidthMs: Double? = nil,
        baselineWasManualLock: Bool = false,
        baselineIsUnverifiedLegacy: Bool = false,
        baselineEnvMismatch: Bool = false,
        expectedGeneration: UInt64? = nil
    ) async -> SyncAnalysisReport {
        let stopResult: (shouldProceed: Bool, stream: SCStream?, timer: DispatchSourceTimer?, visionReq: VNRecognizeTextRequest?, warmupCancel: (@Sendable () -> Void)?) = stateLock.withLock {
            if let expected = expectedGeneration, self.sessionGeneration != expected {
                return (false, nil, nil, nil, nil)
            }
            self.sessionGeneration &+= 1
            self.isRunningSession = false
            self.onTelemetry = nil
            self.onStreamError = nil
            let s = self.stream
            self.stream = nil
            let t = self.telemetryTimer
            self.telemetryTimer = nil
            let vReq = self.activeGameplayVisionRequest
            self.activeGameplayVisionRequest = nil
            let wCancel = self.activeWarmupWaiterCancel
            self.activeWarmupWaiterCancel = nil
            return (true, s, t, vReq, wCancel)
        }
        guard stopResult.shouldProceed else {
            return SyncEstimator.analyze(
                arrivals: [],
                keyEvents: [],
                mode: mode,
                currentInGameTiming: currentInGameTiming,
                fallbackZeroBiasAtTimingZeroMs: fallbackZeroBiasAtTimingZeroMs
            )
        }
        stopResult.warmupCancel?()
        stopResult.visionReq?.cancel()
        stopResult.timer?.cancel()
        let activeStream = stopResult.stream
        keyLock.withLock {
            if expectedGeneration == nil || self.eventTapGeneration == expectedGeneration {
                self.isKeySessionActive = false
            }
        }
        stopKeyEventTap(expectedGeneration: expectedGeneration)
        await stopFocusObserver(expectedGeneration: expectedGeneration)

        if let activeStream {
            try? await activeStream.stopCapture()
        }

        // Snapshot collected events using separate non-nested locks
        let finalKeys: [LaneKeyPressEvent] = keyLock.withLock { self.keyEvents }
        let (finalArrivals, finalLabels, laneCount, judgmentWindow, avgFPS, gapStats): ([NoteArrivalEvent], [GameJudgmentLabelEvent], Int, SyncJudgmentWindow, Double?, SyncCaptureGapStats) = stateLock.withLock {
            if let tr = self.tracker {
                let h = Double(self.lastCapturedHeight)
                let judgeY = self.layout.judgmentLineY * h
                let gearSpan = max(40.0, (self.layout.judgmentLineY - self.layout.gearTop) * h)
                self.arrivals.append(contentsOf: tr.flushRemaining(judgeYPx: judgeY, gearSpan: gearSpan))
            }
            let fps: Double? = {
                guard self.framesProcessed >= 10,
                      let t0 = self.firstFramePtsSec,
                      let t1 = self.lastFramePtsSec,
                      (t1 - t0) >= 0.5 else { return nil }
                return Double(self.framesProcessed - 1) / (t1 - t0)
            }()
            let activeFPS: Double? = {
                guard self.activePlayIntervalCount >= SyncCaptureQualityThresholds.minActivePlayFPSSamples,
                      self.activePlayDurationSec >= 0.25 else { return nil }
                return Double(self.activePlayIntervalCount) / self.activePlayDurationSec
            }()
            let p99Ms: Double = {
                guard self.activePlayIntervalCount > 0 else { return 0.0 }
                let targetRank = max(1, Int(ceil(Double(self.activePlayIntervalCount) * 0.99)))
                var cumulative = 0
                for bin in 0..<self.activePlayGapHistogram.count {
                    cumulative += self.activePlayGapHistogram[bin]
                    if cumulative >= targetRank {
                        return min(self.activePlayMaxGapMs, Double(bin) + 0.5)
                    }
                }
                return self.activePlayMaxGapMs
            }()
            let stats = SyncCaptureGapStats(
                activePlayFrameIntervals: self.activePlayIntervalCount,
                activePlayAverageFPS: activeFPS,
                activePlayMaxFrameGapMs: self.activePlayMaxGapMs,
                activePlayP99FrameGapMs: p99Ms,
                activePlayLongGapCount: self.activePlayLongGapCount,
                activePlaySevereStallCount: self.activePlaySevereStallCount,
                activePlayMaxSevereStallMs: self.activePlayMaxSevereStallMs
            )
            return (self.arrivals, self.gameLabels, self.layout.buttonMode.laneCount, self.layout.activeJudgmentWindow, fps, stats)
        }

        return SyncEstimator.analyze(
            arrivals: finalArrivals,
            keyEvents: finalKeys,
            gameLabels: finalLabels,
            mode: mode,
            judgmentWindow: judgmentWindow,
            currentInGameTiming: currentInGameTiming,
            fallbackZeroBiasAtTimingZeroMs: fallbackZeroBiasAtTimingZeroMs,
            expectedLaneCount: laneCount,
            captureAverageFPS: avgFPS,
            captureGapStats: gapStats,
            baselineCIHalfWidthMs: baselineCIHalfWidthMs,
            baselineWasManualLock: baselineWasManualLock,
            baselineIsUnverifiedLegacy: baselineIsUnverifiedLegacy,
            baselineEnvMismatch: baselineEnvMismatch
        )
    }

    @MainActor
    private func startFocusObserver(targetPID: pid_t, generation: UInt64) {
        guard isGenerationCurrent(generation) else { return }
        stopFocusObserver()
        focusObserverGeneration = generation
        if targetPID > 0 {
            focusCenter = NSWorkspace.shared.notificationCenter
            focusObserver = focusCenter?.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let self,
                      self.isGenerationCurrent(generation),
                      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                    return
                }
                let focused = (app.processIdentifier == targetPID)
                self.keyLock.withLock {
                    self.isGameFocused = focused
                }
                if !focused {
                    self.stateLock.withLock {
                        guard self.sessionGeneration == generation else { return }
                        self.prevFrameWasActivePlay = false
                        self.prevFramePtsForGap = nil
                    }
                }
            }
        }
        // Sample frontmost application AFTER registering observer so no activation notification can be missed
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        let initialFocused = (targetPID == 0 || frontPID == targetPID)
        keyLock.withLock {
            self.isGameFocused = initialFocused
        }
    }

    @MainActor
    private func stopFocusObserver(expectedGeneration: UInt64? = nil) {
        if let expected = expectedGeneration, focusObserverGeneration != expected {
            return
        }
        if let obs = focusObserver {
            focusCenter?.removeObserver(obs)
            focusCenter = nil
            focusObserver = nil
        }
    }

    // MARK: - Telemetry Timer

    // Publish the stream and its running timer together under stateLock. A cancelled start
    // must never stop a newer session's timer or release a suspended dispatch source.
    private func startTelemetryTimerLocked(forGeneration gen: UInt64) {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let keyCount = self.keyLock.withLock { self.recordedKeyDownCount }
            let result: (LiveSyncTelemetry, (@Sendable (LiveSyncTelemetry) -> Void)?)? = self.stateLock.withLock {
                guard self.sessionGeneration == gen, self.isRunningSession else { return nil }
                let now = Self.currentHostTimeSec()
                let t = LiveSyncTelemetry(
                    isRunning: self.isRunningSession,
                    elapsedSec: max(0, now - self.sessionStartHostSec),
                    framesProcessed: self.framesProcessed,
                    detectedArrivals: self.arrivals.count,
                    recordedKeyPresses: keyCount,
                    observedFastLabels: self.observedFastCount,
                    observedSlowLabels: self.observedSlowCount,
                    currentScrollSpeedPxPerSec: self.lastScrollSpeed
                )
                return (t, self.onTelemetry)
            }
            if let (snapshot, cb) = result {
                cb?(snapshot)
            }
        }
        telemetryTimer = timer
        timer.resume()
    }

    // MARK: - CGEventTap Key Timestamp Capture

    private func startKeyEventTap(generation: UInt64) throws {
        guard isGenerationCurrent(generation) else { return }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)

        let context = TapContext(owner: self, generation: generation)
        let refcon = Unmanaged.passUnretained(context).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let context = Unmanaged<TapContext>.fromOpaque(userInfo).takeUnretainedValue()
                context.owner?.handleCGEvent(type: type, event: event, generation: context.generation)
                return Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ) else {
            throw LiveSyncError.inputMonitoringPermissionDenied
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        let startedSem = DispatchSemaphore(value: 0)
        let stoppedSem = DispatchSemaphore(value: 0)

        let accepted = keyLock.withLock {
            guard eventTap == nil, isKeySessionActive, eventTapGeneration == generation else { return false }
            self.eventTap = tap
            self.eventTapRunLoopSource = source
            self.eventTapStoppedSem = stoppedSem
            return true
        }
        guard accepted else {
            CFMachPortInvalidate(tap)
            return
        }

        let thread = Thread { [context] in
            defer { withExtendedLifetime(context) {}; stoppedSem.signal() }
            let (src, machTap): (CFRunLoopSource?, CFMachPort?) = {
                guard let owner = context.owner else { return (nil, nil) }
                return owner.keyLock.withLock {
                    guard owner.eventTapGeneration == generation else { return (nil, nil) }
                    return (owner.eventTapRunLoopSource, owner.eventTap)
                }
            }()
            guard let src, let machTap else {
                startedSem.signal()
                return
            }
            let rl = CFRunLoopGetCurrent()
            let stillActive: Bool = {
                guard let owner = context.owner else { return false }
                return owner.keyLock.withLock {
                    guard owner.eventTap === machTap, owner.eventTapGeneration == generation else { return false }
                    owner.eventTapRunLoop = rl
                    return true
                }
            }()
            guard stillActive else {
                startedSem.signal()
                return
            }
            CFRunLoopAddSource(rl, src, .commonModes)
            CGEvent.tapEnable(tap: machTap, enable: true)
            startedSem.signal()
            CFRunLoopRun()
            CFRunLoopRemoveSource(rl, src, .commonModes)
        }
        thread.qualityOfService = .userInteractive
        thread.name = "DJMAXSyncKeyTap"
        keyLock.withLock {
            if self.eventTap === tap {
                self.eventTapThread = thread
            }
        }
        thread.start()
        if startedSem.wait(timeout: .now() + 2.0) == .timedOut {
            stopKeyEventTap(expectedGeneration: generation)
            throw LiveSyncError.captureFailed("입력 감시 준비 시간이 초과됐습니다. 다시 시도해 주세요.")
        }
    }

    private func stopKeyEventTap(expectedGeneration: UInt64? = nil) {
        let (rl, tap, thread, stoppedSem): (CFRunLoop?, CFMachPort?, Thread?, DispatchSemaphore?) = keyLock.withLock {
            if let expected = expectedGeneration, self.eventTapGeneration != expected {
                return (nil, nil, nil, nil)
            }
            let state = (self.eventTapRunLoop, self.eventTap, self.eventTapThread, self.eventTapStoppedSem)
            self.eventTapRunLoop = nil
            self.eventTap = nil
            self.eventTapRunLoopSource = nil
            self.eventTapThread = nil
            self.eventTapStoppedSem = nil
            return state
        }

        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let rl {
            CFRunLoopStop(rl)
        }
        // Bound shutdown. The thread still retains its own context on timeout.
        if let stoppedSem, thread !== Thread.current {
            _ = stoppedSem.wait(timeout: .now() + 0.5)
        }
    }

    private func handleCGEvent(type: CGEventType, event: CGEvent, generation: UInt64) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let tap = keyLock.withLock { eventTapGeneration == generation ? eventTap : nil }
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return
        }

        // Ignore OS key-repeat events; only real physical press/release edges matter
        if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
            return
        }

        let rawKeyCode = event.getIntegerValueField(.keyboardEventKeycode)
        guard rawKeyCode >= 0 && rawKeyCode <= Int64(UInt16.max) else { return }
        let keyCode = UInt16(rawKeyCode)
        let isDown: Bool
        if type == .keyDown {
            isDown = true
        } else if type == .keyUp {
            isDown = false
        } else if type == .flagsChanged {
            if keyCode == 56 || keyCode == 60 {
                isDown = Self.shiftKeyIsDown(keyCode: keyCode, rawFlags: event.flags.rawValue)
            } else {
                return
            }
        } else {
            return
        }

        // CGEvent timestamp is in nanoseconds on the exact same mach_absolute_time clock as ScreenCaptureKit
        let tsSec = Double(event.timestamp) / 1_000_000_000.0

        keyLock.withLock {
            guard eventTapGeneration == generation, eventTap != nil, isKeySessionActive, let lane = keyCodeToLane[keyCode] else {
                return
            }
            if isDown {
                guard isGameFocused else { return }
                openDownKeyCodes.insert(keyCode)
                recordedKeyDownCount += 1
                keyRun.record(tsSec)
            } else {
                // Allow keyUp even right after focus leaves DJMAX so an already-pressed lane key
                // closes its physical hold interval cleanly without leaking unfocused typing from other apps.
                let wasHeld = openDownKeyCodes.remove(keyCode) != nil
                guard isGameFocused || wasHeld else { return }
            }
            keyEvents.append(LaneKeyPressEvent(lane: lane, timestampSec: tsSec, isDown: isDown, keyCode: keyCode))
        }
    }

    // MARK: - Throttled Vision FAST/SLOW Label Cross-Check (Neural Engine)

    private func maybeScheduleVisionLabelScan(pixelBuffer: CVPixelBuffer, timestampSec: Double, layout: GearLayoutConfig, generation: UInt64) {
        let lastKeyAct = keyLock.withLock { self.keyRun.latestSec }

        stateLock.lock()
        guard self.sessionGeneration == generation, enableVisionOCR else {
            stateLock.unlock()
            return
        }
        // Only run Vision OCR while actively playing on a verified gameplay frame with recent key press
        // so song-select menus, pause overlays, and result screens between songs never emit fake FAST/SLOW labels!
        let inGameplayFrame = tracker?.isLastFrameGameplay ?? true
        let hasRecentKey = (timestampSec - lastKeyAct) <= 1.2
        let lastGameplayAct = max(lastArrivalActivitySec, lastKeyAct)
        let isActivelyPlaying = inGameplayFrame && hasRecentKey && (timestampSec - lastGameplayAct) <= 1.2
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
            if self.sessionGeneration == generation {
                isVisionBusy = false
            }
            stateLock.unlock()
            return
        }

        visionQueue.async { [weak self] in
            guard let self, self.isGenerationCurrent(generation) else { return }
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.recognitionLanguages = ["en-US"]
            req.usesLanguageCorrection = false
            req.customWords = ["FAST", "SLOW"]
            req.minimumTextHeight = 0.012
            // Drop queued requests immediately if the session already ended before Vision starts,
            // and register the live request so `cancel()` / `stopAndAnalyze()` can cancel an in-flight scan!
            let canProceed: Bool = self.stateLock.withLock {
                guard self.sessionGeneration == generation, self.isRunningSession else { return false }
                self.activeGameplayVisionRequest = req
                return true
            }
            guard canProceed else { return }
            defer {
                self.stateLock.withLock {
                    guard self.sessionGeneration == generation, self.activeGameplayVisionRequest === req else { return }
                    self.isVisionBusy = false
                    self.activeGameplayVisionRequest = nil
                }
            }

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
            let latestKeyAct = self.keyLock.withLock { self.keyRun.latestSec }
            self.stateLock.lock()
            guard self.sessionGeneration == generation, self.isRunningSession else {
                self.stateLock.unlock()
                return
            }
            let prevFast = self.lastVisionSawFast
            let prevSlow = self.lastVisionSawSlow
            self.lastVisionSawFast = sawFast
            self.lastVisionSawSlow = sawSlow
            if sawFast != sawSlow {
                // Pure rising-edge trigger (`dt >= 0.12s`) prevents a single ~300ms DJMAX flash from double-counting
                // onto an adjacent MAX 100% note, while allowing sustained intentional FAST/SLOW streams (`dt >= 0.55s`)
                // ONLY when a fresh key press happened after the previous label.
                let isRisingEdge = sawFast ? !prevFast : !prevSlow
                let dt = timestampSec - self.lastVisionLabelSec
                let hasNewKeySinceLastLabel = latestKeyAct > (self.lastVisionLabelSec + 0.02)
                if (isRisingEdge && dt >= 0.12) || (dt >= 0.55 && hasNewKeySinceLastLabel) {
                    self.lastVisionLabelSec = timestampSec
                    self.gameLabels.append(GameJudgmentLabelEvent(timestampSec: timestampSec, isFast: sawFast, isRisingEdge: isRisingEdge))
                    if sawFast {
                        self.observedFastCount += 1
                    } else {
                        self.observedSlowCount += 1
                    }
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

        let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]]
        let frameInfo = attachments?.first
        // Ignore non-complete ScreenCaptureKit status frames (.blank, .idle, .suspended, .started)
        // so empty/transitional surfaces never trigger false resize aborts or corrupt pixel tracking!
        if let rawStatus = frameInfo?[.status] as? Int,
           let status = SCFrameStatus(rawValue: rawStatus),
           status != .complete {
            return
        }

        guard CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        let bpr = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer)?.assumingMemoryBound(to: UInt8.self) else { return }

        // `SCStreamFrameInfo.contentRect` is in logical points; multiply by `.scaleFactor` to get surface pixels,
        // and keep optional (nil when absent) so points are NEVER mixed with raw pixel-buffer fallback dimensions.
        let contentPixelSize: (Int, Int)? = {
            guard let dict = frameInfo,
                  let rectDict = dict[.contentRect] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: rectDict),
                  rect.width > 10 && rect.height > 10 else {
                return nil
            }
            let scale = (dict[.scaleFactor] as? NSNumber)?.doubleValue ?? 1.0
            let safeScale = max(0.5, scale)
            return (Int((Double(rect.width) * safeScale).rounded()), Int((Double(rect.height) * safeScale).rounded()))
        }()

        // Sample focus & recent key activity BEFORE taking `stateLock` (zero lock nesting!)
        let (focusedNow, recentKeys) = keyLock.withLock {
            (self.isGameFocused, self.keyRun)
        }

        stateLock.lock()
        guard self.stream === stream, isRunningSession, let activeTracker = self.tracker else {
            stateLock.unlock()
            return
        }
        var didResize = false
        if self.initialBufferWidth == 0 {
            self.initialBufferWidth = w
            self.initialBufferHeight = h
        } else if Self.hasSignificantFrameResize(
            initialWidth: self.initialBufferWidth,
            initialHeight: self.initialBufferHeight,
            currentWidth: w,
            currentHeight: h
        ) {
            didResize = true
        }
        if let cs = contentPixelSize {
            if self.initialContentWidth == 0 {
                self.initialContentWidth = cs.0
                self.initialContentHeight = cs.1
            } else if Self.hasSignificantFrameResize(
                initialWidth: self.initialContentWidth,
                initialHeight: self.initialContentHeight,
                currentWidth: cs.0,
                currentHeight: cs.1
            ) {
                didResize = true
            }
        }
        if didResize {
            let interrupted = detachInterruptedSessionLocked()
            stateLock.unlock()
            cleanUpInterruptedSession(interrupted)
            Task { try? await stream.stopCapture() }
            interrupted.onError?("측정 중 게임 창 크기가 변경되어 측정을 중단했습니다. 창 크기를 고정한 뒤 다시 시작해 주세요.")
            return
        }

        let currentGen = self.sessionGeneration
        let visionLayout = enableVisionOCR ? layout : nil
        self.lastCapturedHeight = h
        let newArrivals = activeTracker.processBGRAFrame(
            baseAddress: base,
            width: w,
            height: h,
            bytesPerRow: bpr,
            timestampSec: ptsSec
        )
        self.framesProcessed += 1
        if self.firstFramePtsSec == nil {
            self.firstFramePtsSec = ptsSec
        }
        self.lastFramePtsSec = ptsSec
        if !newArrivals.isEmpty {
            self.arrivals.append(contentsOf: newArrivals)
            self.lastScrollSpeed = newArrivals.last?.scrollSpeedPxPerSec
            self.lastArrivalActivitySec = max(self.lastArrivalActivitySec, ptsSec)
        }

        // O(1) active-gameplay-only frame-gap telemetry: ignores pre-song wait, pause, result screens,
        // unfocused windows, and static idle screens; tracks >= 500ms continuous mid-song stalls separately.
        let currIsGameplay = activeTracker.isLastFrameGameplay
        let lastActSec = max(self.lastArrivalActivitySec, recentKeys.latestSec)
        let isCurrActivePlay = currIsGameplay && focusedNow && (ptsSec - lastActSec) <= ActiveKeyRun.activityWindowSec
        if let prevPts = self.prevFramePtsForGap, self.prevFrameWasActivePlay, currIsGameplay, focusedNow {
            let dt = ptsSec - prevPts
            let stallThresholdSec = SyncCaptureQualityThresholds.severeStallGapMs / 1000.0
            if dt > 0.0 && dt < stallThresholdSec && isCurrActivePlay {
                self.activePlayIntervalCount += 1
                self.activePlayDurationSec += dt
                let dtMs = dt * 1000.0
                if dtMs > self.activePlayMaxGapMs {
                    self.activePlayMaxGapMs = dtMs
                }
                let bin = min(self.activePlayGapHistogram.count - 1, max(0, Int(dtMs.rounded(.down))))
                self.activePlayGapHistogram[bin] += 1
                if dtMs >= SyncCaptureQualityThresholds.longFrameGapMs {
                    self.activePlayLongGapCount += 1
                }
            } else if recentKeys.spansStall(from: prevPts, to: ptsSec) {
                let dtMs = dt * 1000.0
                self.activePlaySevereStallCount += 1
                if dtMs > self.activePlayMaxSevereStallMs {
                    self.activePlayMaxSevereStallMs = dtMs
                }
            }
        }
        self.prevFramePtsForGap = ptsSec
        self.prevFrameWasActivePlay = isCurrActivePlay
        stateLock.unlock()

        // Step 2 never runs Vision. Avoid re-locking key and capture state on every frame.
        if let visionLayout {
            maybeScheduleVisionLabelScan(pixelBuffer: pixelBuffer, timestampSec: ptsSec, layout: visionLayout, generation: currentGen)
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        let interrupted = stateLock.withLock { () -> InterruptedSession? in
            guard self.stream === stream, isRunningSession else { return nil }
            return detachInterruptedSessionLocked()
        }
        guard let interrupted else { return }
        cleanUpInterruptedSession(interrupted)
        interrupted.onError?("화면 캡처가 중단되었습니다 (게임 창이 닫혔거나 최소화되었을 수 있습니다): \(error.localizedDescription)")
    }

    private struct InterruptedSession {
        let generation: UInt64
        let timer: DispatchSourceTimer?
        let visionRequest: VNRecognizeTextRequest?
        let onError: (@Sendable (String) -> Void)?
    }

    // Detach only this generation's resources before releasing stateLock. The error
    // callback is optional and must never determine whether cleanup runs.
    private func detachInterruptedSessionLocked() -> InterruptedSession {
        let interrupted = InterruptedSession(
            generation: sessionGeneration, timer: telemetryTimer,
            visionRequest: activeGameplayVisionRequest, onError: onStreamError
        )
        sessionGeneration &+= 1
        isRunningSession = false
        stream = nil
        telemetryTimer = nil
        activeGameplayVisionRequest = nil
        onStreamError = nil
        onTelemetry = nil
        return interrupted
    }

    private func cleanUpInterruptedSession(_ interrupted: InterruptedSession) {
        interrupted.timer?.cancel()
        interrupted.visionRequest?.cancel()
        let stoppedGen = interrupted.generation
        keyLock.withLock {
            if self.eventTapGeneration == stoppedGen {
                self.isKeySessionActive = false
            }
        }
        stopKeyEventTap(expectedGeneration: stoppedGen)
        Task { @MainActor [weak self] in
            self?.stopFocusObserver(expectedGeneration: stoppedGen)
        }
    }
}
