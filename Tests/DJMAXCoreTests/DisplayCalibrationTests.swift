import Testing
import Foundation
@testable import DJMAXCore

@Suite("Per-display calibration")
struct DisplayCalibrationTests {
    private let desktop = GearLayoutConfig.displayKey(name: "BenQ EX2710S", refreshHz: 165)
    private let laptop = GearLayoutConfig.displayKey(name: "Built-in", refreshHz: 120)

    private var legacy: GearLayoutConfig {
        GearLayoutConfig(
            judgmentLineY: 0.702, calibratedCaptureZeroBiasMs: 2.037,
            calibratedJudgmentLineY: 0.702, calibratedDisplayKey: desktop,
            calibratedWindowAspect: 1280.0 / 752, isConfigured: true,
            calibratedEnvSignature: desktop + "|fps0|1280x752",
            calibratedCaptureZeroBiasCIHalfWidthMs: 2.375, calibratedZeroBiasManualLock: false
        )
    }

    private func withStore(_ original: GearLayoutConfig, _ test: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("sync-gear-layout.json")
        try JSONEncoder().encode(original).write(to: file)
        try test(file)
    }

    @Test("Opening the laptop first preserves all legacy desktop fields on save and reset")
    func migrateAndReset() throws {
        try withStore(legacy) { file in
            let original = try Data(contentsOf: file)
            var builtIn = SyncProfileStore.loadGearLayout(forDisplayKey: laptop, from: file)
            #expect(builtIn.calibratedCaptureZeroBiasMs == nil)
            #expect(builtIn.calibratedEnvSignature == nil)
            #expect(!builtIn.hasConfirmedJudgmentLine)
            #expect(try Data(contentsOf: file) == original)

            builtIn.judgmentLineY = 0.715
            builtIn.isJudgmentLineConfirmed = true
            builtIn.calibratedJudgmentLineY = builtIn.judgmentLineY
            builtIn.calibratedDisplayKey = laptop
            builtIn.calibratedCaptureZeroBiasMs = -4.75
            builtIn.calibratedEnvSignature = laptop + "|fps0|1440x900"
            builtIn.calibratedZeroBiasManualLock = true
            try SyncProfileStore.saveGearLayout(builtIn, to: file)

            var restored = SyncProfileStore.loadGearLayout(forDisplayKey: laptop, from: file)
            #expect(restored.calibratedCaptureZeroBiasMs == -4.75)
            #expect(restored.calibratedZeroBiasManualLock == true)
            #expect(restored.calibratedCaptureZeroBiasCIHalfWidthMs == nil)
            restored.clearCalibrationPreservingJudgmentLine()
            try SyncProfileStore.saveGearLayout(restored, to: file)

            let cleared = SyncProfileStore.loadGearLayout(forDisplayKey: laptop, from: file)
            #expect(cleared.calibratedCaptureZeroBiasMs == nil)
            #expect(cleared.hasConfirmedJudgmentLine && cleared.judgmentLineY == 0.715)
            let saved = SyncProfileStore.loadGearLayout(forDisplayKey: desktop, from: file)
            #expect(saved.calibratedCaptureZeroBiasMs == legacy.calibratedCaptureZeroBiasMs)
            #expect(saved.calibratedCaptureZeroBiasCIHalfWidthMs == legacy.calibratedCaptureZeroBiasCIHalfWidthMs)
            #expect(saved.calibratedWindowAspect == legacy.calibratedWindowAspect)
            #expect(saved.calibratedEnvSignature == legacy.calibratedEnvSignature)
            #expect(saved.calibratedZeroBiasManualLock == false)
            #expect(saved.hasConfirmedJudgmentLine && saved.judgmentLineY == 0.702)
            #expect(saved.calibratedJudgmentLineY == saved.judgmentLineY)
        }
    }

