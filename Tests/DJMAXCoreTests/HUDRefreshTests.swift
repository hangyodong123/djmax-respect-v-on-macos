import Foundation
import Testing
@testable import DJMAXCore

@Suite("Metal HUD refresh intervals")
struct HUDRefreshTests {
    @Test("165 Hz uses observed pairs only, with GPU time from the same sample")
    func thresholds() throws {
        let log = """
        wine[21:1] metal-HUD: 1,50,20,12.11,8.0,12.12,0.4,18.18,6.06
        wine[22:2] metal-HUD: 4,50,20,100.0,7.0
        wine[21:3] metal-HUD: 100,50,20,2.20,9.0,14.17,0.65
        """
        let report = try #require(MetalHUDReportParser.parse(text: log, pidFilter: "21", refreshHz: 165))
        let summary = try #require(report.refreshSummary)
        #expect(report.collectedSamples == 5 && report.missingFrameHoles == 96)
        #expect(summary.atLeastTwo == 3 && summary.atLeastThree == 1 && summary.longWithGPUAtLeastOne == 1)
        #expect(MetalHUDReportParser.parse(text: log, takeLastLines: 1, refreshHz: 165)?.refreshSummary?.atLeastTwo == 1)
        #expect(MetalHUDReportParser.parse(text: log)?.refreshSummary == nil)
    }

    @Test("Round each threshold to HUD precision independently")
    func roundThresholds() throws {
        let log = "metal-HUD: 1,50,20,16.66,1,16.67,1,25.00,8.33"
        let summary = try #require(MetalHUDReportParser.parse(text: log, refreshHz: 120)?.refreshSummary)
        #expect(summary.onePeriodMs == 8.33 && summary.twoPeriodsMs == 16.67 && summary.threePeriodsMs == 25)
        #expect(summary.atLeastTwo == 2 && summary.atLeastThree == 1 && summary.longWithGPUAtLeastOne == 1)
    }

    @Test("Reject empty columns, broken sample sequences and overflowing frame numbers")
    func invalidRows() throws {
        let log = """
        metal-HUD: 1,50,20,17.0,1.0
        metal-HUD: 2,50,20,,,17.0,1.0
        metal-HUD: 2,50,20,18.0,0.4
        metal-HUD: \(Int.max),50,20,21.0,0.9
        """
        let report = try #require(MetalHUDReportParser.parse(text: log, refreshHz: 165))
        #expect(report.malformedLineCount == 2 && report.longestConsecutive16_67ms == 1)
        #expect(report.refreshSummary?.atLeastTwo == 2)
    }
}
