import AppKit
import Foundation

/// Startup only. CGWindow bounds include the title bar the player actually sees.
/// The Wine helper moves a single window without changing focus, size or settings.
package enum GameWindowPlacement {
    struct Window: Equatable {
        let id: CGWindowID
        let frame: CGRect
    }

    static func window(pid: pid_t, in list: [[String: Any]]) -> Window? {
        guard pid > 0 else { return nil }
        var result: Window?
        for item in list {
            guard item["kCGWindowOwnerPID"] as? pid_t == pid,
                  item["kCGWindowLayer"] as? Int == 0,
                  (item["kCGWindowName"] as? String)?.localizedCaseInsensitiveContains("splash") != true,
                  let id = item["kCGWindowNumber"] as? CGWindowID,
                  let bounds = item["kCGWindowBounds"] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width >= 640, frame.height >= 360 else { continue }
            // A splash screen and the main window can briefly coexist.
            if result != nil { return nil }
            result = Window(id: id, frame: frame)
        }
        return result
    }

    private static func currentWindow(_ pid: pid_t) -> Window? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return window(pid: pid, in: list as? [[String: Any]] ?? [])
    }

    /// Full screen bounds keep the center independent of Dock and menu bar settings.
    static func target(for frame: CGRect, screens: [CGRect]) -> CGPoint? {
        guard let primary = screens.first, !frame.isEmpty,
              let index = HardwareDetector.matchDisplayIndex(
                  windowFrameCG: frame, screenFramesAppKit: screens, primaryHeight: primary.height
              ) else { return nil }
        let screen = screens[index]
        guard frame.width < screen.width, frame.height < screen.height else { return nil }
        return CGPoint(x: (screen.midX - frame.width / 2).rounded(),
                       y: (primary.height - screen.midY - frame.height / 2).rounded())
    }

    /// Wait for Unity to finish restoring its last position. The launcher also uses
    /// this readiness check before hiding other apps, even when centering is off.
    package static func prepare(pid: pid_t, config: LauncherConfig) async -> (ready: Bool, message: String?) {
        guard pid > 0 else { return (false, nil) }
        var previous: Window?
        var retryAfter = ContinuousClock.now
        let deadline = retryAfter + .seconds(15)
        while ContinuousClock.now < deadline {
            guard !Task.isCancelled, kill(pid, 0) == 0 || errno != ESRCH else { return (false, nil) }
            let current = currentWindow(pid)
            if current != previous { retryAfter = .now }
            if let current, current == previous, ContinuousClock.now >= retryAfter {
                if !config.centerGameWindowOnLaunch { return (true, nil) }
                let screens = await MainActor.run { NSScreen.screens.map(\.frame) }
                let origin = target(for: current.frame, screens: screens) ?? current.frame.origin
                // A centered splash is not confirmation. The helper verifies Unity even
                // for zero displacement and never calls SetWindowPos in that case.
                switch await move(current, to: origin, pid: pid, config: config) {
                case .waitingForUnity:
                    retryAfter = .now + .seconds(2)
                case .finished(let message):
                    return (currentWindow(pid)?.id == current.id, message)
                }
            }
            previous = current
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return (false, nil) }
        }
        return (false, nil)
    }

    static func confirms(_ actual: CGPoint, requested: CGPoint) -> Bool {
        abs(actual.x - requested.x) <= 2 && abs(actual.y - requested.y) <= 2
    }

    private enum Attempt {
        case waitingForUnity
        case finished(String?)
    }

    private static func move(_ window: Window, to origin: CGPoint, pid: pid_t, config: LauncherConfig) async -> Attempt {
        // Packaged GUI resources and the sibling of the embedded CLI respectively.
        let directories = [Bundle.main.resourceURL, Bundle.main.executableURL?.deletingLastPathComponent()]
        guard let helper = directories.compactMap({ $0?.appendingPathComponent("window-center.exe") })
            .first(where: { FileManager.default.isReadableFile(atPath: $0.path) }),
              let wine = try? EngineManager.resolveActiveWineBinary(for: config.engineTrack) else {
            return .finished("[화면] 창 중앙 배치 도구를 찾을 수 없습니다. 패키지 앱을 사용해 주세요.")
        }

        let process = Process()
        process.executableURL = wine
        process.arguments = [helper.path, String(Int(origin.x - window.frame.minX)), String(Int(origin.y - window.frame.minY))]
        var env = ProcessInfo.processInfo.environment
        env["WINEPREFIX"] = config.bottleRootPath
        env["WINEDEBUG"] = "-all"
        env["WINEMSYNC"] = "1"
        env["WINEESYNC"] = "1"
        process.environment = BottleManager.mergeWineLibraryPaths(env, wineBin: wine)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard !Task.isCancelled, currentWindow(pid) == window else { return .waitingForUnity }
        do { try process.run() } catch { return .finished("[화면] 창 중앙 배치 도구를 실행하지 못했습니다.") }

        // No retries after a move. A manual drag should always win.
        for _ in 0..<30 {
            if !process.isRunning || Task.isCancelled { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        if process.isRunning {
            process.terminate()
            return .finished("[화면] 창 중앙 배치 대기를 종료했습니다.")
        }
        if process.terminationStatus == 4 { return .waitingForUnity }
        if process.terminationStatus == 2 { return .finished(nil) } // fullscreen, minimized, or ambiguous
        if process.terminationStatus == 0 {
            if origin == window.frame.origin { return .finished(nil) }
            for _ in 0..<5 {
                guard !Task.isCancelled, let after = currentWindow(pid), after.id == window.id else { return .finished(nil) }
                if confirms(after.frame.origin, requested: origin) { return .finished("[화면] 게임 창을 모니터 중앙에 배치했습니다.") }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        return .finished("[화면] 게임 창의 중앙 배치를 확인하지 못했습니다.")
    }
}
