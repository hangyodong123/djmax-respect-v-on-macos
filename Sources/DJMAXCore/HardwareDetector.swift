import Foundation
import AppKit

public struct HardwareProfile: Codable, Sendable, Equatable {
    public let chipName: String
    public let memoryGB: Int
    public let logicalCores: Int
    public let isProOrHigherChip: Bool
    public let displayName: String
    public let displayMaxRefreshHz: Int
    public let isLowPowerMode: Bool

    /// Short human-readable summary shown in the launcher header.
    public var summaryText: String {
        "\(chipName) · \(memoryGB)GB RAM · \(displayName) (\(displayMaxRefreshHz)Hz)"
    }

    /// Optimal target refresh rate snapped cleanly to the connected display's native capability.
    public var recommendedRefreshRate: Int {
        if displayMaxRefreshHz >= 140 {
            return displayMaxRefreshHz
        } else if displayMaxRefreshHz >= 118 {
            return 120
        } else {
            return 60
        }
    }
}

public struct HardwareDetector {
    @MainActor
    public static func detectCurrentMac() -> HardwareProfile {
        let chip = querySysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        let memBytes = ProcessInfo.processInfo.physicalMemory
        let memGB = Int((Double(memBytes) / (1024.0 * 1024.0 * 1024.0)).rounded())
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

        let upperChip = chip.uppercased()
        let isProOrHigher = upperChip.contains("PRO")
            || upperChip.contains("MAX")
            || upperChip.contains("ULTRA")

        let screen = NSScreen.main ?? NSScreen.screens.first
        let maxFPS = max(screen?.maximumFramesPerSecond ?? 60, 60)
        let screenName = screen?.localizedName ?? "내장 디스플레이"

        return HardwareProfile(
            chipName: chip,
            memoryGB: memGB,
            logicalCores: cores,
            isProOrHigherChip: isProOrHigher,
            displayName: screenName,
            displayMaxRefreshHz: maxFPS,
            isLowPowerMode: lowPower
        )
    }

    /// Maps a CoreGraphics window rect (top-left origin on primary screen, as returned by `SCWindow.frame`)
    /// to the index of the AppKit `NSScreen` containing the largest portion of that window.
    public static func matchDisplayIndex(
        windowFrameCG: CGRect,
        screenFramesAppKit: [CGRect],
        primaryHeight: Double
    ) -> Int? {
        guard !screenFramesAppKit.isEmpty else { return nil }
        var bestIdx: Int?
        var bestArea = 0.0
        for (idx, sf) in screenFramesAppKit.enumerated() {
            let cgRect = CGRect(
                x: sf.origin.x,
                y: primaryHeight - sf.origin.y - sf.height,
                width: sf.width,
                height: sf.height
            )
            let inter = cgRect.intersection(windowFrameCG)
            if !inter.isNull && !inter.isEmpty {
                let area = Double(inter.width * inter.height)
                if area > bestArea {
                    bestArea = area
                    bestIdx = idx
                }
            }
        }
        if let bestIdx { return bestIdx }
        // Fallback: nearest screen center if window is barely off-screen
        let winCenter = CGPoint(x: windowFrameCG.midX, y: windowFrameCG.midY)
        var nearestIdx = 0
        var nearestDistSq = Double.greatestFiniteMagnitude
        for (idx, sf) in screenFramesAppKit.enumerated() {
            let cgMidX = sf.midX
            let cgMidY = primaryHeight - sf.origin.y - sf.height * 0.5
            let dx = Double(winCenter.x - cgMidX)
            let dy = Double(winCenter.y - cgMidY)
            let dSq = dx * dx + dy * dy
            if dSq < nearestDistSq {
                nearestDistSq = dSq
                nearestIdx = idx
            }
        }
        return nearestIdx
    }

    /// Resolves the exact display name and refresh rate hosting a given CoreGraphics window rect (e.g. `SCWindow.frame`).
    @MainActor
    public static func displayInfo(forWindowFrameCG windowFrameCG: CGRect) -> (name: String, maxRefreshHz: Int)? {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return nil }
        let frames = screens.map(\.frame)
        guard let idx = matchDisplayIndex(
            windowFrameCG: windowFrameCG,
            screenFramesAppKit: frames,
            primaryHeight: Double(primary.frame.height)
        ) else { return nil }
        let s = screens[idx]
        return (name: s.localizedName, maxRefreshHz: max(s.maximumFramesPerSecond, 60))
    }

    /// Headless / CLI-safe detection when NSApplication main screen isn't active.
    public static func detectHeadless() -> HardwareProfile {
        let chip = querySysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        let memBytes = ProcessInfo.processInfo.physicalMemory
        let memGB = Int((Double(memBytes) / (1024.0 * 1024.0 * 1024.0)).rounded())
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let upperChip = chip.uppercased()
        let isProOrHigher = upperChip.contains("PRO")
            || upperChip.contains("MAX")
            || upperChip.contains("ULTRA")

        return HardwareProfile(
            chipName: chip,
            memoryGB: memGB,
            logicalCores: cores,
            isProOrHigherChip: isProOrHigher,
            displayName: isProOrHigher ? "ProMotion 디스플레이" : "내장 디스플레이",
            displayMaxRefreshHz: isProOrHigher ? 120 : 60,
            isLowPowerMode: lowPower
        )
    }

    private static func querySysctlString(_ name: String) -> String? {
        var size: Int = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else {
            return nil
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else {
            return nil
        }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
