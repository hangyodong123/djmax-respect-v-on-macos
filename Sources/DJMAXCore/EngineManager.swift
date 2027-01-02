import Darwin
import Foundation
import CryptoKit

public struct PrebuiltEngineRelease: Sendable, Equatable {
    public static let defaultRepo = "hangyodong123/djmax-respect-v-on-macos"
    public static let defaultTag = "v0.2.7"
    /// Verified SHA-256 of the published `djmax-mac-engine-v0.2.7.tar.xz` release artifact (with bundled LGPL/MIT notices),
    /// pinned in source so even a compromised release asset + sidecar checksum file cannot pass verification.
    public static let defaultPinnedSHA256 = "1096c1a83f438380309d975617bd9d9a0cd53272669d0617995e6fd146c5e31c"

    public let tag: String
    public let archiveURL: URL
    public let checksumURL: URL
    public let pinnedSHA256: String?

    public static func supportsASIOUpdate(from installedTag: String?) -> Bool {
        installedTag == "v0.2.0" && defaultTag == "v0.2.7"
    }

    public init(tag: String, archiveURL: URL, checksumURL: URL, pinnedSHA256: String? = nil) {
        self.tag = tag
        self.archiveURL = archiveURL
        self.checksumURL = checksumURL
        self.pinnedSHA256 = pinnedSHA256?.lowercased()
    }

    public static func pinned(
        repo: String = defaultRepo,
        tag: String = defaultTag,
        pinnedSHA256: String? = defaultPinnedSHA256
    ) -> PrebuiltEngineRelease {
        let base = "https://github.com/\(repo)/releases/download/\(tag)"
        return PrebuiltEngineRelease(
            tag: tag,
            archiveURL: URL(string: "\(base)/djmax-mac-engine-\(tag).tar.xz")!,
            checksumURL: URL(string: "\(base)/djmax-mac-engine-\(tag).tar.xz.sha256")!,
            pinnedSHA256: (tag == defaultTag && repo == defaultRepo) ? pinnedSHA256 : nil
        )
    }

    public static func parseSHA256Checksum(from text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let token = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? ""
            if token.count == 64, token.allSatisfy({ $0.isHexDigit }) {
                return token.lowercased()
            }
        }
        return nil
    }
}

public struct EngineInstallProgress: Sendable {
    public let phase: String
    public let fraction: Double?

    public init(phase: String, fraction: Double? = nil) {
        self.phase = phase
        self.fraction = fraction
    }
}

public struct EngineStatus: Codable, Sendable, Equatable {
    public let rosettaInstalled: Bool
    public let baselineWineAvailable: Bool
    public let baselineWineVersion: String?
    public let baselineWineBinaryPath: String?
    public let patchedWineAvailable: Bool
    public let patchedWineBinaryPath: String?
    public let supportsGameMenuBar: Bool
    public let prebuiltEngineTag: String?
    public let dxmtAvailable: Bool
    public let dxmtVersion: String?
    public let winemetalIntegrated: Bool
}

public enum EngineManagerError: LocalizedError {
    case wineBinaryNotFound(EngineTrack)
    case installerScriptMissing(String)
    case commandFailed(Int32, String)
    case downloadFailed(String)
    case checksumUnavailable(String)
    case checksumMismatch(expected: String, actual: String)
    case unsafeArchiveEntry(String)
    case rosettaRequired
    case engineInUse
    case unsupportedASIOUpgrade(String)

    public var errorDescription: String? {
        switch self {
        case .wineBinaryNotFound(let track):
            return "\(track.displayName)의 Wine 또는 wineserver 실행 파일을 찾을 수 없습니다. 엔진을 설치해 주세요."
        case .installerScriptMissing(let path):
            return "엔진 설치 스크립트를 찾을 수 없습니다: \(path)"
        case .commandFailed(let code, let output):
            return "명령 실행 실패 (종료 코드 \(code)): \(output)"
        case .downloadFailed(let detail):
            return "엔진 다운로드 실패: \(detail)"
        case .checksumUnavailable(let url):
            return "릴리즈 SHA-256 무결성 검증 파일을 가져오지 못해 안전을 위해 설치를 중단했습니다 (\(url)). 네트워크 상태를 확인한 뒤 다시 시도해 주세요."
        case .checksumMismatch(let expected, let actual):
            return "다운로드 파일 무결성 검증 실패 (SHA-256 불일치: 예상 \(expected.prefix(12))..., 실제 \(actual.prefix(12))...)"
        case .unsafeArchiveEntry(let entry):
            return "압축 파일에 허용되지 않는 경로가 포함되어 설치를 중단했습니다: \(entry)"
        case .rosettaRequired:
            return "Rosetta 2가 필요합니다. 터미널에서 `softwareupdate --install-rosetta --agree-to-license`를 실행한 뒤 다시 시도해 주세요."
        case .engineInUse:
            return "DJMAX와 Wine에서 실행한 Steam을 완전히 종료하고 잠시 후 다시 시도해 주세요."
        case .unsupportedASIOUpgrade(let name):
            return "기존 설치 파일을 확인할 수 없어 업데이트를 중단했습니다 (\(name))."
        }
    }
}

