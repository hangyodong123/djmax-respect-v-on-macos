import Foundation
import Testing
@testable import DJMAXCore

@Suite("Launcher ownership and display identity")
struct LauncherIdentityTests {
    private let a = MonitorIdentity(name: "Twin", uid: "A", maxRefreshHz: 165)
    private let b = MonitorIdentity(name: "Twin", uid: "B", maxRefreshHz: 165)

    private func withDirectory(_ test: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try test(root)
    }

    @Test("Only one app can own the GUI and one controller can own the session")
    func ownership() throws {
        try withDirectory { root in
            var launcher: LauncherLease? = try LauncherLease(.launcher, root: root)
            var session: LauncherLease? = try LauncherLease(.session, root: root)
            #expect(launcher != nil && session != nil)
            #expect(throws: LauncherLease.Failure.self) { try LauncherLease(.launcher, root: root) }
            #expect(throws: LauncherLease.Failure.self) { try LauncherLease(.session, root: root) }
            session = nil
            _ = try LauncherLease(.session, root: root)
            #expect(throws: LauncherLease.Failure.self) { try LauncherLease(.launcher, root: root) }
            launcher = nil
            _ = try LauncherLease(.launcher, root: root)
        }
    }

    @Test("Refuse a redirected lock file and leave the destination intact")
    func redirected() throws {
        try withDirectory { root in
            let target = root.appendingPathComponent("elsewhere")
            try Data([1]).write(to: target)
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("session.lock"), withDestinationURL: target)
            #expect(throws: LauncherLease.Failure.self) { try LauncherLease(.session, root: root) }
            #expect(try Data(contentsOf: target) == Data([1]))
        }
    }

    private func profile(_ uid: String?, timing: Int) -> DeviceSyncProfile {
        DeviceSyncProfile(audioDeviceName: "Wired", audioDeviceUID: "phones", displayName: a.name,
                          displayRefreshHz: 165, displayUID: uid, measuredAudioLatencyMs: 5.375,
                          judgmentTiming: timing, isBaselineVerified: true)
    }

    private func legacy(_ root: URL) throws -> (URL, URL) {
        let gear = root.appendingPathComponent("gear.json")
        let profiles = root.appendingPathComponent("profiles.json")
        let layout = GearLayoutConfig(judgmentLineY: 0.702, calibratedCaptureZeroBiasMs: 2.037,
            calibratedJudgmentLineY: 0.702, calibratedDisplayKey: "Twin|165Hz",
            calibratedEnvSignature: "Twin|165Hz|fps0|1280x752", calibratedCaptureZeroBiasCIHalfWidthMs: 2.375)
        try SyncProfileStore.saveGearLayout(layout, to: gear)
        try SyncProfileStore.saveProfiles([profile(nil, timing: 18)], to: profiles)
        return (gear, profiles)
    }

    private func recommendation(_ uid: String?, from url: URL) -> DeviceSyncRecommendation {
        SyncProfileStore.resolveRecommendation(profiles: SyncProfileStore.loadProfiles(from: url),
            audioDeviceName: "Wired", audioDeviceUID: "phones", currentAudioLatencyMs: 5.375,
            displayName: "Twin", displayRefreshHz: 165, displayUID: uid)
    }

    @Test("Migrate both legacy files once and preserve calibration precision, line and timing")
    func migrate() throws {
        try withDirectory { root in
            let (gear, profiles) = try legacy(root)
            try SyncProfileStore.bindLegacyDisplays([a], gearURL: gear, profilesURL: profiles)
            let key = GearLayoutConfig.displayKey(name: a.name, refreshHz: 165, uid: a.uid)
            let migrated = SyncProfileStore.loadGearLayout(forDisplayKey: key, from: gear)
            #expect(migrated.calibratedCaptureZeroBiasMs == 2.037)
            #expect(migrated.calibratedCaptureZeroBiasCIHalfWidthMs == 2.375)
            #expect(migrated.hasConfirmedJudgmentLine && migrated.judgmentLineY == 0.702)
            #expect(migrated.calibratedEnvSignature == key + "|fps0|1280x752")
            #expect(recommendation(a.uid, from: profiles).suggestedJudgmentTiming == 18)
            let before = try [gear, profiles].map { try Data(contentsOf: $0) }
            try SyncProfileStore.bindLegacyDisplays([b], gearURL: gear, profilesURL: profiles)
            let after = try [gear, profiles].map { try Data(contentsOf: $0) }
            #expect(before == after)
            #expect(recommendation(b.uid, from: profiles).suggestedJudgmentTiming == nil)
        }
    }

    @Test("Do not assign a name-only calibration to either screen when both are present")
    func ambiguous() throws {
        try withDirectory { root in
            let (gear, profiles) = try legacy(root)
            let before = try [gear, profiles].map { try Data(contentsOf: $0) }
            try SyncProfileStore.bindLegacyDisplays([a, b], gearURL: gear, profilesURL: profiles)
            let after = try [gear, profiles].map { try Data(contentsOf: $0) }
            #expect(before == after)
            for display in [a, b] {
                let key = GearLayoutConfig.displayKey(name: display.name, refreshHz: 165, uid: display.uid)
                #expect(SyncProfileStore.loadGearLayout(forDisplayKey: key, from: gear).calibratedCaptureZeroBiasMs == nil)
                #expect(recommendation(display.uid, from: profiles).suggestedJudgmentTiming == nil)
            }
        }
    }

    @Test("Two identical screens retain independent saved settings after resetting just one")
    func twins() throws {
        try withDirectory { root in
            let (gear, profiles) = try legacy(root)
            try SyncProfileStore.bindLegacyDisplays([a], gearURL: gear, profilesURL: profiles)
            let keyA = GearLayoutConfig.displayKey(name: a.name, refreshHz: 165, uid: a.uid)
            let keyB = GearLayoutConfig.displayKey(name: b.name, refreshHz: 165, uid: b.uid)
            var second = SyncProfileStore.loadGearLayout(forDisplayKey: keyB, from: gear)
            #expect(!second.hasConfirmedJudgmentLine && second.calibratedCaptureZeroBiasMs == nil)
            second.judgmentLineY = 0.71
            second.isJudgmentLineConfirmed = true
            second.calibratedDisplayKey = keyB
            second.calibratedCaptureZeroBiasMs = -5.2
            try SyncProfileStore.saveGearLayout(second, to: gear)
            let all = try SyncProfileStore.upsertProfile(profile(b.uid, timing: 4), at: profiles)
            #expect(all.count == 2 && Set(all.map(\.id)).count == 2)
            #expect(SyncProfileStore.loadGearLayout(forDisplayKey: keyB, from: gear).calibratedCaptureZeroBiasMs == -5.2)
            second.clearCalibrationPreservingJudgmentLine()
            try SyncProfileStore.saveGearLayout(second, to: gear)
            #expect(SyncProfileStore.loadGearLayout(forDisplayKey: keyA, from: gear).calibratedCaptureZeroBiasMs == 2.037)
            #expect(recommendation(a.uid, from: profiles).suggestedJudgmentTiming == 18)
            #expect(recommendation(b.uid, from: profiles).suggestedJudgmentTiming == 4)
        }
    }
}
