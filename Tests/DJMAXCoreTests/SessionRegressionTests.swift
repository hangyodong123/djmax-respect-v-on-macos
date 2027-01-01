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
        var legacy = profile("old", 17, nil, 50)
        legacy.lastSampleCount = 200
        #expect(resolve([converted, legacy]).suggestedJudgmentTiming == 17)
        let data = try JSONEncoder().encode([legacy, manual, measured, converted])
        #expect(try JSONDecoder().decode([DeviceSyncProfile].self, from: data) == [legacy, manual, measured, converted])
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
