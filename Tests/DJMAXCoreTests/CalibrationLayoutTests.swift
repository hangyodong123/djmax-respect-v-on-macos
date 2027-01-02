import Foundation
import Testing
@testable import DJMAXCore
@testable import DJMAXLauncher

@Suite("Calibration layout transitions")
struct CalibrationLayoutTests {
    @MainActor
    @Test func changingLaneMappingDiscardsStaleRoundAndReport() throws {
        let hardware = HardwareProfile(chipName: "Test", memoryGB: 16, logicalCores: 8,
            isProOrHigherChip: true, displayName: "Simulated", displayMaxRefreshHz: 165,
            isLowPowerMode: false, displayUID: "test-layout")
        let vm = SyncCalibratorViewModel(hardware: hardware, audioTelemetry: nil, activeBufferFrames: 64,
                                         onProfilesChanged: { _ in Issue.record("Unexpected profile write") })
        vm.layout = GearLayoutConfig(calibratedCaptureZeroBiasMs: 1, calibratedDisplayKey: vm.currentDisplayKey)
        var notes: [NoteArrivalEvent] = []
        var keys: [LaneKeyPressEvent] = []
        for i in 0..<160 {
            let t = 1 + Double(i) * 0.22 + Double(i % 7) * 0.013
            notes.append(NoteArrivalEvent(lane: i % 4, arrivalTimeSec: t, scrollSpeedPxPerSec: 1200, observations: 8, fitResidualPx: 0.5))
            keys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: t - 0.001, isDown: true))
            keys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: t + 0.05, isDown: false))
        }
        let report = SyncEstimator.analyze(arrivals: notes, keyEvents: keys, currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: 1, expectedLaneCount: 4, captureAverageFPS: 120, baselineCIHalfWidthMs: 1)
        try #require(report.isEligibleForAutoCenter)
        vm.lastReportEnvironment = vm.currentEnvironmentSnapshot
        vm.lastReport = report
        vm.addAutoCenterSampleKeepingTiming(errorMs: 0, suggestedTiming: 0, fromReport: report)
        vm.lastReport = report
        vm.layout.judgmentWindow = .hard
        try #require(vm.autoCenterRounds.count == 1)
        vm.layout.laneKeyCodes.swapAt(0, 1)
        #expect(vm.autoCenterRounds.isEmpty)
        #expect(vm.lastReport == nil)
        #expect(vm.roundsEnvironment == nil)
        #expect(vm.hasLockedZeroBaseline)
    }
}
