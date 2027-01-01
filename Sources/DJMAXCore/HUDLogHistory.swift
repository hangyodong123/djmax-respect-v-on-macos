import Darwin
import Foundation

/// Rotate only at the start of a fresh Steam session. The running Steam client
/// and Wine children may still have an inherited descriptor on a reused session.
package enum HUDLogHistory {
    package static let previousLimit = 5

    package static func directory(for latest: URL) -> URL {
        latest.deletingLastPathComponent().appendingPathComponent("HUD-History", isDirectory: true)
    }

    private static func metadata(_ url: URL) -> stat? {
        var data = stat()
        guard lstat(url.path, &data) == 0 else { return nil }
        return data
    }

    /// Only consider our own regular files. Do not follow user-created links,
    /// or prune a different log that happens to be stored in the same folder.
    package static func previous(for latest: URL) -> [URL] {
        let dir = directory(for: latest)
        guard let info = metadata(dir), info.st_mode & S_IFMT == S_IFDIR,
              let files = try? FileManager.default.contentsOfDirectory(
                  at: dir, includingPropertiesForKeys: nil
              ) else { return [] }
        return files.filter { url in
            let name = url.lastPathComponent
            guard name.hasPrefix("hud-"), name.hasSuffix(".log"),
                  name.count == 4 + 20 + 1 + 36 + 4,
                  UInt64(name.dropFirst(4).prefix(20)) != nil,
                  name.dropFirst(24).first == "-",
                  UUID(uuidString: String(name.dropFirst(25).prefix(36))) != nil,
                  let info = metadata(url) else { return false }
            return info.st_mode & S_IFMT == S_IFREG
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private static func archive(_ latest: URL) throws {
        let dir = directory(for: latest)
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        guard let info = metadata(dir), info.st_mode & S_IFMT == S_IFDIR else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let timestamp = String(format: "%020llu", UInt64(Date().timeIntervalSince1970 * 1_000_000))
        let destination = dir.appendingPathComponent("hud-\(timestamp)-\(UUID().uuidString).log")
        try fm.moveItem(at: latest, to: destination)
        for old in previous(for: latest).dropFirst(previousLimit) {
            try? fm.removeItem(at: old)
        }
    }

    static func openLog(at latest: URL, reuseExistingSession: Bool) -> FileHandle? {
        do {
            try FileManager.default.createDirectory(at: latest.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            if let info = metadata(latest) {
                guard info.st_mode & S_IFMT == S_IFREG else { return nil }
                if !reuseExistingSession && info.st_size > 0 { try archive(latest) }
            }
        } catch {
            // A failed archive must never cause the old HUD data to be truncated.
            fputs("[HUD] 이전 기록을 이동하지 못해 기존 파일에 이어 씁니다.\n", stderr)
        }
        let fd = Darwin.open(latest.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }
}
