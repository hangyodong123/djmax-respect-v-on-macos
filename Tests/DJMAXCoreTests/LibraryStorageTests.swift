import Foundation
import Testing
@testable import DJMAXCore

@Suite("Steam library link changes")
struct LibraryStorageTests {
    private let fm = FileManager.default

    @Test func customBottleOwnsItsDefaultLibrary() throws {
        let root = fm.temporaryDirectory.appendingPathComponent("Sample Bottle")
        let expected = BottleManager.internalSteamLibrary(in: root).path
        #expect(LauncherConfig(bottleRootPath: root.path).steamLibraryPath == expected)
        let data = try JSONEncoder().encode(["bottleRootPath": root.path])
        let legacy = try JSONDecoder().decode(LauncherConfig.self, from: data)
        #expect(legacy.steamLibraryPath == expected)
        let external = LauncherConfig(bottleRootPath: root.path, steamLibraryPath: "/Volumes/Games/steamapps")
        let saved = try JSONEncoder().encode(external)
        #expect(try JSONDecoder().decode(LauncherConfig.self, from: saved) == external)
        #expect(LauncherConfig().steamLibraryPath == LauncherPaths.defaultSteamLibraryURL.path)
    }

    private func withLibrary(_ test: (URL, URL, URL) throws -> Void) throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let bottle = root.appendingPathComponent("Bottle")
        let apps = bottle.appendingPathComponent("drive_c/Program Files (x86)/Steam/steamapps")
        let external = root.appendingPathComponent("SSD")
        _ = try BottleManager.configureSteamLibraryStorage(bottleURL: bottle, targetSteamLibraryPath: external.path)
        try test(bottle, apps, external)
    }

    @Test func rejectCycleThroughCurrentLink() throws {
        try withLibrary { bottle, apps, external in
            let nested = apps.appendingPathComponent("DJMAXSteamApps")
            #expect(throws: (any Error).self) {
                _ = try BottleManager.configureSteamLibraryStorage(bottleURL: bottle, targetSteamLibraryPath: nested.path)
            }
            let destination = try fm.destinationOfSymbolicLink(atPath: apps.path)
            #expect(destination == external.resolvingSymlinksInPath().path)
            #expect(!fm.fileExists(atPath: external.appendingPathComponent("DJMAXSteamApps").path))
        }
    }

    private enum Failure: Error { case configWrite }

    @Test func rollbackBothDirectionsAndKeepGameFiles() throws {
        try withLibrary { bottle, apps, external in
            let game = external.appendingPathComponent("game")
            try Data([42]).write(to: game)
            let other = external.deletingLastPathComponent().appendingPathComponent("other")
            for destination in [apps, other] {
                #expect(throws: Failure.configWrite) {
                    _ = try BottleManager.configureSteamLibraryStorage(
                        bottleURL: bottle, targetSteamLibraryPath: destination.path
                    ) { throw Failure.configWrite }
                }
                let data = try Data(contentsOf: apps.appendingPathComponent("game"))
                #expect(data == Data([42]))
            }
            _ = try BottleManager.configureSteamLibraryStorage(bottleURL: bottle, targetSteamLibraryPath: apps.path)
            #expect(throws: Failure.configWrite) {
                _ = try BottleManager.configureSteamLibraryStorage(
                    bottleURL: bottle, targetSteamLibraryPath: external.path
                ) { throw Failure.configWrite }
            }
            let attrs = try fm.attributesOfItem(atPath: apps.path)
            let files = try fm.contentsOfDirectory(atPath: apps.deletingLastPathComponent().path)
            #expect(attrs[.type] as? FileAttributeType == .typeDirectory)
            #expect(files == ["steamapps"])
            #expect(fm.fileExists(atPath: game.path))
        }
    }

    @Test func noLinkRemainsAfterFailedFirstSave() throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let bottle = root.appendingPathComponent("prefix")
        let apps = BottleManager.internalSteamLibrary(in: bottle)
        #expect(throws: Failure.configWrite) {
            _ = try BottleManager.configureSteamLibraryStorage(
                bottleURL: bottle, targetSteamLibraryPath: root.appendingPathComponent("SSD").path
            ) { throw Failure.configWrite }
        }
        #expect(try fm.contentsOfDirectory(atPath: apps.deletingLastPathComponent().path).isEmpty)
    }
}
