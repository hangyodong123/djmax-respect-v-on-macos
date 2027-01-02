import Foundation
import Testing
@testable import DJMAXCore

@Suite("Session recovery, display and timing regressions")
struct SessionRegressionTests {
    private func withFile(_ test: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try test(root.appendingPathComponent("fixture.json"))
    }

    @Test func invalidConfigSurvivesInitializationAndLaterSaves() throws {
        try withFile { url in
            #expect(try LauncherPaths.readConfig(at: url) == nil)
            try LauncherPaths.saveConfig(LauncherConfig(showMetalHUD: true), to: url)
            #expect(try LauncherPaths.readConfig(at: url)?.showMetalHUD == true)
            let expectedBackup = try Data(contentsOf: url)
            try LauncherPaths.saveConfig(LauncherConfig(showMetalHUD: false), to: url)
            let backup = url.deletingPathExtension().appendingPathExtension("previous.json")
            #expect(try Data(contentsOf: backup) == expectedBackup)
            for bad in [#"{"playMode":"future","steamLibraryPath":"/custom","showMetalHUD":true}"#, "{"] {
                let original = Data(bad.utf8)
                try original.write(to: url)
                #expect(throws: (any Error).self) { _ = try LauncherPaths.readConfig(at: url) }
                #expect(throws: (any Error).self) { try LauncherPaths.saveConfig(LauncherConfig(), to: url) }
                #expect(try Data(contentsOf: url) == original)
                #expect(try Data(contentsOf: backup) == expectedBackup)
            }
        }
    }

    @Test func unreadableJournalBlocksNewSession() throws {
        try withFile { url in
            let corrupt = Data("{".utf8)
            try corrupt.write(to: url)
            #expect(WatchdogGuard.recoverSession(journalURL: url).state == .unreadable)
            let result = WatchdogGuard.beginSession(config: LauncherConfig(), journalURL: url)
            #expect(!result.active && !result.canRelockInput)
            #expect(try Data(contentsOf: url) == corrupt)
        }
    }

    @Test func repeatedRecoveryPreservesUnresolvedInputSource() throws {
        try withFile { url in
            let source = "test.missing." + UUID().uuidString
            let journal = SystemRestoreJournal(previousInputSourceID: source, modifiedPressAndHold: false)
            try WatchdogGuard.saveJournal(journal, to: url)
            #expect(WatchdogGuard.recoverSession(journalURL: url).state == .pending)
            let next = WatchdogGuard.beginSession(config: LauncherConfig(), journalURL: url)
            #expect(!next.active && !next.canRelockInput)
            let pending = try JSONDecoder().decode(SystemRestoreJournal.self, from: Data(contentsOf: url))
            #expect(pending.previousInputSourceID == source)
            #expect(pending.timestamp == journal.timestamp)
        }
    }

    @Test func focusPairRequiredOnlyForActivation() {
        #expect(!InputOptimizer.canRunFocus(enable: true, availability: (true, false)))
        #expect(!InputOptimizer.canRunFocus(enable: true, availability: (false, true)))
        #expect(InputOptimizer.canRunFocus(enable: true, availability: (true, true)))
        #expect(InputOptimizer.canRunFocus(enable: false, availability: (false, true)))
    }

    @Test func presetResolutionUsesCurrentPowerAndPreservesCustomSettings() {
        func mac(lowPower: Bool) -> HardwareProfile {
            HardwareProfile(chipName: "Test", memoryGB: 16, logicalCores: 8, isProOrHigherChip: true,
                            displayName: "Test", displayMaxRefreshHz: 165, isLowPowerMode: lowPower)
        }
        let saved = LauncherConfig(targetRefreshRate: 120, showMetalHUD: true, askBeforeGameLaunch: false)
        let low = saved.forCurrentHardware(mac(lowPower: true))
        #expect(low.targetRefreshRate == 60 && low.latencyPreset == .balanced)
        let restored = low.forCurrentHardware(mac(lowPower: false))
        #expect(restored.targetRefreshRate == 0 && restored.latencyPreset == .ultraLow)
        #expect(restored.showMetalHUD && !restored.askBeforeGameLaunch)
        var custom = saved
        custom.playMode = .custom
        #expect(custom.forCurrentHardware(mac(lowPower: true)) == custom)
        let stock = restored.forEngine(.stockBaseline)
        #expect(stock.engineTrack == .stockBaseline && stock.audioBackend == .tunedCoreAudioWASAPI)
        #expect(!stock.rawKeyFastpath)
        #expect(restored.audioBackend == .macCoreASIO && restored.rawKeyFastpath)
    }