    @Test func invalidNestedCalibrationIsIsolatedFromOtherDisplays() throws {
        try withStore(legacy) { file in
            let other = SyncProfileStore.loadGearLayout(forDisplayKey: laptop, from: file)
            try SyncProfileStore.saveGearLayout(other, to: file)
            let data = try Data(contentsOf: file)
            var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            var records = try #require(json["displayCalibrations"] as? [String: [String: Any]])
            records[laptop]?["ciHalfWidthMs"] = -1.0
            records[laptop]?["biasMs"] = 4.0
            records[laptop]?["confirmed"] = true
            json["displayCalibrations"] = records
            let damaged = try JSONSerialization.data(withJSONObject: json)
            try damaged.write(to: file)
            let invalid = SyncProfileStore.loadGearLayout(forDisplayKey: laptop, from: file)
            #expect(invalid.selectedDisplayKey == laptop)
            #expect(invalid.isValid && !invalid.hasConfirmedJudgmentLine)
            #expect(invalid.calibratedCaptureZeroBiasMs == nil)
            let healthy = SyncProfileStore.loadGearLayout(forDisplayKey: desktop, from: file)
            #expect(healthy.calibratedCaptureZeroBiasMs == legacy.calibratedCaptureZeroBiasMs)
            #expect(try Data(contentsOf: file) == damaged)
        }
    }

    @Test("A second window's stale copy cannot undo a newer save on another screen")
    func mergeOnSave() throws {
        try withStore(legacy) { file in
            var stale = SyncProfileStore.loadGearLayout(forDisplayKey: laptop, from: file)
            var updated = SyncProfileStore.loadGearLayout(forDisplayKey: desktop, from: file)
            updated.calibratedCaptureZeroBiasMs = 3.5
            try SyncProfileStore.saveGearLayout(updated, to: file)
            stale.gearLeft = 0.33
            try SyncProfileStore.saveGearLayout(stale, to: file)
            let saved = SyncProfileStore.loadGearLayout(forDisplayKey: desktop, from: file)
            #expect(saved.calibratedCaptureZeroBiasMs == 3.5)
            #expect(saved.gearLeft == 0.33)
            #expect(SyncProfileStore.loadGearLayout(forDisplayKey: laptop, from: file).calibratedCaptureZeroBiasMs == nil)
        }
    }

    @Test("A legacy environment signature identifies the monitor and refresh rate")
    func signatureFallback() throws {
        var original = legacy
        original.calibratedDisplayKey = nil
        try withStore(original) { file in
            let otherRate = GearLayoutConfig.displayKey(name: "BenQ EX2710S", refreshHz: 60)
            let other = SyncProfileStore.loadGearLayout(forDisplayKey: otherRate, from: file)
            #expect(other.calibratedCaptureZeroBiasMs == nil)
            try SyncProfileStore.saveGearLayout(other, to: file)
            let recovered = SyncProfileStore.loadGearLayout(forDisplayKey: desktop, from: file)
            #expect(recovered.calibratedDisplayKey == desktop)
            #expect(recovered.calibratedCaptureZeroBiasMs == original.calibratedCaptureZeroBiasMs)
        }
    }

    @Test("An unlabelled legacy baseline stays unverified and is never copied after assignment")
    func legacyWithoutIdentity() throws {
        var original = legacy
        original.calibratedDisplayKey = nil
        original.calibratedEnvSignature = nil
        try withStore(original) { file in
            let adopted = SyncProfileStore.loadGearLayout(forDisplayKey: desktop, from: file)
            #expect(adopted.calibratedZeroBiasManualLock == true)
            #expect(adopted.calibratedCaptureZeroBiasMs == original.calibratedCaptureZeroBiasMs)
            try SyncProfileStore.saveGearLayout(adopted, to: file)
            let next = SyncProfileStore.loadGearLayout(forDisplayKey: laptop, from: file)
            #expect(next.calibratedCaptureZeroBiasMs == nil)
            #expect(next.calibratedZeroBiasManualLock == nil)
        }
    }

    @Test("An unreadable store cannot be silently replaced by a new screen")
    func preserveUnreadableStore() throws {
        try withStore(legacy) { file in
            let broken = Data("{".utf8)
            try broken.write(to: file)
            let layout = SyncProfileStore.loadGearLayout(forDisplayKey: laptop, from: file)
            #expect(throws: DecodingError.self) { try SyncProfileStore.saveGearLayout(layout, to: file) }
            #expect(try Data(contentsOf: file) == broken)
        }
    }

    @Test("Reject a cross-display write before touching the original file")
    func rejectMismatchedKey() throws {
        try withStore(legacy) { file in
            let previous = try Data(contentsOf: file)
            var layout = SyncProfileStore.loadGearLayout(forDisplayKey: desktop, from: file)
            layout.calibratedDisplayKey = laptop
            #expect(throws: LiveSyncError.self) { try SyncProfileStore.saveGearLayout(layout, to: file) }
            #expect(try Data(contentsOf: file) == previous)
        }
    }
}
