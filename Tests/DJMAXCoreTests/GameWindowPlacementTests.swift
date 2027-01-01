import CoreGraphics
import Foundation
import Testing
@testable import DJMAXCore

@Suite("Game window placement at launch")
struct GameWindowPlacementTests {
    let primary = CGRect(x: 0, y: 0, width: 1920, height: 1080)

    @Test("Center visible title bar and client together, independent of the restored position")
    func primaryPlacement() {
        for origin in [CGPoint(x: 56, y: 247), CGPoint(x: 640, y: 0), CGPoint(x: 320, y: 164)] {
            let window = CGRect(origin: origin, size: CGSize(width: 1280, height: 752))
            #expect(GameWindowPlacement.target(for: window, screens: [primary]) == CGPoint(x: 320, y: 164))
        }
    }

    @Test("Keep the dominant display, including negative coordinates and screens above or below")
    func otherDisplays() {
        let window = CGRect(x: -1040, y: 40, width: 1280, height: 752)
        let left = CGRect(x: -1600, y: 180, width: 1600, height: 900)
        let upper = CGRect(x: 0, y: 1080, width: 2560, height: 1440)
        let lower = CGRect(x: 0, y: -900, width: 1440, height: 900)
        let screens = [primary, left, upper, lower]
        #expect(GameWindowPlacement.target(for: window, screens: screens) == CGPoint(x: -1440, y: 74))
        #expect(GameWindowPlacement.target(for: window.offsetBy(dx: 1080, dy: -1200), screens: screens) == CGPoint(x: 640, y: -1096))
        #expect(GameWindowPlacement.target(for: window.offsetBy(dx: 1080, dy: 1060), screens: screens) == CGPoint(x: 80, y: 1154))
    }

    @Test("Do not move a fullscreen or oversized window or guess when displays are unavailable")
    func ignoreFullscreen() {
        for window in [primary, CGRect.zero, CGRect(x: 0, y: 0, width: 1920, height: 1112),
                       CGRect(x: 23, y: 0, width: 1440, height: 1080)] {
            #expect(GameWindowPlacement.target(for: window, screens: [primary]) == nil)
        }
        #expect(GameWindowPlacement.target(for: primary, screens: []) == nil)
    }

    @Test("Reject other PIDs, overlays, small dialogs and ambiguous game windows")
    func selection() {
        func metadata(_ id: UInt32, pid: Int32 = 45, layer: Int = 0, width: CGFloat = 1280) -> [String: Any] {
            let frame = CGRect(x: 56, y: 247, width: width, height: 752)
            return ["kCGWindowOwnerPID": NSNumber(value: pid), "kCGWindowNumber": NSNumber(value: id),
                    "kCGWindowLayer": layer, "kCGWindowBounds": frame.dictionaryRepresentation]
        }
        let others = [metadata(1, pid: 46), metadata(2, layer: 5), metadata(3, width: 400)]
        #expect(GameWindowPlacement.window(pid: 45, in: others) == nil)
        #expect(GameWindowPlacement.window(pid: 45, in: others + [metadata(4)])?.id == 4)
        #expect(GameWindowPlacement.window(pid: 45, in: [metadata(4), metadata(5)]) == nil)
    }

    @Test("Existing settings enable centering without changing the user's HUD preference")
    func configCompatibility() throws {
        for hud in [true, false] {
            let old = Data("{\"showMetalHUD\":\(hud),\"borderlessWindowed\":false}".utf8)
            var config = try JSONDecoder().decode(LauncherConfig.self, from: old)
            #expect(config.centerGameWindowOnLaunch)
            #expect(config.showMetalHUD == hud)
            #expect(!config.borderlessWindowed)
            config.centerGameWindowOnLaunch = false
            let restored = try JSONDecoder().decode(LauncherConfig.self, from: JSONEncoder().encode(config))
            #expect(!restored.centerGameWindowOnLaunch)
            #expect(restored.showMetalHUD == hud)
        }
    }
}