public struct EngineManager {
    /// The local Mac driver can be updated independently of the engine release.
    /// Inspect its capability once during the regular engine check, off the UI path.
    static func supportsGameMenuBar(wineBinaryPath: String) -> Bool {
        let root = URL(fileURLWithPath: wineBinaryPath).deletingLastPathComponent().deletingLastPathComponent()
        let driver = root.appendingPathComponent("lib/wine/x86_64-unix/winemac.so")
        guard let data = try? Data(contentsOf: driver, options: .mappedIfSafe) else { return false }
        return data.range(of: Data("DJMAX_AUTO_HIDE_MENU_BAR\0".utf8)) != nil
    }

    public static func inspectStatus() -> EngineStatus {
        let rosetta = isRosettaAvailable()
        let baselineBin = locateWineBinary(in: LauncherPaths.stockWineRootURL)
        let patchedBin = locateWineBinary(in: LauncherPaths.patchedWineRootURL)
        let wineVer = baselineBin.flatMap { queryWineVersion(binaryPath: $0) }

        let manifestURL = LauncherPaths.enginesRootURL.appendingPathComponent("manifest.json")
        var dxmtVer: String?
        var prebuiltTag: String?
        if let data = try? Data(contentsOf: manifestURL),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            dxmtVer = dict["dxmt_tag"] as? String
            prebuiltTag = dict["engine_release"] as? String
        }

        let winemetalIntegrated: Bool = {
            guard let bin = patchedBin ?? baselineBin else { return false }
            let wineRoot = URL(fileURLWithPath: bin).deletingLastPathComponent().deletingLastPathComponent()
            let unixSO = wineRoot.appendingPathComponent("lib/wine/x86_64-unix/winemetal.so")
            return FileManager.default.isExecutableFile(atPath: unixSO.path)
        }()
        let dxmtExists = winemetalIntegrated || findFile(named: "d3d11.dll", under: LauncherPaths.stockDXMTRootURL) != nil

