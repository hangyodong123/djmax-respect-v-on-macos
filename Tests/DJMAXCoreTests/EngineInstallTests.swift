import Foundation
import Testing
@testable import DJMAXCore

@Suite("Engine installation and rollback")
struct EngineInstallTests {
    private let fm = FileManager.default
    private enum Failure: Error { case manifest }

    private func fixture() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func makeEngine(_ dir: URL, version: String, server: String? = "echo Wine >&2") throws {
        try fm.createDirectory(at: dir.appendingPathComponent("bin"), withIntermediateDirectories: true)
        func executable(_ name: String, _ script: String) throws {
            let file = dir.appendingPathComponent("bin/\(name)")
            try "#!/bin/sh\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        try executable("wine", "echo \(version)")
        if let server { try executable("wineserver", server) }
    }

    @Test func rejectsIncompleteOrBrokenEngine() throws {
        let root = try fixture()
        defer { try? fm.removeItem(at: root) }
        let current = root.appendingPathComponent("current")
        let staged = root.appendingPathComponent("incoming")
        try makeEngine(current, version: "existing")
        try makeEngine(staged, version: "new", server: nil)
        #expect(EngineManager.locateWineBinary(in: staged) == nil)
        #expect(throws: EngineManagerError.self) {
            try EngineManager.installExtractedEngine(staged, into: current) { Issue.record("Unexpected commit") }
        }
        let server = staged.appendingPathComponent("bin/wineserver")
        try fm.createDirectory(at: server, withIntermediateDirectories: false)
        #expect(EngineManager.locateWineBinary(in: staged) == nil)
        try fm.removeItem(at: server)
        try makeEngine(staged, version: "new", server: "echo failed >&2; exit 1")
        #expect(throws: EngineManagerError.self) { try EngineManager.validatedWineVersion(in: staged) }
        #expect(try EngineManager.validatedWineVersion(in: current) == "existing")
    }

    @Test(arguments: [false, true])
    func rollbackWhenManifestWriteFails(replacing: Bool) throws {
        let root = try fixture()
        defer { try? fm.removeItem(at: root) }
        let current = root.appendingPathComponent("current")
        let staged = root.appendingPathComponent("incoming")
        if replacing { try makeEngine(current, version: "existing") }
        try makeEngine(staged, version: "new")
        #expect(throws: Failure.manifest) {
            try EngineManager.installExtractedEngine(staged, into: current) {
                #expect(try EngineManager.validatedWineVersion(in: current) == "new")
                throw Failure.manifest
            }
        }
        if replacing {
            #expect(try EngineManager.validatedWineVersion(in: current) == "existing")
        } else {
            #expect(!fm.fileExists(atPath: current.path))
        }
        #expect(try !fm.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".backup-") })
    }

    @Test func installAndReplace() throws {
        let root = try fixture()
        defer { try? fm.removeItem(at: root) }
        let current = root.appendingPathComponent("current")
        let staged = root.appendingPathComponent("incoming")
        for version in ["initial", "updated"] {
            try makeEngine(staged, version: version)
            try EngineManager.installExtractedEngine(staged, into: current) {}
            #expect(EngineManager.locateWineBinary(in: current) == current.appendingPathComponent("bin/wine").path)
            #expect(try EngineManager.validatedWineVersion(in: current) == version)
            #expect(try fm.contentsOfDirectory(atPath: root.path) == ["current"])
        }
    }
}
