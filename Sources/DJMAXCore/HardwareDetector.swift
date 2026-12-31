import Foundation
import AppKit
import ColorSync

public struct HardwareProfile: Codable, Sendable, Equatable {
    public let chipName: String
    public let memoryGB: Int
    public let logicalCores: Int
    public let isProOrHigherChip: Bool
    public let displayName: String
    public let displayMaxRefreshHz: Int
    public let isLowPowerMode: Bool
    public var displayUID: String? = nil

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

public struct MonitorIdentity: Sendable, Equatable {
    public let name: String
    public let uid: String?
    public let maxRefreshHz: Int

    // The suffix is only a visual aid. Keys use the full identifier.
    public static func label(name: String, uid: String?) -> String {
        guard let uid else { return name }
        return "\(name) · \(uid.prefix(6))"
    }
}

public struct HardwareDetector {
    @MainActor
    public static func connectedDisplays() -> [MonitorIdentity] {
        displayIdentities(NSScreen.screens)
    }

    @MainActor
    private static func displayIdentities(_ screens: [NSScreen]) -> [MonitorIdentity] {
        let ids = screens.map { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }
        let uuids: [String?] = ids.map { id in
            guard let id, let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
            return CFUUIDCreateString(nil, uuid) as String
        }
        return screens.indices.map { i in
            let screen = screens[i]
            let uid: String?
            if let uuid = uuids[i], uuids.filter({ $0 == uuid }).count == 1 {
                uid = uuid
            } else if let id = ids[i] {
                // Some adapters expose identical EDIDs. Keep simultaneous
                // displays separate even if only a logical port is available.
                uid = "U\(CGDisplayUnitNumber(id))-\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))-\(CGDisplaySerialNumber(id))"
            } else {
                uid = nil
            }
            return MonitorIdentity(name: screen.localizedName, uid: uid, maxRefreshHz: max(screen.maximumFramesPerSecond, 60))
        }
    }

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

        let screens = NSScreen.screens
        let index = NSScreen.main.flatMap { screens.firstIndex(of: $0) } ?? 0
        let display = screens.isEmpty ? nil : displayIdentities(screens)[index]

        return HardwareProfile(
            chipName: chip,
            memoryGB: memGB,
            logicalCores: cores,
            isProOrHigherChip: isProOrHigher,
            displayName: display?.name ?? "내장 디스플레이",
            displayMaxRefreshHz: display?.maxRefreshHz ?? 60,
            isLowPowerMode: lowPower,
            displayUID: display?.uid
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
    public static func displayInfo(forWindowFrameCG windowFrameCG: CGRect) -> MonitorIdentity? {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return nil }
        let frames = screens.map(\.frame)
        guard let idx = matchDisplayIndex(
            windowFrameCG: windowFrameCG,
            screenFramesAppKit: frames,
            primaryHeight: Double(primary.frame.height)
        ) else { return nil }
        return displayIdentities(screens)[idx]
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
