import Foundation
import Testing
@testable import DJMAXCore

@Suite("Session safety")
struct SessionSafetyTests {
    @Test func preserveAudioWhenArchivingMissingControls() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("journal.json")
        let j = SystemRestoreJournal(previousAudioDeviceID: 123, previousBufferFrames: 256,
                                     previousInputSourceID: "missing", enabledFocusShortcut: true)
        try WatchdogGuard.saveJournal(j, to: url)
        let original = try #require(WatchdogGuard.pending(at: url))
        let backup = try WatchdogGuard.archivePending(original, at: url)
        #expect(try Data(contentsOf: backup) == original.data)
        let remaining = try JSONDecoder().decode(SystemRestoreJournal.self, from: Data(contentsOf: url))
        #expect(remaining.previousBufferFrames == 256 && remaining.previousInputSourceID == nil)
        #expect(remaining.enabledFocusShortcut == nil)
        #expect(throws: Error.self) { try WatchdogGuard.archivePending(original, at: url) }
        try Data("broken".utf8).write(to: url)
        let corrupt = try #require(WatchdogGuard.pending(at: url))
        let copy = try WatchdogGuard.archivePending(corrupt, at: url)
        #expect(try Data(contentsOf: copy) == corrupt.data)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func offscreenSteamWindowBlocksCleanup() {
        let window: [String: Any] = ["kCGWindowOwnerPID": Int32(55), "kCGWindowLayer": 0,
                                    "kCGWindowIsOnscreen": false, "kCGWindowAlpha": 0.0,
                                    "kCGWindowBounds": ["X": 1, "Y": 1, "Width": 400, "Height": 280]]
        #expect(!BottleManager.steamWindowsAreHidden(owners: [55], windows: [window]))
        #expect(BottleManager.gamePriorityTarget == "DJMAX RESPECT V.exe")
    }

    @MainActor @Test func sessionWorkerDoesNotBlockUI() async {
        let main = await WatchdogGuard.queued { Thread.isMainThread }
        #expect(!main)
    }
}

extension SessionSafetyTests {
    @Test func legacyAudioRequiresRecordedBuffer() {
        for mode in [SteamLaunchMode.game, .purchase, .steamOnly] {
            for recorded in [false, true] {
                for managed in [false, true] {
                    var env = LauncherConfig().buildLaunchEnvironment(winePrefix: "/test", mode: mode)
                    BottleManager.protectAudio(&env, readOnly: managed, recorded: recorded)
                    #expect(env["DJMAX_AUDIO_LOCK_48K"] == "0")
                    #expect(env["DJMAX_LAUNCHER_HOTPLUG_WATCHDOG"] == "1")
                    #expect(env["DJMAX_AUDIO_PERIOD_FRAMES"] == (managed || recorded ? "64" : "0"))
                    #expect(env["WINEDLLOVERRIDES"]!.contains("maccoreasio=d") == (!managed && !recorded))
                }
            }
        }
    }

    @Test func audioReadbackMustSettleBeforeReportingSuccess() {
        var readings = [false, true, false, true, true]
        #expect(AudioOptimizer.settled(check: { readings.removeFirst() }, wait: {}))
        #expect(readings.isEmpty)
        #expect(!AudioOptimizer.settled(check: { false }, wait: {}, attempts: 3))
    }

    @Test func delayedTapCannotRetainOldSession() {
        var owner: LiveSyncCalibrator? = LiveSyncCalibrator()
        let context = LiveSyncCalibrator.TapContext(owner: owner!, generation: 10)
        owner = nil
        #expect(context.owner == nil && context.generation == 10)
    }
}

extension SessionSafetyTests {
    @Test func resolvesLinksWithoutAcceptingNeighbors() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        let bytes = BottleManager.physicalEnginePrefix(alias)
        #expect(!bytes.isEmpty && bytes == BottleManager.physicalEnginePrefix(root))
        func matches(_ suffix: String) -> Bool {
            let value = String(decoding: bytes, as: UTF8.self) + suffix
            return value.withCString { BottleManager.pathBufferHasPrefixAndWine($0, length: value.utf8.count, prefixBytes: bytes) }
        }
        #expect(matches("/engine/bin/wine"))
        #expect(!matches("-backup/engine/bin/wine"))
    }

    @Test func wineMaintenanceBoundsPipeAndExit() throws {
        let shell = URL(fileURLWithPath: "/bin/sh")
        let start = ContinuousClock.now
        try BottleManager.runWineProcess(executable: shell, arguments: ["-c", "sleep 4 & exit 0"], environment: [:], timeout: 1)
        #expect(throws: Error.self) {
            try BottleManager.runWineProcess(executable: shell, arguments: ["-c", "exec sleep 4"], environment: [:], timeout: 0.1)
        }
        #expect(start.duration(to: .now) < .seconds(3))
        try BottleManager.runWineProcess(executable: shell, arguments: ["-c", "exec /bin/dd if=/dev/zero bs=16384 count=20"],
                                         environment: [:], timeout: 4)
    }

    @Test func maintenanceAndDriverCapabilities() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let wine = root.appendingPathComponent("bin/wine")
        let env = BottleManager.maintenanceEnvironment(LauncherConfig(), wine: wine)
        #expect(env["DYLD_FALLBACK_LIBRARY_PATH"] == root.appendingPathComponent("lib").path + ":/usr/lib")
        #expect(env["DJMAX_AUDIO_PERIOD_FRAMES"] == "0")
        #expect(env["DJMAX_RAW_KEY_FASTPATH"] == "0")
        let lib = root.appendingPathComponent("lib/wine/x86_64-unix")
        try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
        try Data("DJMAX_ASIO_DEVICE_READ_ONLY_V1\0".utf8).write(to: lib.appendingPathComponent("maccoreasio.so"))
        #expect(!BottleManager.protectedDriverPair(wine))
        let wasapi = lib.appendingPathComponent("winecoreaudio.so")
        try Data("DJMAX_WASAPI_DEVICE_READ_ONLY_V10\0".utf8).write(to: wasapi)
        #expect(!BottleManager.protectedDriverPair(wine))
        try Data("DJMAX_WASAPI_DEVICE_READ_ONLY_V1\0".utf8).write(to: wasapi)
        #expect(BottleManager.protectedDriverPair(wine))
    }

    @Test func dxmtSameSizeAndRollback() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let new = dir.appendingPathComponent("new")
        let dll = dir.appendingPathComponent("dxgi.dll")
        let so = dir.appendingPathComponent("winemetal.so")
        try Data("old".utf8).write(to: dll)
        try Data("new".utf8).write(to: new)
        #expect(throws: Error.self) {
            try EngineManager.installEngineFiles([(new, dll), (new, so)], beforeExchange: { index in
                if index == 1 { throw CocoaError(.fileWriteUnknown) }
            })
        }
        #expect(try Data(contentsOf: dll) == Data("old".utf8))
        #expect(!FileManager.default.fileExists(atPath: so.path))
        try EngineManager.installEngineFiles([(new, dll), (new, so)])
        #expect(try Data(contentsOf: dll) == Data("new".utf8))
        #expect(FileManager.default.isExecutableFile(atPath: so.path))
    }

    @Test func acceptsOnlySmallCenteringCorrections() {
        #expect(GameWindowPlacement.confirms(CGPoint(x: -2, y: 1.5), requested: .zero))
        #expect(!GameWindowPlacement.confirms(CGPoint(x: 0, y: 3), requested: .zero))
    }
}
