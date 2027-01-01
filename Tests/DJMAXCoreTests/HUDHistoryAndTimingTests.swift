import Foundation
import Testing
@testable import DJMAXCore

@Suite("HUD session history")
struct HUDHistoryTests {
    private func withLog(_ test: (URL, URL) throws -> Void) throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let latest = tmp.appendingPathComponent("last-hud-session.log")
        try test(latest, HUDLogHistory.directory(for: latest))
    }

    private func write(_ text: String, to url: URL, reuse: Bool = false) throws {
        let file = try #require(BottleManager.openHUDLogFileHandle(at: url, reuseExistingSession: reuse))
        try file.write(contentsOf: Data(text.utf8))
        try file.close()
    }

    @Test func newestFiveAndCurrent() throws {
        try withLog { latest, dir in
            let fm = FileManager.default
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let unrelated = dir.appendingPathComponent("hud-other.log")
            try Data("user".utf8).write(to: unrelated)
            let link = dir.appendingPathComponent("hud-00000000000000000000-\(UUID().uuidString).log")
            try fm.createSymbolicLink(at: link, withDestinationURL: unrelated)
            for i in 0...7 { try write("raw \(i)", to: latest) }
            let originals = try HUDLogHistory.previous(for: latest).map { try String(contentsOf: $0, encoding: .utf8) }
            #expect(originals == ["raw 6", "raw 5", "raw 4", "raw 3", "raw 2"])
            #expect(try String(contentsOf: latest, encoding: .utf8) == "raw 7")
            #expect(try String(contentsOf: link, encoding: .utf8) == "user")
            #expect(try fm.contentsOfDirectory(atPath: dir.path).count == 7)
        }
    }

    @Test func steamChildAndReusedSession() throws {
        try withLog { latest, _ in
            try write("", to: latest)
            let stream = try #require(BottleManager.openHUDLogFileHandle(at: latest, reuseExistingSession: false))
            let child = Process()
            child.executableURL = URL(fileURLWithPath: "/usr/bin/printf")
            child.arguments = ["frame1"]
            child.standardOutput = stream
            try child.run()
            child.waitUntilExit()
            #expect(child.terminationStatus == 0)
            try write("frame2", to: latest, reuse: true)
            try stream.write(contentsOf: Data("frame3".utf8))
            try stream.close()
            #expect(HUDLogHistory.previous(for: latest).isEmpty)
            try write("new", to: latest)
            let old = try #require(HUDLogHistory.previous(for: latest).first)
            #expect(try String(contentsOf: old, encoding: .utf8) == "frame1frame2frame3")
        }
    }

    @Test func failedRotationDoesNotTruncateOrRedirect() throws {
        try withLog { latest, dir in
            try write("first", to: latest)
            try Data("blocked".utf8).write(to: dir)
            try write("second", to: latest)
            #expect(try String(contentsOf: latest, encoding: .utf8) == "firstsecond")
            #expect(try String(contentsOf: dir, encoding: .utf8) == "blocked")
            let link = latest.appendingPathExtension("link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: latest)
            #expect(BottleManager.openHUDLogFileHandle(at: link, reuseExistingSession: false) == nil)
        }
    }

    @Test func minuteComparisonWorksAcrossBatchesAndExcludesOtherProcesses() throws {
        func line(_ time: String, _ pid: Int, _ start: Int, _ gaps: [Int]) -> String {
            let values = gaps.map { "\($0),0.45" }.joined(separator: ",")
            return "2027-01-01 \(time) wine[\(pid):9] metal-HUD: \(start),100,200,\(values)"
        }
        let raw = [
            line("12:00:00.040", 2, 0, [10,10,20]),
            line("12:00:00.100", 2, 3, [10,10,10,10,10,10]),
            line("12:00:15.100", 2, 9, Array(repeating: 10, count: 10)),
            line("12:00:30.020", 2, 19, [20]),
            line("12:00:45.090", 3, 0, [15,15,15,15,15,15])
        ].joined(separator: "\n")
        #expect(MetalHUDReportParser.parse(text: raw, compareMinutes: true)?.minuteSummary == nil)
        #expect(MetalHUDReportParser.parse(text: raw, pidFilter: "2")?.minuteSummary == nil)
        let report = MetalHUDReportParser.parse(text: raw, pidFilter: "2", refreshHz: 50, compareMinutes: true)
        let summary = try #require(report?.minuteSummary)
        let target = summary.counts(minuteStart: true)
        let controls = summary.counts(minuteStart: false)
        #expect(target.total == 1 && target.long == 1)
        #expect(controls.total == 1 && controls.long == 0)
        #expect(target.onePeriod == 1 && controls.onePeriod == 0)
    }
}

@Suite("Unmeasured audio output")
struct AudioTimingChoicesTests {
    private let headphones = DeviceSyncProfile(
        audioDeviceName: "Headphones", audioDeviceUID: "A", latencyModelVersion: 2,
        displayName: "Monitor", displayRefreshHz: 165,
        measuredAudioLatencyMs: 5.375, judgmentTiming: 18, isBaselineVerified: true
    )

    private func resolve(_ profiles: [DeviceSyncProfile], uid: String = "B", name: String = "Speaker",
                         known: Bool = true) -> DeviceSyncRecommendation {
        SyncProfileStore.resolveRecommendation(
            profiles: profiles, audioDeviceName: name, audioDeviceUID: uid,
            currentAudioLatencyMs: 19.2916667, isAudioLatencyKnown: known,
            displayName: "Monitor", displayRefreshHz: 165
        )
    }

    @Test func offerBothThenPreferExact() throws {
        let rec = resolve([headphones])
        let choices = try #require(rec.optionsForNewOutput(name: "Speaker", uid: "B"))
        #expect(choices.original == 18 && choices.converted == 4)
        #expect(abs(choices.deltaMs - 13.916667) < 0.001)
        #expect(!choices.isProvisional)
        let speaker = DeviceSyncProfile(
            audioDeviceName: "Speaker", audioDeviceUID: "B", latencyModelVersion: 2,
            displayName: "Monitor", displayRefreshHz: 165,
            measuredAudioLatencyMs: 19.2916667, judgmentTiming: 18, isBaselineVerified: true
        )
        let saved = resolve([headphones, speaker])
        #expect(saved == .exactSaved(speaker))
        #expect(saved.optionsForNewOutput(name: "Speaker", uid: "B") == nil)
    }

    @Test func preserveBufferChangesAndDistinguishOutputs() {
        let buffer = resolve([headphones], uid: "A", name: "Headphones")
        #expect(buffer.suggestedJudgmentTiming == 4)
        #expect(buffer.optionsForNewOutput(name: "Headphones", uid: "A") == nil)
        let other = resolve([headphones], name: "Headphones")
        #expect(other.optionsForNewOutput(name: "Headphones", uid: "B") != nil)
        #expect(other.optionsForNewOutput(name: "Headphones", uid: nil) == nil)
        #expect(resolve([], known: false).optionsForNewOutput(name: "Speaker", uid: "B") == nil)
        #expect(resolve([headphones], known: false).optionsForNewOutput(name: "Speaker", uid: "B") == nil)
        let legacy = DeviceSyncProfile(
            audioDeviceName: "Headphones", displayName: "Monitor", displayRefreshHz: 165,
            measuredAudioLatencyMs: 5.375, judgmentTiming: 18
        )
        #expect(resolve([legacy]).optionsForNewOutput(name: "Speaker", uid: "B")?.isProvisional == true)
    }
}