        return EngineStatus(
            rosettaInstalled: rosetta,
            baselineWineAvailable: baselineBin != nil,
            baselineWineVersion: wineVer,
            baselineWineBinaryPath: baselineBin,
            patchedWineAvailable: patchedBin != nil,
            patchedWineBinaryPath: patchedBin,
            supportsGameMenuBar: patchedBin.map { supportsGameMenuBar(wineBinaryPath: $0) } ?? false,
            prebuiltEngineTag: prebuiltTag,
            dxmtAvailable: dxmtExists,
            dxmtVersion: dxmtVer,
            winemetalIntegrated: winemetalIntegrated
        )
    }

    /// Resolves the Wine binary alongside the actual `EngineTrack` selected (detecting fallback from
    /// `.djmaxPatched` to `.stockBaseline` so callers never inject patched-only flags into a stock engine).
    public static func resolveActiveWineBinaryWithTrack(for track: EngineTrack) throws -> (url: URL, actualTrack: EngineTrack) {
        switch track {
        case .djmaxPatched:
            if let patched = locateWineBinary(in: LauncherPaths.patchedWineRootURL) {
                return (URL(fileURLWithPath: patched), .djmaxPatched)
            }
            // Graceful fallback to baseline if patched engine hasn't been compiled yet
            if let baseline = locateWineBinary(in: LauncherPaths.stockWineRootURL) {
                return (URL(fileURLWithPath: baseline), .stockBaseline)
            }
            throw EngineManagerError.wineBinaryNotFound(track)
        case .stockBaseline:
            if let baseline = locateWineBinary(in: LauncherPaths.stockWineRootURL) {
                return (URL(fileURLWithPath: baseline), .stockBaseline)
            }
            throw EngineManagerError.wineBinaryNotFound(track)
        }
    }

    public static func resolveActiveWineBinary(for track: EngineTrack) throws -> URL {
        try resolveActiveWineBinaryWithTrack(for: track).url
    }

    /// Ensures DXMT v0.81 is properly overlaid as Wine **builtin** DLLs (`x86_64-windows`, `i386-windows`,
    /// executable `x86_64-unix/winemetal.so`) inside the active Wine tree AND mirrored into the Bottle's
    /// `system32`/`syswow64` directories so Windows apps using `LOAD_LIBRARY_SEARCH_SYSTEM32` (like Steam CEF)
    /// always resolve the builtin DXMT PE stubs cleanly.
    public static func injectDXMTIntoBottle(bottleURL: URL, track: EngineTrack) throws -> [String] {
        var logs: [String] = []
        let fm = FileManager.default
        let dxmtRoot: URL = {
            if track == .djmaxPatched,
               fm.fileExists(atPath: LauncherPaths.patchedDXMTRootURL.path) {
                return LauncherPaths.patchedDXMTRootURL
            }
            return LauncherPaths.stockDXMTRootURL
        }()

        let wineBin = try resolveActiveWineBinary(for: track)
        let wineLibDir = wineBin.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lib/wine", isDirectory: true)
        let x64Win = wineLibDir.appendingPathComponent("x86_64-windows", isDirectory: true)
        let i386Win = wineLibDir.appendingPathComponent("i386-windows", isDirectory: true)
        let x64Unix = wineLibDir.appendingPathComponent("x86_64-unix", isDirectory: true)

        if fm.fileExists(atPath: dxmtRoot.path) {
            for dllName in ["winemetal.dll", "d3d11.dll", "dxgi.dll"] {
                if let src = findFile(named: dllName, under: dxmtRoot, pathContains: "x86_64-windows") {
                    let dst = x64Win.appendingPathComponent(dllName)
                    try? fm.removeItem(at: dst)
                    try fm.copyItem(at: src, to: dst)
                }
            }
            for dllName in ["d3d11.dll", "dxgi.dll"] {
                if let src32 = findFile(named: dllName, under: dxmtRoot, pathContains: "i386-windows") {
                    let dst = i386Win.appendingPathComponent(dllName)
                    try? fm.removeItem(at: dst)
                    try fm.copyItem(at: src32, to: dst)
                }
            }
            if let srcSO = findFile(named: "winemetal.so", under: dxmtRoot, pathContains: "x86_64-unix") {
                let dst = x64Unix.appendingPathComponent("winemetal.so")
                try? fm.removeItem(at: dst)
                try fm.copyItem(at: srcSO, to: dst)
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dst.path)
            }
        } else {
            logs.append("[DXMT] 로컬 DXMT 디렉토리가 없어 엔진 내장 builtin DLL을 그대로 사용합니다.")
        }

        ensureBottleSystem32DXMT(bottleURL: bottleURL, wineBin: wineBin)
        logs.append("[DXMT] Wine builtin 엔진 오버레이 및 system32/syswow64 동기화 완료 (d3d11/dxgi/winemetal +x)")
        return logs
    }

    /// Mirrors the active engine's builtin DXMT PE DLLs into `system32` and `syswow64` if missing or stale.
    public static func ensureBottleSystem32DXMT(bottleURL: URL, wineBin: URL) {
        let fm = FileManager.default
        let wineLibDir = wineBin.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lib/wine", isDirectory: true)
        let x64Win = wineLibDir.appendingPathComponent("x86_64-windows", isDirectory: true)
        let i386Win = wineLibDir.appendingPathComponent("i386-windows", isDirectory: true)

        let sys32 = bottleURL.appendingPathComponent("drive_c/windows/system32", isDirectory: true)
        let syswow64 = bottleURL.appendingPathComponent("drive_c/windows/syswow64", isDirectory: true)

        if fm.fileExists(atPath: sys32.path) {
            for dllName in ["winemetal.dll", "d3d11.dll", "dxgi.dll"] {
                let src = x64Win.appendingPathComponent(dllName)
                let dst = sys32.appendingPathComponent(dllName)
                if fm.fileExists(atPath: src.path) {
                    let srcSize = (try? fm.attributesOfItem(atPath: src.path)[.size] as? NSNumber)?.intValue
                    let dstSize = (try? fm.attributesOfItem(atPath: dst.path)[.size] as? NSNumber)?.intValue
                    if !fm.fileExists(atPath: dst.path) || srcSize != dstSize {
                        try? fm.removeItem(at: dst)
                        try? fm.copyItem(at: src, to: dst)
                    }
                }
            }
        }
        if fm.fileExists(atPath: syswow64.path) {
            for dllName in ["d3d11.dll", "dxgi.dll"] {
                let src = i386Win.appendingPathComponent(dllName)
                let dst = syswow64.appendingPathComponent(dllName)
                if fm.fileExists(atPath: src.path) {
                    let srcSize = (try? fm.attributesOfItem(atPath: src.path)[.size] as? NSNumber)?.intValue
                    let dstSize = (try? fm.attributesOfItem(atPath: dst.path)[.size] as? NSNumber)?.intValue
                    if !fm.fileExists(atPath: dst.path) || srcSize != dstSize {
                        try? fm.removeItem(at: dst)
                        try? fm.copyItem(at: src, to: dst)
                    }
                }
            }
        }
    }

    // MARK: - One-Click Prebuilt Engine Installer

    private static func requireIdleLegacyEngine() throws {
        let manifest = LauncherPaths.enginesRootURL.appendingPathComponent("manifest.json")
        let installed = try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any]
        guard PrebuiltEngineRelease.supportsASIOUpdate(from: installed?["engine_release"] as? String) else {
            throw EngineManagerError.unsupportedASIOUpgrade("manifest.json")
        }
        try requireIdleEngine()
    }

    private static func requireIdleEngine() throws {
        if ["wineserver", "steam.exe", "steamwebhelper.exe", "DJMAX RESPECT V.exe"].contains(where: {
            BottleManager.isProcessRunning(matching: $0)
        }) {
            throw EngineManagerError.engineInUse
        }
    }

    // The two official engine archives differ only in the ASIO pair. Keep the
    // existing engine tree and update the registered Bottle copy in the same pass.
    static func updateLegacyASIO(engine: URL, bottle: URL, verifiedEngine: URL,
                                 commit: () throws -> Void = {}) throws {
        let dll = "lib/wine/x86_64-windows/maccoreasio.dll"
        let so = "lib/wine/x86_64-unix/maccoreasio.so"
        let oldDLL = "12e8fe92409b2b6b3ccee9fcd6e5e1a0ea1e7d598eea658fb1e3ab79185a7fd4"
        let oldSO = "b549eda57fe34d28a429df9a60bc8007a36646d5df337b0447045f116d1a9527"
        let systemDLL = bottle.appendingPathComponent("drive_c/windows/system32/maccoreasio.dll")
        var files = [(engine.appendingPathComponent(so), so, oldSO),
                     (engine.appendingPathComponent(dll), dll, oldDLL)]
        let fm = FileManager.default
        if fm.fileExists(atPath: systemDLL.path) || (try? fm.destinationOfSymbolicLink(atPath: systemDLL.path)) != nil {
            files.append((systemDLL, dll, oldDLL))
        }
        var changes: [(url: URL, old: Data, new: Data, mode: Int)] = []
        for (url, relative, legacyHash) in files {
            let source = verifiedEngine.appendingPathComponent(relative)
            let attrs = try fm.attributesOfItem(atPath: url.path)
            guard attrs[.type] as? FileAttributeType == .typeRegular,
                  let size = attrs[.size] as? NSNumber, size.intValue < 2_000_000,
                  let permissions = attrs[.posixPermissions] as? NSNumber else {
                throw EngineManagerError.unsupportedASIOUpgrade(url.lastPathComponent)
            }
            let new = try Data(contentsOf: source)
            let old = try Data(contentsOf: url)
            guard !new.isEmpty else { throw EngineManagerError.unsupportedASIOUpgrade(source.lastPathComponent) }
            if old == new { continue }
            guard SHA256.hash(data: old).map({ String(format: "%02x", $0) }).joined() == legacyHash else {
                throw EngineManagerError.unsupportedASIOUpgrade(url.lastPathComponent)
            }
            changes.append((url, old, new, permissions.intValue & 0o777))
        }
        // Validate every destination before changing any of them. A retry can
        // safely resume if a previous run stopped between atomic replacements.
        var written = 0
        do {
            for change in changes {
                try change.new.write(to: change.url, options: .atomic)
                written += 1
                try fm.setAttributes([.posixPermissions: change.mode], ofItemAtPath: change.url.path)
            }
            try commit()
        } catch {
            for change in changes.prefix(written).reversed() {
                try? change.old.write(to: change.url, options: .atomic)
                try? fm.setAttributes([.posixPermissions: change.mode], ofItemAtPath: change.url.path)
            }
            throw error
        }
    }

    /// Downloads the verified prebuilt custom DJMAX Wine + DXMT + MacCoreASIO engine archive
    /// from GitHub Releases, validates its SHA-256 checksum, extracts cleanly with native macOS `tar`,
    /// strips quarantine flags, and installs into `~/Library/Application Support/DJMAXMac/Engines/wine-djmax-patched`.
    public static func downloadAndInstallPrebuiltEngine(
        release: PrebuiltEngineRelease = .pinned(),
        upgradingBottle: URL? = nil,
        progress: @escaping @Sendable (EngineInstallProgress) -> Void
    ) async throws -> [String] {
        var logs: [String] = []
        let fm = FileManager.default
        if upgradingBottle != nil {
            guard release == .pinned() else {
                throw EngineManagerError.unsupportedASIOUpgrade(release.tag)
            }
            try requireIdleLegacyEngine()
        } else {
            try requireIdleEngine()
        }

        progress(EngineInstallProgress(phase: "Rosetta 2 확인 중...", fraction: 0.02))
        if !isRosettaAvailable() {
            logs.append("[Rosetta 2] 미설치 감지 -> 자동 설치 시도 중...")
            let rosettaProc = Process()
            rosettaProc.executableURL = URL(fileURLWithPath: "/usr/sbin/softwareupdate")
            rosettaProc.arguments = ["--install-rosetta", "--agree-to-license"]
            rosettaProc.standardOutput = FileHandle.nullDevice
            rosettaProc.standardError = FileHandle.nullDevice
            try rosettaProc.run()
            rosettaProc.waitUntilExit()
            guard isRosettaAvailable() else {
                throw EngineManagerError.rosettaRequired
            }
            logs.append("[Rosetta 2] 설치 완료")
        }

        let enginesDir = LauncherPaths.enginesRootURL
        let downloadsDir = enginesDir.appendingPathComponent(".downloads", isDirectory: true)
        try fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)

        progress(EngineInstallProgress(phase: "릴리즈 무결성 정보 확인 중...", fraction: 0.05))
        let expectedSHA: String = try await {
            var req = URLRequest(url: release.checksumURL)
            req.timeoutInterval = 20
            req.setValue("DJMAX-Mac-Launcher/0.1", forHTTPHeaderField: "User-Agent")
            let remoteSHA: String? = await {
                guard let (data, resp) = try? await URLSession.shared.data(for: req),
                      let http = resp as? HTTPURLResponse,
                      (200...299).contains(http.statusCode),
                      let text = String(data: data, encoding: .utf8) else {
                    return nil
                }
                return PrebuiltEngineRelease.parseSHA256Checksum(from: text)
            }()

            if let pinned = release.pinnedSHA256 {
                if let remoteSHA, remoteSHA != pinned {
                    throw EngineManagerError.checksumMismatch(expected: pinned, actual: remoteSHA)
                }
                return pinned
            }
            guard let remoteSHA else {
                throw EngineManagerError.checksumUnavailable(release.checksumURL.absoluteString)
            }
            return remoteSHA
        }()

        let archiveName = release.archiveURL.lastPathComponent
        let archiveFile = downloadsDir.appendingPathComponent(archiveName)
        let partFile = downloadsDir.appendingPathComponent("\(archiveName).part")

        var needsDownload = true
        if fm.fileExists(atPath: archiveFile.path) {
            if let existingSHA = try? sha256Hex(of: archiveFile), existingSHA == expectedSHA {
                needsDownload = false
                logs.append("[엔진] 검증된 캐시 파일 재사용: \(archiveName)")
            }
        }

        if needsDownload {
            progress(EngineInstallProgress(phase: "저지연 엔진 다운로드 준비 중...", fraction: 0.08))
            var request = URLRequest(url: release.archiveURL)
            request.timeoutInterval = 60
            request.setValue("DJMAX-Mac-Launcher/0.2", forHTTPHeaderField: "User-Agent")

            try? fm.removeItem(at: partFile)
            let received = try await downloadFileStreaming(
                request: request,
                destinationURL: partFile,
                progress: progress
            )

            progress(EngineInstallProgress(phase: "다운로드 파일 SHA-256 무결성 검증 중...", fraction: 0.82))
            let actualSHA = try sha256Hex(of: partFile)
            if actualSHA != expectedSHA {
                try? fm.removeItem(at: partFile)
                throw EngineManagerError.checksumMismatch(expected: expectedSHA, actual: actualSHA)
            }

            try? fm.removeItem(at: archiveFile)
            try fm.moveItem(at: partFile, to: archiveFile)
            let totalMB = Double(received) / (1024.0 * 1024.0)
            logs.append(String(format: "[엔진] 다운로드 및 SHA-256 무결성 검증 완료 (%.1f MB)", totalMB))
        }

        progress(EngineInstallProgress(phase: "아카이브 경로 안전성 검증 및 압축 해제 중... (약 20~40초)", fraction: 0.85))
        // Inspect archive entries BEFORE extraction to reject path traversal (`../`) or absolute paths.
        let listProc = Process()
        listProc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        listProc.arguments = ["-tf", archiveFile.path]
        let listOut = Pipe()
        listProc.standardOutput = listOut
        listProc.standardError = FileHandle.nullDevice
        try listProc.run()
        let listData = listOut.fileHandleForReading.readDataToEndOfFile()
        listProc.waitUntilExit()
        if listProc.terminationStatus != 0 {
            throw EngineManagerError.commandFailed(listProc.terminationStatus, "아카이브 목록 검사 실패")
        }
        guard let listing = String(data: listData, encoding: .utf8), !listing.isEmpty else {
            throw EngineManagerError.commandFailed(-1, "아카이브 파일 목록을 읽지 못했습니다.")
        }
        let archiveEntries = listing
            .split(whereSeparator: \.isNewline)
            .map(String.init)
        try validateTarArchiveEntries(archiveEntries)

        let stagingDir = enginesDir.appendingPathComponent(".staging-patched-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        let tarProc = Process()
        tarProc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tarProc.arguments = ["-xf", archiveFile.path, "-C", stagingDir.path]
        let tarErr = Pipe()
        tarProc.standardOutput = FileHandle.nullDevice
        tarProc.standardError = tarErr
        try tarProc.run()
        let tarErrData = tarErr.fileHandleForReading.readDataToEndOfFile()
        tarProc.waitUntilExit()
        if tarProc.terminationStatus != 0 {
            let errText = String(data: tarErrData, encoding: .utf8) ?? ""
            throw EngineManagerError.commandFailed(tarProc.terminationStatus, errText.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        // Archive may extract either `wine-djmax-patched/bin/wine` or directly `bin/wine`.
        let extractedRoot: URL = {
            let nested = stagingDir.appendingPathComponent("wine-djmax-patched", isDirectory: true)
            if fm.fileExists(atPath: nested.appendingPathComponent("bin/wine").path) {
                return nested
            }
            return stagingDir
        }()
        progress(EngineInstallProgress(phase: "macOS 실행 권한 및 엔진 마무리 중...", fraction: 0.94))
        let targetDir = LauncherPaths.patchedWineRootURL
        let manifest: [String: String] = [
            "engine_release": release.tag,
            "engine_archive": archiveName,
            "dxmt_tag": "v0.81",
            "installed_at": ISO8601DateFormatter().string(from: Date())
        ]
        let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        func commitManifest() throws {
            try manifestData.write(to: enginesDir.appendingPathComponent("manifest.json"), options: .atomic)
        }
        let ver: String
        if let upgradingBottle {
            ver = try validatedWineVersion(in: targetDir)
            try requireIdleLegacyEngine()
            try updateLegacyASIO(engine: targetDir, bottle: upgradingBottle, verifiedEngine: extractedRoot,
                                 commit: commitManifest)
            logs.append("[MacCoreASIO] 기존 엔진과 Bottle의 드라이버 업데이트 완료")
        } else {
            // Prepare the new copy while the current engine is still intact.
            let xattrProc = Process()
            xattrProc.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
            xattrProc.arguments = ["-dr", "com.apple.quarantine", extractedRoot.path]
            xattrProc.standardOutput = FileHandle.nullDevice
            xattrProc.standardError = FileHandle.nullDevice
            try xattrProc.run()
            xattrProc.waitUntilExit()
            guard xattrProc.terminationStatus == 0 else {
                throw EngineManagerError.commandFailed(xattrProc.terminationStatus, "엔진 실행 권한 설정 실패")
            }
            ver = try validatedWineVersion(in: extractedRoot)
            try requireIdleEngine()
            try installExtractedEngine(extractedRoot, into: targetDir, commit: commitManifest)
        }

        try? fm.removeItem(at: archiveFile)
        progress(EngineInstallProgress(phase: "엔진 설치 완료 (\(ver))", fraction: 1.0))
        logs.append("[엔진] 커스텀 저지연 엔진 설치 완료: \(ver) + DXMT v0.81 + MacCoreASIO")
        return logs
    }

    static func installExtractedEngine(_ extractedRoot: URL, into targetDir: URL,
                                       commit: () throws -> Void) throws {
        let fm = FileManager.default
        guard hasWinePair(extractedRoot.appendingPathComponent("bin/wine")) else {
            throw EngineManagerError.wineBinaryNotFound(.djmaxPatched)
        }
        let replacing = fm.fileExists(atPath: targetDir.path)
        // Keep the rollback copy outside the caller's auto-cleaned staging directory.
        let backup = targetDir.deletingLastPathComponent()
            .appendingPathComponent(".backup-patched-\(UUID().uuidString)", isDirectory: true)
        func swap() throws {
            guard renamex_np(backup.path, targetDir.path, UInt32(RENAME_SWAP)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        if replacing {
            try fm.moveItem(at: extractedRoot, to: backup)
            do { try swap() } catch {
                try? fm.removeItem(at: backup)
                throw error
            }
        } else {
            try fm.moveItem(at: extractedRoot, to: targetDir)
        }
        do {
            try commit()
        } catch {
            if replacing {
                try swap()
                try? fm.removeItem(at: backup)
            } else {
                try fm.moveItem(at: targetDir, to: extractedRoot)
            }
            throw error
        }
        if replacing { try? fm.removeItem(at: backup) }
    }

    /// Rejects archive entries that could escape the extraction root via absolute paths or `..` traversal.
    public static func validateTarArchiveEntries(_ entries: [String]) throws {
        for raw in entries {
            let entry = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if entry.isEmpty { continue }
            if entry.contains("\0") || entry.hasPrefix("/") || entry.hasPrefix("\\") {
                throw EngineManagerError.unsafeArchiveEntry(entry)
            }
            let components = entry.split(separator: "/")
            if components.contains("..") {
                throw EngineManagerError.unsafeArchiveEntry(entry)
            }
        }
    }

    /// Native chunk-buffered file download via `URLSessionDownloadDelegate` (avoids per-byte AsyncBytes overhead).
    private static func downloadFileStreaming(
        request: URLRequest,
        destinationURL: URL,
        progress: @escaping @Sendable (EngineInstallProgress) -> Void
    ) async throws -> Int64 {
        try await withCheckedThrowingContinuation { continuation in
            let delegate = StreamingFileDownloadDelegate(
                destinationURL: destinationURL,
                sourceURLString: request.url?.absoluteString ?? "",
                progress: progress,
                completion: { result in
                    continuation.resume(with: result)
                }
            )
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 60
            cfg.timeoutIntervalForResource = 1800
            let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
            let task = session.downloadTask(with: request)
            task.resume()
            session.finishTasksAndInvalidate()
        }
    }

    private final class StreamingFileDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        private let destinationURL: URL
        private let sourceURLString: String
        private let progress: @Sendable (EngineInstallProgress) -> Void
        private let lock = NSLock()
        private var completion: ((Result<Int64, Error>) -> Void)?
        private var lastReportedBytes: Int64 = 0
        private var downloadedBytes: Int64 = 0
        private var moveError: Error?

        init(
            destinationURL: URL,
            sourceURLString: String,
            progress: @escaping @Sendable (EngineInstallProgress) -> Void,
            completion: @escaping (Result<Int64, Error>) -> Void
        ) {
            self.destinationURL = destinationURL
            self.sourceURLString = sourceURLString
            self.progress = progress
            self.completion = completion
        }

        private func finishOnce(_ result: Result<Int64, Error>) {
            let cb: ((Result<Int64, Error>) -> Void)? = lock.withLock {
                let c = self.completion
                self.completion = nil
                return c
            }
            cb?(result)
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didWriteData bytesWritten: Int64,
            totalBytesWritten: Int64,
            totalBytesExpectedToWrite: Int64
        ) {
            let shouldReport: Bool = lock.withLock {
                self.downloadedBytes = totalBytesWritten
                if totalBytesWritten - self.lastReportedBytes >= 2 * 1024 * 1024 {
                    self.lastReportedBytes = totalBytesWritten
                    return true
                }
                return false
            }
            guard shouldReport else { return }
            let recvMB = Double(totalBytesWritten) / (1024.0 * 1024.0)
            if totalBytesExpectedToWrite > 0 {
                let totalMB = Double(totalBytesExpectedToWrite) / (1024.0 * 1024.0)
                let ratio = min(1.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
                progress(EngineInstallProgress(
                    phase: String(format: "엔진 다운로드 중... %.0f / %.0f MB (%.0f%%)", recvMB, totalMB, ratio * 100.0),
                    fraction: 0.08 + ratio * 0.72
                ))
            } else {
                progress(EngineInstallProgress(
                    phase: String(format: "엔진 다운로드 중... %.0f MB", recvMB),
                    fraction: nil
                ))
            }
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didFinishDownloadingTo location: URL
        ) {
            if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                lock.withLock {
                    self.moveError = EngineManagerError.downloadFailed("HTTP \(http.statusCode) (\(sourceURLString))")
                }
                return
            }
            let fm = FileManager.default
            do {
                try? fm.removeItem(at: destinationURL)
                try fm.moveItem(at: location, to: destinationURL)
                let attrs = try fm.attributesOfItem(atPath: destinationURL.path)
                let finalSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                lock.withLock {
                    if finalSize > 0 { self.downloadedBytes = finalSize }
                }
            } catch {
                lock.withLock { self.moveError = error }
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let (err, bytes): (Error?, Int64) = lock.withLock {
                (error ?? self.moveError, self.downloadedBytes)
            }
            if let err {
                try? FileManager.default.removeItem(at: destinationURL)
                if err is EngineManagerError {
                    finishOnce(.failure(err))
                } else {
                    finishOnce(.failure(EngineManagerError.downloadFailed(err.localizedDescription)))
                }
            } else {
                finishOnce(.success(bytes))
            }
        }
    }

    private static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 1024 * 1024)
            guard !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Helpers

    public static func isRosettaAvailable() -> Bool {
        if FileManager.default.fileExists(atPath: "/Library/Apple/usr/share/rosetta/rosetta") {
            return true
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/arch")
        proc.arguments = ["-x86_64", "/usr/bin/true"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func hasWinePair(_ wine: URL) -> Bool {
        let server = wine.deletingLastPathComponent().appendingPathComponent("wineserver")
        return [wine, server].allSatisfy { url in
            FileManager.default.isExecutableFile(atPath: url.path) &&
            (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    public static func locateWineBinary(in rootURL: URL) -> String? {
        let direct = rootURL.appendingPathComponent("bin/wine")
        if hasWinePair(direct) { return direct.path }
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isExecutableKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var fallbackWine64: String?
        for case let fileURL as URL in enumerator {
            let last = fileURL.lastPathComponent
            let parent = fileURL.deletingLastPathComponent().lastPathComponent
            guard parent == "bin" else { continue }
            if last == "wine", hasWinePair(fileURL) {
                return fileURL.path
            }
            if last == "wine64", hasWinePair(fileURL) {
                fallbackWine64 = fileURL.path
            }
        }
        return fallbackWine64
    }

    static func validatedWineVersion(in root: URL) throws -> String {
        let wine = root.appendingPathComponent("bin/wine")
        guard hasWinePair(wine) else { throw EngineManagerError.wineBinaryNotFound(.djmaxPatched) }
        guard let version = queryWineVersion(binaryPath: wine.path), !version.isEmpty,
              let server = queryWineVersion(binaryPath: root.appendingPathComponent("bin/wineserver").path,
                                            readStandardError: true), !server.isEmpty else {
            throw EngineManagerError.commandFailed(-1, "Wine 또는 wineserver 실행 확인 실패")
        }
        return version
    }

    private static func queryWineVersion(binaryPath: String, readStandardError: Bool = false) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.arguments = ["--version"]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        // Wine 11 prints the server's version to stderr.
        proc.standardError = readStandardError ? outPipe : FileHandle.nullDevice
        do {
            try proc.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    private static func findFile(named targetName: String, under root: URL, pathContains: String? = nil) -> URL? {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
            return nil
        }
        for case let url as URL in enumerator where url.lastPathComponent == targetName {
            if let sub = pathContains, !url.path.contains(sub) {
                continue
            }
            return url
        }
        return nil
    }
}
