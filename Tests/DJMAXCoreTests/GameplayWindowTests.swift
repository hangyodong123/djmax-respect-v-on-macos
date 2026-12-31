import Testing
import Foundation
import CoreGraphics
@testable import DJMAXCore

@Suite("Window management during play")
struct GameplayWindowTests {
    @Test("Old settings preserve launch-only behavior and the return option persists")
    func legacyConfig() throws {
        let json = Data(#"{"hideOtherAppsOnLaunch":true}"#.utf8)
        var old = try JSONDecoder().decode(LauncherConfig.self, from: json)
        #expect(old.hideOtherAppsOnLaunch)
        #expect(!old.rehideAppsOnGameReturn)
        old.rehideAppsOnGameReturn = true
        let saved = try JSONEncoder().encode(old)
        #expect(try JSONDecoder().decode(LauncherConfig.self, from: saved) == old)
    }

    @Test("No work without both options or during checkout, independent of IME lock")
    @MainActor func sessionOptions() {
        for mode in [SteamLaunchMode.game, .steamOnly, .purchase] {
            for atLaunch in [false, true] {
                for onReturn in [false, true] {
                    let config = LauncherConfig(lockASCIIInputSource: false, hideOtherAppsOnLaunch: atLaunch,
                                                rehideAppsOnGameReturn: onReturn)
                    let windows = GameplayWindows(gamePID: 1, launcherPID: 2, config: config, mode: mode)
                    var calls = 0
                    windows.remember(pid: 3, name: "Chrome", bundle: nil) { calls += 1; return true }
                    let count = windows.hideOnReturn { 1 }
                    #expect(count == (atLaunch && onReturn && mode != .purchase ? 1 : 0))
                    #expect(calls == count)
                }
            }
        }
    }

    @Test("Rapid focus changes cannot hide the foreground app, protected apps or a previous process")
    @MainActor func returnToGame() {
        let config = LauncherConfig(hideOtherAppsOnLaunch: true, rehideAppsOnGameReturn: true)
        let windows = GameplayWindows(gamePID: 1, launcherPID: 2, config: config, mode: .game)
        var hidden: [String] = []
        for (pid, name, bundle) in [
            (1, "Game", ""), (2, "Launcher", ""), (3, "Wine64", ""), (4, "", "com.valve.Steam"),
            (5, "DJMAX Archive", ""), (6, "old", ""), (6, "Chrome", "com.google.Chrome"),
            (7, "Codex", ""), (8, "Antigravity", ""), (7, "Codex", "")
        ] {
            windows.remember(pid: Int32(pid), name: name, bundle: bundle) { hidden.append(name); return true }
        }
        let stale = windows.hideOnReturn { 6 }
        #expect(stale == 0 && hidden.isEmpty)
        let first = windows.hideOnReturn { 1 }
        let repeated = windows.hideOnReturn { 1 }
        #expect(first == 3 && repeated == 0)
        #expect(hidden.sorted() == ["Antigravity", "Chrome", "Codex"])
    }

    @Test("Stop hiding as soon as another application becomes active")
    @MainActor func interrupted() {
        let config = LauncherConfig(hideOtherAppsOnLaunch: true, rehideAppsOnGameReturn: true)
        let windows = GameplayWindows(gamePID: 1, launcherPID: 2, config: config, mode: .steamOnly)
        var focus: Int32 = 1
        for pid: Int32 in [3, 4, 5] {
            windows.remember(pid: pid, name: "Browser", bundle: nil) { focus = 6; return true }
        }
        let first = windows.hideOnReturn { focus }
        #expect(first == 1)
        let next = windows.hideOnReturn { 1 }
        #expect(next == 2)
    }

    @Test("A known game PID cannot fall through to another Wine window with a matching title")
    func knownGame() {
        let other = LiveSyncCalibrator.CaptureWindowCandidate(
            title: "DJMAX RESPECT V", ownerAppName: "wine", ownerPID: 901, width: 1280, height: 752
        )
        #expect(LiveSyncCalibrator.selectDJMAXWindowIndex(candidates: [other], gamePIDs: [902]) == nil)
        #expect(LiveSyncCalibrator.selectDJMAXWindowIndex(candidates: [other], gamePIDs: []) == 0)
    }

    @Test("Gear detection never combines equally sized frames from different windows or monitors")
    func separateSources() throws {
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        let image = try #require(context.makeImage())
        func frame(id: CGWindowID = 1, pid: pid_t = 2, width: Int = 1280,
                   name: String = "External", hz: Int = 165) -> CapturedGameSnapshot {
            CapturedGameSnapshot(image: image, windowID: id, windowTitle: "DJMAX RESPECT V",
                                 windowWidth: width, windowHeight: 752, ownerPID: pid,
                                 displayName: name, displayRefreshHz: hz)
        }
        let reference = frame()
        #expect(reference.hasSameSource(as: frame()))
        for changed in [frame(id: 3), frame(pid: 4), frame(width: 1282), frame(name: "Built-in"), frame(hz: 120)] {
            #expect(!reference.hasSameSource(as: changed))
        }
    }

    @Test("Cancelled calibration exits before querying permissions or capturing a frame")
    func cancelCapture() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try await LiveSyncCalibrator.captureMultiFrameConsensusSnapshot()
                Issue.record("Captured after cancellation")
            } catch is CancellationError {
                return
            } catch {
                Issue.record("Unexpected error: \(error)")
            }
        }
        await task.value
    }
}