    @Test(arguments: [false, true])
    func unavailableAudioDeviceListKeepsRecoveryData(legacy: Bool) throws {
        try withFile { url in
            let entry = AudioDeviceRestoreEntry(deviceID: 123, deviceUID: "headphones",
                                                previousSampleRateHz: 44100, previousBufferFrames: 256)
            let journal = SystemRestoreJournal(previousAudioDeviceID: 123, previousSampleRateHz: 44100,
                previousBufferFrames: 256, audioDevices: legacy ? nil : [entry], modifiedPressAndHold: false)
            try WatchdogGuard.saveJournal(journal, to: url)
            let failed = WatchdogGuard.recoverSession(journalURL: url) { _, _ in
                throw AudioOptimizerError.deviceUnavailable
            }
            #expect(failed.state == .pending)
            let pending = try JSONDecoder().decode(SystemRestoreJournal.self, from: Data(contentsOf: url))
            if legacy {
                #expect(pending.previousAudioDeviceID == 123)
                #expect(pending.previousSampleRateHz == 44100)
                #expect(pending.previousBufferFrames == 256)
            } else {
                #expect(pending.audioDevices == [entry])
            }
            let disconnected = WatchdogGuard.recoverSession(journalURL: url) { _, _ in nil }
            #expect(disconnected.state == .restored)
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func steamMayOutliveGameStartupDeadline() async {
        var checks = 0
        let timeout = await BottleManager.pollGameStart(attempts: 2, interval: .zero, findGame: {
            checks += 1
            return nil
        }, steamRunning: { true })
        #expect(timeout == nil && checks == 3)
        checks = 0
        let last = await BottleManager.pollGameStart(attempts: 2, interval: .zero, findGame: {
            checks += 1
            return checks == 3 ? 42 : nil
        }, steamRunning: { true })
        #expect(last == 42)
        let gone = await BottleManager.pollGameStart(findGame: { nil }, steamRunning: { false })
        #expect(gone == nil)
    }

    @Test func silentSteamWithVisibleLoginIsNotSafeToRestart() {
        let owners: Set<pid_t> = [11, 12]
        func window(_ owner: pid_t) -> [String: Any] {
            ["kCGWindowOwnerPID": owner, "kCGWindowLayer": 0,
             "kCGWindowBounds": ["X": 0, "Y": 0, "Width": 400, "Height": 280]]
        }
        #expect(!BottleManager.steamWindowsAreHidden(owners: owners, windows: nil))
        #expect(!BottleManager.steamWindowsAreHidden(owners: owners, windows: []))
        #expect(!BottleManager.steamWindowsAreHidden(owners: owners, windows: [window(11)]))
        #expect(!BottleManager.steamWindowsAreHidden(owners: owners, windows: [window(13), window(12)]))
        #expect(BottleManager.steamWindowsAreHidden(owners: owners, windows: [window(13)]))
    }

    @Test func serverWaitIsBoundedAndChecksExitCode() {
        func command(_ name: String, _ arguments: [String] = []) -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: name)
            process.arguments = arguments
            return process
        }
        #expect(BottleManager.runServerCommand(command("/usr/bin/true")))
        #expect(!BottleManager.runServerCommand(command("/usr/bin/false")))
        let waiter = command("/bin/sleep", ["5"])
        #expect(!BottleManager.runServerCommand(waiter, timeout: 0.1))
        waiter.waitUntilExit()
        #expect(waiter.terminationReason == .uncaughtSignal)
    }

    @Test func failedLaunchDoesNotPublishANewSteamEnvironment() throws {
        try withFile { url in
            let stamp = BottleManager.SteamEnvStamp(engineTrack: "djmax_patched", audioPeriodFrames: 64,
                showMetalHUD: true, hardwareBGADecoding: true, targetRefreshRate: 0,
                forceSDR: true, dllOverrides: "gameoverlayrenderer=d", rawKeyFastpath: "1")
            let original = Data(#"{"legacy":true}"#.utf8)
            for previous in [nil, original] {
                try previous?.write(to: url)
                #expect(throws: CancellationError.self) {
                    try BottleManager.startWithSteamStamp(stamp, at: url) { throw CancellationError() }
                }
                #expect((try? Data(contentsOf: url)) == previous)
            }
            try BottleManager.startWithSteamStamp(stamp, at: url) {}
            #expect(try JSONDecoder().decode(BottleManager.SteamEnvStamp.self, from: Data(contentsOf: url)) == stamp)
        }
    }

    @Test func steamEnvironmentChangesRequireConfirmedShutdown() throws {
        func stamp(lightweight: Bool?) -> BottleManager.SteamEnvStamp {
            .init(engineTrack: "djmax_patched", audioPeriodFrames: 64,
                  lightweightSteamMode: lightweight, showMetalHUD: true, hardwareBGADecoding: true,
                  targetRefreshRate: 0, forceSDR: true, dllOverrides: "gameoverlayrenderer=d", rawKeyFastpath: "1")
        }
        let desired = stamp(lightweight: true)
        let legacy = try JSONDecoder().decode(BottleManager.SteamEnvStamp.self,
            from: JSONEncoder().encode(stamp(lightweight: nil)))
        for previous in [stamp(lightweight: false), legacy] {
            #expect(throws: BottleManagerError.self) {
                try BottleManager.prepareSteamSession(mode: .game, previous: previous, desired: desired,
                    steamActive: true, gameActive: false, silent: false, restart: {
                        Issue.record("Do not kill a visible login or download")
                        return true
                    })
            }
        }
        #expect(throws: BottleManagerError.self) {
            try BottleManager.prepareSteamSession(mode: .game, previous: desired, desired: desired,
                steamActive: true, gameActive: false, silent: true, restart: { false })
        }
        var restarts = 0
        try BottleManager.prepareSteamSession(mode: .game, previous: desired, desired: desired,
            steamActive: true, gameActive: false, silent: true, restart: { restarts += 1; return true })
        #expect(restarts == 1)
        try BottleManager.prepareSteamSession(mode: .steamOnly, previous: desired, desired: desired,
            steamActive: true, gameActive: false, silent: false, restart: {
                Issue.record("Matching Steam session should be reused")
                return false
            })
        #expect(throws: BottleManagerError.self) {
            try BottleManager.prepareSteamSession(mode: .game, previous: desired, desired: desired,
                steamActive: true, gameActive: true, silent: true, restart: {
                    Issue.record("Running game must not be terminated")
                    return true
                })
        }
    }

    @Test func deleteOnlyTheUnchangedProfile() throws {
        try withFile { url in
            let a = DeviceSyncProfile(audioDeviceName: "A", displayName: "Screen", displayRefreshHz: 165,
                                      measuredAudioLatencyMs: 5, judgmentTiming: 18)
            var b = DeviceSyncProfile(audioDeviceName: "B", displayName: "Screen", displayRefreshHz: 165,
                                      measuredAudioLatencyMs: 19, judgmentTiming: 4)
            try SyncProfileStore.saveProfiles([a, b], to: url)
            let stale = b
            b.judgmentTiming = 18
            _ = try SyncProfileStore.upsertProfile(b, at: url)
            let remaining = try SyncProfileStore.deleteProfile(a, at: url)
            #expect(remaining == [b])
            #expect(throws: CocoaError.self) { try SyncProfileStore.deleteProfile(stale, at: url) }
            #expect(SyncProfileStore.loadProfiles(from: url) == [b])
            let damaged = Data("[".utf8)
            try damaged.write(to: url)
            #expect(throws: DecodingError.self) { try SyncProfileStore.deleteProfile(b, at: url) }
            #expect(try Data(contentsOf: url) == damaged)
        }
    }

    @Test func rankTimingSourcesWithinVerifiedTier() throws {
        func profile(_ id: String, _ timing: Int, _ source: DeviceSyncProfile.TimingSource?, _ seconds: Double) -> DeviceSyncProfile {
            DeviceSyncProfile(audioDeviceName: id, audioDeviceUID: id, latencyModelVersion: 2,
                              displayName: "Screen", displayRefreshHz: 165, measuredAudioLatencyMs: 5,
                              judgmentTiming: timing, isBaselineVerified: true, timingSource: source,
                              lastSampleCount: source == .measured ? 1200 : nil, updatedAt: Date(timeIntervalSince1970: seconds))
        }
        let measured = profile("A", 18, .measured, 100)
        let manual = profile("B", 15, .manual, 101)
        let converted = profile("C", 4, .converted, 102)
        func resolve(_ profiles: [DeviceSyncProfile], output: String = "new") -> DeviceSyncRecommendation {
            SyncProfileStore.resolveRecommendation(profiles: profiles, audioDeviceName: output, audioDeviceUID: output,
                currentAudioLatencyMs: 5, isAudioLatencyKnown: true, displayName: "Screen", displayRefreshHz: 165)
        }
        #expect(resolve([converted, manual, measured]).suggestedJudgmentTiming == 18)
        #expect(resolve([converted, manual]).suggestedJudgmentTiming == 15)
        #expect(resolve([converted]).optionsForNewOutput(name: "new", uid: "new")?.isProvisional == true)
        #expect(resolve([converted, manual, measured], output: "C") == .exactSaved(converted))
        #expect(converted.isProvisionalTiming)
        #expect(!measured.isProvisionalTiming && !manual.isProvisionalTiming)
        #expect(resolve([converted], output: "C").summaryBadgeText.contains("환산값"))
        var legacy = profile("old", 17, nil, 50)
        legacy.lastSampleCount = 200
        #expect(resolve([converted, legacy]).suggestedJudgmentTiming == 17)
        let data = try JSONEncoder().encode([legacy, manual, measured, converted])
        #expect(try JSONDecoder().decode([DeviceSyncProfile].self, from: data) == [legacy, manual, measured, converted])
    }

    @Test func outlyingLatencyCannotOverflowTimingConversion() {
        let profile = DeviceSyncProfile(audioDeviceName: "A", displayName: "Screen", displayRefreshHz: 165,
                                        measuredAudioLatencyMs: 1e40, judgmentTiming: 18)
        for name in ["A", "B"] {
            let result = SyncProfileStore.resolveRecommendation(profiles: [profile], audioDeviceName: name,
                currentAudioLatencyMs: 5, displayName: "Screen", displayRefreshHz: 165)
            #expect(result.suggestedJudgmentTiming == nil)
        }
    }

    @Test func rejectCenteredSplashBeforeMainWindowAppears() {
        var window: [String: Any] = ["kCGWindowOwnerPID": Int32(42), "kCGWindowNumber": UInt32(5), "kCGWindowLayer": 0,
                                     "kCGWindowBounds": CGRect(x: 560, y: 315, width: 800, height: 450).dictionaryRepresentation,
                                     "kCGWindowName": "Unity Splash Screen"]
        #expect(GameWindowPlacement.window(pid: 42, in: [window]) == nil)
        window["kCGWindowName"] = "DJMAX RESPECT V"
        #expect(GameWindowPlacement.window(pid: 42, in: [window])?.id == 5)
    }

    @Test func numberJumpsDoNotJoinStreaksOrInventSamples() throws {
        let text = """
        wine[12:7] metal-HUD: 0,12,43,2,1,18,1
        wine[12:7] metal-HUD: 4,12,43,19,1,2,1
        wine[12:7] metal-HUD: 6,12,43,2,1,2,1
        """
        let report = try #require(MetalHUDReportParser.parse(text: text))
        #expect(report.comparedBoundaries == 2)
        #expect(report.doubleStepBoundaries == 1 && report.numberingBreaks == 1)
        #expect(report.longestConsecutive16_67ms == 1)
        #expect(report.collectedSamples == 6)
    }

    @Test func groupGapsByDistinctHalfMinutes() throws {
        var summary = HUDMinuteSummary(onePeriodMs: nil)
        func add(_ seconds: Double, _ duration: Double = 36) {
            summary.record(end: Date(timeIntervalSince1970: seconds), pairs: [(duration, 0.4)])
        }
        add(31.624)
        add(31.658)
        add(61.624)
        add(91.624, 12)
        #expect(summary.recurringLongGaps == nil)
        add(181.627)
        #expect(summary.recurringLongGaps?.cycles == 3)
        summary = HUDMinuteSummary(onePeriodMs: nil)
        add(29.99)
        add(30.02)
        add(60.01)
        #expect(summary.recurringLongGaps == nil)
        add(89.99)
        #expect(summary.recurringLongGaps?.cycles == 3)
    }
}
