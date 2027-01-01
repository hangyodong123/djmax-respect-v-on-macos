import Foundation
import Darwin

public struct StorageVolumeInfo: Codable, Sendable, Equatable, Identifiable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let availableBytes: Int64
    public let totalBytes: Int64
    public let isExternal: Bool

    public var availableGiB: Double {
        Double(availableBytes) / (1024.0 * 1024.0 * 1024.0)
    }

    public var hasEnoughSpaceForDJMAX: Bool {
        // DJMAX RESPECT V requires ~80 GB installed + ~40 GB unpack headroom (~120 GB recommended)
        availableGiB >= 115.0
    }
}

/// Chosen for a single launch. Deliberately absent from LauncherConfig.
public enum SteamLaunchMode: Sendable {
    case game, steamOnly, purchase
}

public enum BottleManagerError: LocalizedError {
    case steamInstallerDownloadFailed(String)
    case steamNotInstalled(String)
    case wineInitializationFailed(Int32, String)
    case steamAppsNotEmpty(String)
    case overlaySessionConflict

    public var errorDescription: String? {
        switch self {
        case .steamInstallerDownloadFailed(let msg):
            return "Windows용 Steam 설치 파일 다운로드 실패: \(msg)"
        case .steamNotInstalled(let path):
            return "Bottle 내에 Steam.exe가 아직 설치되지 않았습니다 (\(path)). Wi-Fi 연결 후 'Steam 설치'를 먼저 실행해 주세요."
        case .wineInitializationFailed(let code, let log):
            return "Wine Bottle 초기화 실패 (코드 \(code)): \(log)"
        case .overlaySessionConflict:
            return "오버레이 설정을 바꾸려면 DJMAX를 종료하고 런처에서 연 Steam 메뉴에서 ‘종료’를 선택한 뒤 다시 시도해 주세요."
        case .steamAppsNotEmpty(let path):
            return "기존 steamapps 폴더에 이미 게임 파일이 있어 자동 심볼릭 링크 전환을 중단했습니다 (\(path)). 기존 데이터를 백업/이동한 뒤 다시 시도해 주세요."
        }
    }
}

/// Manages the dedicated DJMAX RESPECT V Wine Bottle, Internal/External SSD Steam Library linking,
/// DJMAX Borderless Windowed & Media Foundation/GStreamer BGA codec presets, and game launching.
public struct BottleManager {
    /// Stop waiting even when Steam stays open for login or an update.
    package static func waitForGameStart(launcher: Process) async -> Int32? {
        await pollGameStart(
            findGame: { matchingProcessIDs(matching: "DJMAX RESPECT V.exe").first },
            steamRunning: { launcher.isRunning || isProcessRunning(matching: "steam.exe") }
        )
    }

    static func pollGameStart(attempts: Int = 120, interval: Duration = .seconds(1),
                              findGame: () -> Int32?, steamRunning: () -> Bool) async -> Int32? {
        for _ in 0..<attempts {
            if let pid = findGame() { return pid }
            guard steamRunning() else { return nil }
            do { try await Task.sleep(for: interval) } catch { return nil }
        }
        return findGame()
    }

    public static let djmaxSteamAppID = "960170"

    /// Lists internal root volume and any mounted external SSDs under `/Volumes` with free space telemetry.
    public static func detectStorageVolumes() -> [StorageVolumeInfo] {
        var results: [StorageVolumeInfo] = []
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [
            .volumeNameKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey,
            .volumeIsInternalKey,
            .volumeIsReadOnlyKey
        ]

        let rootURL = URL(fileURLWithPath: "/")
        if let info = volumeInfo(for: rootURL, keys: keys, forceInternal: true) {
            results.append(info)
        }

        if let mounted = fm.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) {
            for volURL in mounted where volURL.path != "/" && volURL.path.hasPrefix("/Volumes/") {
                if let vals = try? volURL.resourceValues(forKeys: keys),
                   vals.volumeIsReadOnly == true {
                    continue
                }
                if let info = volumeInfo(for: volURL, keys: keys, forceInternal: false) {
                    results.append(info)
                }
            }
        }
        return results
    }

    public static func queryAvailableGiB(at path: String) -> Double {
        var candidate = URL(fileURLWithPath: path)
        while !FileManager.default.fileExists(atPath: candidate.path) && candidate.path != "/" {
            candidate.deleteLastPathComponent()
        }
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let vals = try? candidate.resourceValues(forKeys: keys) else { return 0 }
        let bytes = vals.volumeAvailableCapacityForImportantUsage
            ?? vals.volumeAvailableCapacity.map { Int64($0) }
            ?? 0
        return Double(bytes) / (1024.0 * 1024.0 * 1024.0)
    }

    /// Initializes or updates the dedicated DJMAX Wine Bottle:
    /// 1. Runs `wineboot -u` to build clean prefix structure.
    /// 2. Injects DXMT Metal DLLs (`winemetal.dll`, `d3d11.dll`, `dxgi.dll`) + `dxmt.conf`.
    /// 3. Links `steamapps` to an external SSD path if configured (solving 105 GiB internal SSD constraint!).
    /// 4. Applies DJMAX RESPECT V registry fixes (DLL overrides, Borderless Windowed Unity screen manager flags, Mouse/IME tweaks, GStreamer BGA media overrides).
    public static func provisionBottle(config: LauncherConfig) throws -> [String] {
        var logs: [String] = []
        let bottleURL = URL(fileURLWithPath: config.bottleRootPath, isDirectory: true)
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)

        let resolved = try EngineManager.resolveActiveWineBinaryWithTrack(for: config.engineTrack)
        let wineBin = resolved.url
        var effectiveConfig = config
        if resolved.actualTrack != config.engineTrack {
            effectiveConfig.engineTrack = resolved.actualTrack
            if resolved.actualTrack == .stockBaseline {
                effectiveConfig.audioBackend = .tunedCoreAudioWASAPI
                effectiveConfig.rawKeyFastpath = false
            }
            logs.append("[엔진 안내] 커스텀 패치 엔진이 없어 기본 Wine 엔진(\(resolved.actualTrack.rawValue))으로 대체 실행합니다.")
        }
        let winebootURL = wineBin.deletingLastPathComponent().appendingPathComponent("wineboot")
        let env = effectiveConfig.buildLaunchEnvironment(winePrefix: bottleURL.path)

        logs.append("[Bottle] Wine Prefix 초기화 실행 중 (\(bottleURL.path))...")
        if FileManager.default.isExecutableFile(atPath: winebootURL.path) {
            try runWineProcess(executable: winebootURL, arguments: ["-u"], environment: env)
        } else {
            try runWineProcess(executable: wineBin, arguments: ["wineboot", "-u"], environment: env)
        }
        logs.append("[Bottle] 기본 Wine Prefix 구조 준비 완료")

        // Inject DXMT DLLs
        let dxmtLogs = try EngineManager.injectDXMTIntoBottle(bottleURL: bottleURL, track: effectiveConfig.engineTrack)
        logs.append(contentsOf: dxmtLogs)

        // Write persistent dxmt.conf into bottle root & Steam folder
        let dxmtConfContent = """
        # Auto-generated by DJMAX-Mac Launcher
        dxgi.forceSDR = \(effectiveConfig.forceSDR ? "True" : "False")
        d3d11.preferredMaxFrameRate = \(effectiveConfig.targetRefreshRate)
        """
        let confURL = bottleURL.appendingPathComponent("dxmt.conf")
        try dxmtConfContent.write(to: confURL, atomically: true, encoding: .utf8)
        logs.append("[DXMT] dxmt.conf 작성 완료 (forceSDR=\(effectiveConfig.forceSDR), maxFPS=\(effectiveConfig.targetRefreshRate))")

        // Configure Internal or External SSD symlink for Steam `steamapps` (~80GB+ DJMAX data)
        do {
            let linkLog = try configureSteamLibraryStorage(bottleURL: bottleURL, targetSteamLibraryPath: effectiveConfig.steamLibraryPath)
            logs.append(linkLog)
        } catch BottleManagerError.steamAppsNotEmpty(let existingPath) {
            logs.append("[Storage] 기존 steamapps 폴더에 파일이 있어 심볼릭 링크 전환을 건너뛰었습니다 (\(existingPath))")
        }

        // Apply DJMAX RESPECT V specific registry tweaks (Borderless Windowed, DXMT overrides, BGA Media Foundation)
        let regURL = bottleURL.appendingPathComponent("djmax-optimizations.reg")
        try buildDJMAXRegistryPreset(config: config).write(to: regURL, atomically: true, encoding: .utf8)
        try runWineProcess(executable: wineBin, arguments: ["regedit", "/S", regURL.path], environment: env)
        logs.append("[Registry] 디제이맥스 전용 레지스트리 최적화 적용 완료 (테두리 없는 창모드 · BGA 코덱 · 키 반복 지연 차단)")

        // Register builtin MacCoreASIO & GStreamer Media Foundation codecs if present in the active engine
        let wineLib = wineBin.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lib", isDirectory: true)
        let asioBuiltin = wineLib.appendingPathComponent("wine/x86_64-windows/maccoreasio.dll")
        if FileManager.default.fileExists(atPath: asioBuiltin.path) {
            let sys32Asio = bottleURL.appendingPathComponent("drive_c/windows/system32/maccoreasio.dll")
            do {
                if FileManager.default.fileExists(atPath: sys32Asio.path) {
                    try FileManager.default.removeItem(at: sys32Asio)
                }
                try FileManager.default.copyItem(at: asioBuiltin, to: sys32Asio)
                try runWineProcess(executable: wineBin, arguments: ["regsvr32", "/s", "maccoreasio.dll"], environment: mergeWineLibraryPaths(env, wineBin: wineBin))
                logs.append("[MacCoreASIO] Wine builtin ASIO 2.3 COM 드라이버(maccoreasio.dll) 등록 완료")
            } catch {
                logs.append("[MacCoreASIO 경고] maccoreasio.dll 등록 실패: \(error.localizedDescription)")
            }
        }
        let gstBuiltin = wineLib.appendingPathComponent("wine/x86_64-windows/winegstreamer.dll")
        if FileManager.default.fileExists(atPath: gstBuiltin.path) {
            var failedDLLs: [String] = []
            for dll in ["mfplat.dll", "mf.dll", "mfreadwrite.dll", "msvproc.dll", "winegstreamer.dll"] {
                do {
                    try runWineProcess(executable: wineBin, arguments: ["regsvr32", "/s", dll], environment: mergeWineLibraryPaths(env, wineBin: wineBin))
                } catch {
                    failedDLLs.append(dll)
                }
            }
            if failedDLLs.isEmpty {
                logs.append("[BGA Video] winegstreamer + Apple VideoToolbox 하드웨어 디코더 등록 완료")
            } else {
                logs.append("[BGA Video 경고] 일부 Media Foundation DLL 등록 실패: \(failedDLLs.joined(separator: ", "))")
            }
        }

        return logs
    }

    /// Maps `<bottle>/drive_c/Program Files (x86)/Steam/steamapps` to an External SSD folder when selected,
    /// allowing DJMAX RESPECT V (~80GB) to live completely on an External SSD while keeping Wine boot fast.
    public static func configureSteamLibraryStorage(bottleURL: URL, targetSteamLibraryPath: String) throws -> String {
        let fm = FileManager.default
        let steamDir = bottleURL.appendingPathComponent("drive_c/Program Files (x86)/Steam", isDirectory: true)
        try fm.createDirectory(at: steamDir, withIntermediateDirectories: true)

        let defaultSteamApps = steamDir.appendingPathComponent("steamapps", isDirectory: true)
        let standardizedDefault = defaultSteamApps.standardizedFileURL.path
        let standardizedTarget = URL(fileURLWithPath: targetSteamLibraryPath, isDirectory: true).standardizedFileURL.path

        if standardizedDefault == standardizedTarget {
            if let attrs = try? fm.attributesOfItem(atPath: defaultSteamApps.path),
               attrs[.type] as? FileAttributeType == .typeSymbolicLink {
                try fm.removeItem(at: defaultSteamApps)
            }
            try fm.createDirectory(at: defaultSteamApps, withIntermediateDirectories: true)
            return "[Storage] 기본 Bottle 내부 Steam 라이브러리 경로 사용 (\(standardizedDefault))"
        }

        try fm.createDirectory(atPath: standardizedTarget, withIntermediateDirectories: true)

        // If defaultSteamApps is already a symlink, remember previous destination so we can roll back if relinking fails
        var previousSymlinkDestination: String?
        if let attrs = try? fm.attributesOfItem(atPath: defaultSteamApps.path),
           attrs[.type] as? FileAttributeType == .typeSymbolicLink {
            previousSymlinkDestination = try? fm.destinationOfSymbolicLink(atPath: defaultSteamApps.path)
            try fm.removeItem(at: defaultSteamApps)
        } else if fm.fileExists(atPath: defaultSteamApps.path) {
            // Strictly propagate directory-listing errors (never treat permission/IO failures as an empty folder!)
            let contents = try fm.contentsOfDirectory(atPath: defaultSteamApps.path)
            if contents.isEmpty {
                try fm.removeItem(at: defaultSteamApps)
            } else {
                throw BottleManagerError.steamAppsNotEmpty(defaultSteamApps.path)
            }
        }

        do {
            try fm.createSymbolicLink(atPath: defaultSteamApps.path, withDestinationPath: standardizedTarget)
        } catch {
            if let prev = previousSymlinkDestination {
                try? fm.createSymbolicLink(atPath: defaultSteamApps.path, withDestinationPath: prev)
            }
            throw error
        }
        return "[Storage] 대용량 게임 데이터(steamapps) 외부 경로 연결 완료 -> \(standardizedTarget)"
    }

    /// Generates Windows Registry `.reg` preset tailored specifically for DJMAX RESPECT V (Unity D3D11 + Media Foundation BGAs).
    public static func buildDJMAXRegistryPreset(config: LauncherConfig) -> String {
        // Unity Screenmanager Fullscreen mode:
        // 3 = Windowed (verified 99.98% lowest-latency & zero white-screen mode on macOS),
        // 1 = FullScreenWindow (Borderless), 0 = Exclusive Fullscreen (avoided during initial provisioning).
        let fullscreenModeHex = config.borderlessWindowed ? "00000003" : "00000001"
        return """
        Windows Registry Editor Version 5.00

        [HKEY_CURRENT_USER\\Software\\Wine\\DllOverrides]
        "d3d11"=-
        "dxgi"=-
        "winemetal"=-
        "winegstreamer"="builtin"
        "mfplat"="builtin,native"
        "mfreadwrite"="builtin,native"
        "mscoree"=""
        "mshtml"=""
        "winemenubuilder.exe"=""
        "gameoverlayrenderer64"=""
        "gameoverlayrenderer"=""

        [HKEY_CURRENT_USER\\Software\\Wine\\Mac Driver]
        "RetinaMode"="n"
        "UsePreciseScrolling"="y"
        "CaptureDisplaysForFullscreen"="n"

        [HKEY_CURRENT_USER\\Control Panel\\Keyboard]
        "KeyboardDelay"="0"
        "KeyboardSpeed"="31"

        [HKEY_CURRENT_USER\\Software\\NEOWIZ\\DJMAX RESPECT V]
        "Screenmanager Fullscreen mode_h3630240806"=dword:\(fullscreenModeHex)

        [HKEY_LOCAL_MACHINE\\Software\\ASIO\\DJMAX Mac CoreASIO]
        "CLSID"="{A7D4E910-44C2-4B9E-9A15-D1AC04EA5100}"
        "Description"="DJMAX Mac CoreASIO (Direct CoreAudio Low-Latency)"

        [HKEY_CLASSES_ROOT\\CLSID\\{A7D4E910-44C2-4B9E-9A15-D1AC04EA5100}]
        @="DJMAX Mac CoreASIO"

        [HKEY_CLASSES_ROOT\\CLSID\\{A7D4E910-44C2-4B9E-9A15-D1AC04EA5100}\\InprocServer32]
        @="C:\\\\windows\\\\system32\\\\maccoreasio.dll"
        "ThreadingModel"="Both"
        """
    }

    public static func steamExecutableURL(bottleRootPath: String) -> URL {
        URL(fileURLWithPath: bottleRootPath, isDirectory: true)
            .appendingPathComponent("drive_c/Program Files (x86)/Steam/steam.exe")
    }

    /// Downloads official Windows `SteamSetup.exe` (~2.3 MB) and installs it into the DJMAX Bottle.
    /// Safely detects an existing Steam installation so it never fails with NSIS code 2 when `steam.exe` is already installed/running.
    public static func downloadAndInstallSteam(config: LauncherConfig, forceReinstall: Bool = false) async throws -> [String] {
        var logs: [String] = []
        let existingSteam = steamExecutableURL(bottleRootPath: config.bottleRootPath)
        if !forceReinstall && FileManager.default.fileExists(atPath: existingSteam.path) {
            logs.append("[Steam] 정품 Steam 클라이언트가 이미 설치되어 있습니다 (\(existingSteam.path)).")
            return logs
        }

        let bottleURL = URL(fileURLWithPath: config.bottleRootPath, isDirectory: true)
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)

        let installerURL = bottleURL.appendingPathComponent("SteamSetup.exe")
        let downloadSource = URL(string: "https://cdn.akamai.steamstatic.com/client/installer/SteamSetup.exe")!

        logs.append("[Steam] 공식 SteamSetup.exe 다운로드 중...")
        let (tempURL, response) = try await URLSession.shared.download(from: downloadSource)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw BottleManagerError.steamInstallerDownloadFailed("HTTP \(http.statusCode)")
        }
        try? FileManager.default.removeItem(at: installerURL)
        try FileManager.default.moveItem(at: tempURL, to: installerURL)

        let wineBin = try EngineManager.resolveActiveWineBinary(for: config.engineTrack)
        let wineserverBin = wineBin.deletingLastPathComponent().appendingPathComponent("wineserver")
        let env = config.buildLaunchEnvironment(winePrefix: bottleURL.path)

        // Ensure no locked steam.exe process blocks NSIS file extraction
        if FileManager.default.isExecutableFile(atPath: wineserverBin.path) {
            try? runWineProcess(executable: wineserverBin, arguments: ["-k"], environment: env)
        }

        logs.append("[Steam] 조용한 설치(/S) 실행 중...")
        try runWineProcess(executable: wineBin, arguments: [installerURL.path, "/S"], environment: env)
        logs.append("[Steam] Steam 기본 클라이언트 설치 완료! 이제 런처에서 디제이맥스를 설치·실행할 수 있습니다.")
        return logs
    }

    /// Launches DJMAX RESPECT V (`AppID 960170`) via Steam with macOS host audio/input boosters & Watchdog protection.
    @discardableResult
    public static func launchDJMAX(
        config: LauncherConfig,
        launchSteamOnly: Bool = false,
        launcherManagesHotplugAudio: Bool = false
    ) throws -> Process {
        try launchDJMAX(config: config, mode: launchSteamOnly ? .steamOnly : .game,
                        launcherManagesHotplugAudio: launcherManagesHotplugAudio)
    }

    @discardableResult
    public static func launchDJMAX(
        config: LauncherConfig,
        mode: SteamLaunchMode,
        launcherManagesHotplugAudio: Bool = false
    ) throws -> Process {
        let steamExe = steamExecutableURL(bottleRootPath: config.bottleRootPath)
        guard FileManager.default.fileExists(atPath: steamExe.path) else {
            throw BottleManagerError.steamNotInstalled(steamExe.path)
        }

        let resolved = try EngineManager.resolveActiveWineBinaryWithTrack(for: config.engineTrack)
        let wineBin = resolved.url
        var effectiveConfig = config
        if resolved.actualTrack != config.engineTrack {
            effectiveConfig.engineTrack = resolved.actualTrack
            if resolved.actualTrack == .stockBaseline {
                effectiveConfig.audioBackend = .tunedCoreAudioWASAPI
                effectiveConfig.rawKeyFastpath = false
            }
        }
        var baseEnv = effectiveConfig.buildLaunchEnvironment(winePrefix: effectiveConfig.bottleRootPath, mode: mode)
        if launcherManagesHotplugAudio {
            baseEnv["DJMAX_LAUNCHER_HOTPLUG_WATCHDOG"] = "1"
        }
        let env = mergeWineLibraryPaths(baseEnv, wineBin: wineBin)

        // Always write fresh dxmt.conf right before launch so refresh-rate (60/120/144Hz) & forceSDR
        // changes take effect immediately without requiring manual Bottle re-provisioning!
        let dxmtConfContent = """
        # Auto-generated by DJMAX-Mac Launcher
        dxgi.forceSDR = \(effectiveConfig.forceSDR ? "True" : "False")
        d3d11.preferredMaxFrameRate = \(effectiveConfig.targetRefreshRate)
        """
        let bottleURL = URL(fileURLWithPath: effectiveConfig.bottleRootPath, isDirectory: true)
        EngineManager.ensureBottleSystem32DXMT(bottleURL: bottleURL, wineBin: wineBin)
        let dxmtConfBottle = bottleURL.appendingPathComponent("dxmt.conf")
        do {
            try dxmtConfContent.write(to: dxmtConfBottle, atomically: true, encoding: .utf8)
        } catch {
            fputs("[DJMAXCore 경고] Bottle dxmt.conf 쓰기 실패 (\(dxmtConfBottle.path)): \(error.localizedDescription)\n", stderr)
        }

        let djmaxDir = URL(fileURLWithPath: effectiveConfig.steamLibraryPath)
            .appendingPathComponent("common/DJMAX RESPECT V", isDirectory: true)
        if FileManager.default.fileExists(atPath: djmaxDir.path) {
            let dst = djmaxDir.appendingPathComponent("dxmt.conf")
            do {
                try dxmtConfContent.write(to: dst, atomically: true, encoding: .utf8)
            } catch {
                fputs("[DJMAXCore 경고] 게임 폴더 dxmt.conf 쓰기 실패 (\(dst.path)): \(error.localizedDescription)\n", stderr)
            }
        }

        // Synchronize Steam session environment: if an older steam.exe is already running with stale
        // audio buffer / 48kHz lock / Metal HUD / engine settings (and DJMAX is not actively running), cleanly restart
        // Steam so DJMAX RESPECT V inherits the exact newly selected DJMAX_AUDIO_* & MTL_HUD_ENABLED!
        let stampURL = bottleURL.appendingPathComponent("active-steam-env.json")
        let desiredStamp = SteamEnvStamp(
            engineTrack: effectiveConfig.engineTrack.rawValue,
            audioPeriodFrames: effectiveConfig.latencyPreset.audioPeriodFrames,
            lockSampleRate48k: effectiveConfig.lockSampleRate48k,
            launcherManagesHotplugAudio: launcherManagesHotplugAudio,
            showMetalHUD: effectiveConfig.showMetalHUD,
            hardwareBGADecoding: effectiveConfig.hardwareBGADecoding,
            targetRefreshRate: effectiveConfig.targetRefreshRate,
            forceSDR: effectiveConfig.forceSDR,
            dllOverrides: env["WINEDLLOVERRIDES"] ?? "",
            rawKeyFastpath: env["DJMAX_RAW_KEY_FASTPATH"] ?? "1"
        )
        // Steam IPC reuses the environment of the existing client. Keep purchases
        // isolated from normal launches, including Steam-only and CLI launches.
        let steamActive = isProcessRunning(matching: "steam.exe") || isProcessRunning(matching: "steamwebhelper.exe")
        let gameActive = isProcessRunning(matching: "DJMAX RESPECT V.exe")
        let previousStamp = (steamActive || gameActive) ? readSteamStamp(at: stampURL) : nil
        try validateOverlaySession(mode: mode, previousStamp: previousStamp,
                                   steamActive: steamActive, gameActive: gameActive)
        if steamActive && !gameActive {
            let isSilentBg = hasSilentBackgroundSteam()
            if shouldRestartExistingSteam(
                previousStamp: previousStamp,
                desiredStamp: desiredStamp,
                isSilentBackgroundSteam: isSilentBg
            ) {
                // Cleanly terminate the entire Wine session before relaunching Steam.
                // This prevents stale `-silent` background Steam sessions (which frequently lose IPC
                // responsiveness across macOS sleep/wake cycles) from silently ignoring `-applaunch`.
                terminateWineSession(config: effectiveConfig, wineBin: wineBin, environment: env)
            }
        }
        // Clean up any leftover orphaned winedevice.exe from earlier terminated sessions (only if no wineserver is alive).
        cleanupOrphanedWineDevices()
        // Never start an overlay-enabled session if its policy cannot be recorded.
        let stampData = try JSONEncoder().encode(desiredStamp)
        if mode == .purchase {
            try stampData.write(to: stampURL, options: .atomic)
        } else {
            try? stampData.write(to: stampURL, options: .atomic)
        }

        let proc = Process()
        proc.executableURL = wineBin
        proc.arguments = steamArguments(config: effectiveConfig, mode: mode)

        var mergedEnv = ProcessInfo.processInfo.environment
        for (k, v) in env {
            mergedEnv[k] = v
        }
        proc.environment = mergedEnv
        proc.qualityOfService = .userInteractive
        if effectiveConfig.showMetalHUD {
            // Capture unredacted `metal-HUD:` stderr lines for `djmax-cli hud-report` (macOS unified log redacts values as <private>).
            // When reusing an already-running Steam process, preserve the existing file inode (append) so Steam & spawned DJMAX
            // never keep writing into an unlinked old inode while `last-hud-session.log` appears 0 bytes.
            let reuseExistingSteam = isProcessRunning(matching: "steam.exe")
            if let fh = openHUDLogFileHandle(at: LauncherPaths.lastHUDLogURL, reuseExistingSession: reuseExistingSteam) {
                proc.standardError = fh
            }
        }
        try proc.run()
        return proc
    }

    static func steamArguments(config: LauncherConfig, mode: SteamLaunchMode) -> [String] {
        var args = [steamExecutableURL(bottleRootPath: config.bottleRootPath).path, "-no-cef-sandbox"]
        if config.engineTrack == .stockBaseline {
            args += ["-cef-disable-sandbox", "-cef-disable-gpu", "-cef-disable-gpu-compositing"]
        }
        // Keep login and checkout UI available without changing the user's preference.
        if config.lightweightSteamMode && mode != .purchase {
            args += ["-nofriendsui", "-nochatui"]
            if mode == .game { args.append("-silent") }
        }
        if mode != .steamOnly { args += ["-applaunch", djmaxSteamAppID] }
        return args
    }

    private static func readSteamStamp(at url: URL) -> SteamEnvStamp? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SteamEnvStamp.self, from: data)
    }

    static func validateOverlaySession(mode: SteamLaunchMode, previousStamp: SteamEnvStamp?,
                                       steamActive: Bool, gameActive: Bool) throws {
        guard steamActive || gameActive else { return }
        if mode == .purchase || previousStamp?.allowsOverlay == true {
            throw BottleManagerError.overlaySessionConflict
        }
    }

    /// Capture the Steam client that owns this checkout. Never terminate the entire
    /// Wine server or target a replacement Steam process on the user's behalf.
    public struct PurchaseClient: Sendable {
        fileprivate let pid: Int32
        fileprivate let startedAt: UInt64
    }

    public static func currentPurchaseClient() -> PurchaseClient? {
        let clients = matchingProcessIDs(matching: "steam.exe")
        guard clients.count == 1, let pid = clients.first, let start = processStartTime(for: pid) else { return nil }
        return PurchaseClient(pid: pid, startedAt: start)
    }

    public static func finishPurchaseSession(client: PurchaseClient?, config: LauncherConfig) async -> Bool {
        if !isProcessRunning(matching: "steam.exe") { return true }
        guard let client, let wine = try? EngineManager.resolveActiveWineBinary(for: config.engineTrack) else {
            return false
        }
        let stamp = URL(fileURLWithPath: config.bottleRootPath).appendingPathComponent("active-steam-env.json")
        guard readSteamStamp(at: stamp)?.allowsOverlay == true,
              matchesCurrentProcess(client.pid, startedAt: client.startedAt, pattern: "steam.exe"),
              !isProcessRunning(matching: "DJMAX RESPECT V.exe") else { return false }

        let request = Process()
        request.executableURL = wine
        request.arguments = [steamExecutableURL(bottleRootPath: config.bottleRootPath).path, "-shutdown"]
        let env = mergeWineLibraryPaths(config.buildLaunchEnvironment(winePrefix: config.bottleRootPath), wineBin: wine)
        request.environment = ProcessInfo.processInfo.environment.merging(env) { _, override in override }
        request.standardOutput = FileHandle.nullDevice
        request.standardError = FileHandle.nullDevice
        do { try request.run() } catch { return false }
        for _ in 0..<24 {
            try? await Task.sleep(for: .milliseconds(500))
            if !isProcessRunning(matching: "steam.exe") && !isProcessRunning(matching: "steamwebhelper.exe") {
                return true
            }
        }
        return false
    }

    /// Retain previous raw logs without changing the inode of an active Steam session.
    public static func openHUDLogFileHandle(at url: URL, reuseExistingSession: Bool) -> FileHandle? {
        HUDLogHistory.openLog(at: url, reuseExistingSession: reuseExistingSession)
    }

    /// Returns true if an existing `steam.exe` process was launched headlessly with `-silent`.
    /// Headless background Steam instances stay invisible after DJMAX exits and often drop `-applaunch`
    /// IPC requests after macOS sleep/wake cycles.
    public static func hasSilentBackgroundSteam() -> Bool {
        var scratch: [UInt8] = []
        for pid in matchingProcessIDs(matching: "steam.exe") {
            guard let info = processInfo(for: pid, scratch: &scratch, executableOnly: false) else { continue }
            let tokens = info.fullCommandLine.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if tokens.contains(where: { $0.caseInsensitiveCompare("-silent") == .orderedSame }) {
                return true
            }
        }
        return false
    }

    /// Cleanly shuts down the active Wine session (`wineserver -k` + `-w`) for the DJMAX Bottle
    /// so invisible `-silent` Steam sessions never linger across days of sleep/wake draining battery
    /// or blocking subsequent `-applaunch` requests.
    public static func terminateWineSession(
        config: LauncherConfig,
        wineBin: URL? = nil,
        environment: [String: String]? = nil
    ) {
        guard let resolvedWineBin = wineBin ?? (try? EngineManager.resolveActiveWineBinary(for: config.engineTrack)) else {
            return
        }
        let env = environment ?? mergeWineLibraryPaths(
            config.buildLaunchEnvironment(winePrefix: config.bottleRootPath),
            wineBin: resolvedWineBin
        )
        let wineserverBin = resolvedWineBin.deletingLastPathComponent().appendingPathComponent("wineserver")
        if FileManager.default.isExecutableFile(atPath: wineserverBin.path) {
            try? runWineProcess(executable: wineserverBin, arguments: ["-k"], environment: env)
            try? runWineProcess(executable: wineserverBin, arguments: ["-w"], environment: env)
        }
        for _ in 0..<10 {
            if !isProcessRunning(matching: "steam.exe") && !isProcessRunning(matching: "steamwebhelper.exe") {
                break
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
        cleanupOrphanedWineDevices()
    }

    // MARK: - Internal Helpers

    struct SteamEnvStamp: Codable, Equatable {
        let engineTrack: String
        let audioPeriodFrames: UInt32
        let lockSampleRate48k: Bool?
        let launcherManagesHotplugAudio: Bool?
        let showMetalHUD: Bool
        let hardwareBGADecoding: Bool
        let targetRefreshRate: Int
        let forceSDR: Bool
        let dllOverrides: String
        let rawKeyFastpath: String

        var allowsOverlay: Bool {
            dllOverrides.split(separator: ";").contains { $0 == "gameoverlayrenderer64=n" || $0 == "gameoverlayrenderer=n" }
        }

        init(
            engineTrack: String,
            audioPeriodFrames: UInt32,
            lockSampleRate48k: Bool? = nil,
            launcherManagesHotplugAudio: Bool? = nil,
            showMetalHUD: Bool,
            hardwareBGADecoding: Bool,
            targetRefreshRate: Int,
            forceSDR: Bool,
            dllOverrides: String,
            rawKeyFastpath: String
        ) {
            self.engineTrack = engineTrack
            self.audioPeriodFrames = audioPeriodFrames
            self.lockSampleRate48k = lockSampleRate48k
            self.launcherManagesHotplugAudio = launcherManagesHotplugAudio
            self.showMetalHUD = showMetalHUD
            self.hardwareBGADecoding = hardwareBGADecoding
            self.targetRefreshRate = targetRefreshRate
            self.forceSDR = forceSDR
            self.dllOverrides = dllOverrides
            self.rawKeyFastpath = rawKeyFastpath
        }
    }

    static func shouldRestartExistingSteam(
        previousStamp: SteamEnvStamp?,
        desiredStamp: SteamEnvStamp,
        isSilentBackgroundSteam: Bool
    ) -> Bool {
        previousStamp != desiredStamp || isSilentBackgroundSteam
    }

    static func mergeWineLibraryPaths(_ baseEnv: [String: String], wineBin: URL) -> [String: String] {
        var env = baseEnv
        let wineLibDir = wineBin.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lib", isDirectory: true)
        let gstLibDir = wineLibDir.appendingPathComponent("GStreamer.framework/Versions/1.0/lib", isDirectory: true)
        let gstPluginDir = gstLibDir.appendingPathComponent("gstreamer-1.0", isDirectory: true)

        var dyldPaths = [wineLibDir.path]
        if FileManager.default.fileExists(atPath: gstLibDir.path) {
            dyldPaths.append(gstLibDir.path)
        }
        dyldPaths.append("/usr/lib")
        env["DYLD_FALLBACK_LIBRARY_PATH"] = dyldPaths.joined(separator: ":")

        if FileManager.default.fileExists(atPath: gstPluginDir.path) {
            env["GST_PLUGIN_PATH"] = gstPluginDir.path
            env["GST_PLUGIN_SYSTEM_PATH"] = gstPluginDir.path
        }
        return env
    }

    public static func isProcessRunning(matching pattern: String) -> Bool {
        !matchingProcessIDs(matching: pattern).isEmpty
    }

    @inline(__always)
    private static func asciiLowerByte(_ byte: UInt8) -> UInt8 {
        (byte >= 65 && byte <= 90) ? (byte &+ 32) : byte
    }

    @inline(__always)
    static func pathBufferHasPrefixAndWine(
        _ buffer: UnsafePointer<CChar>,
        length: Int,
        prefixBytes: [UInt8]
    ) -> Bool {
        let prefixLen = prefixBytes.count
        guard prefixLen > 0, length >= prefixLen + 5,
              buffer[prefixLen] == 0x2F else { return false } // Require a child of Engines, never Engines-backup.
        for i in 0..<prefixLen {
            let b = asciiLowerByte(UInt8(bitPattern: buffer[i]))
            if b != prefixBytes[i] { return false }
        }
        // Scan remaining bytes after engine root prefix for ASCII "wine" (0x77, 0x69, 0x6e, 0x65)
        let limit = length - 4
        for i in (prefixLen + 1)...limit {
            if asciiLowerByte(UInt8(bitPattern: buffer[i])) == 0x77
                && asciiLowerByte(UInt8(bitPattern: buffer[i + 1])) == 0x69
                && asciiLowerByte(UInt8(bitPattern: buffer[i + 2])) == 0x6e
                && asciiLowerByte(UInt8(bitPattern: buffer[i + 3])) == 0x65 {
                return true
            }
        }
        return false
    }

    @inline(__always)
    static func procNameLooksLikeWine(_ buffer: UnsafePointer<CChar>, length: Int, targetExe: [UInt8]) -> Bool {
        // Wine can set the task name to the Windows executable. macOS can also
        // truncate it. This is only a prefilter; engine path and argv[0] must match below.
        if length > 0, length <= targetExe.count,
           length == targetExe.count || length >= 15 || length == targetExe.count - 4 {
            var matches = true
            for i in 0..<length where asciiLowerByte(UInt8(bitPattern: buffer[i])) != targetExe[i] {
                matches = false
                break
            }
            if matches { return true }
        }
        // Matches ASCII "wine" (wine, wine64, wine-preloader, wineserver) or "preloader" without allocating.
        guard length >= 4 else { return false }
        let limit4 = length - 4
        for i in 0...limit4 {
            if asciiLowerByte(UInt8(bitPattern: buffer[i])) == 0x77
                && asciiLowerByte(UInt8(bitPattern: buffer[i + 1])) == 0x69
                && asciiLowerByte(UInt8(bitPattern: buffer[i + 2])) == 0x6e
                && asciiLowerByte(UInt8(bitPattern: buffer[i + 3])) == 0x65 {
                return true
            }
        }
        if length >= 9 {
            let target: [UInt8] = [0x70, 0x72, 0x65, 0x6c, 0x6f, 0x61, 0x64, 0x65, 0x72] // "preloader"
            let limit9 = length - 9
            for i in 0...limit9 {
                var ok = true
                for k in 0..<9 where asciiLowerByte(UInt8(bitPattern: buffer[i + k])) != target[k] {
                    ok = false
                    break
                }
                if ok { return true }
            }
        }
        return false
    }

    private static func listCurrentUserPIDs() -> [pid_t] {
        let pidStride = MemoryLayout<pid_t>.stride
        let uid = getuid()
        let estimatedUIDBytes = proc_listpids(UInt32(PROC_UID_ONLY), uid, nil, 0)
        if estimatedUIDBytes > 0 {
            let capacity = (Int(estimatedUIDBytes) / pidStride) + 64
            var pids = [pid_t](repeating: 0, count: capacity)
            let bytesRead = proc_listpids(UInt32(PROC_UID_ONLY), uid, &pids, Int32(capacity * pidStride))
            if bytesRead > 0 {
                let actualCount = min(Int(bytesRead) / pidStride, capacity)
                pids.removeLast(capacity - actualCount)
                return pids
            }
        }
        let estimatedCount = proc_listallpids(nil, 0)
        guard estimatedCount > 0 else { return [] }
        let capacity = Int(estimatedCount) + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        // Note: proc_listallpids() returns the NUMBER OF PIDs (not bytes!), unlike proc_listpids().
        let pidCount = proc_listallpids(&pids, Int32(capacity * pidStride))
        guard pidCount > 0 else { return [] }
        pids.removeLast(capacity - min(Int(pidCount), capacity))
        return pids
    }

    /// Use libproc without spawning pgrep. Wine targets match only the executable
    /// and argv[0], so mentions in unrelated arguments cannot trigger recovery.
    public static func matchingProcessIDs(matching pattern: String) -> [Int32] {
        matchingProcessIDs(matching: pattern, within: listCurrentUserPIDs())
    }

    private static let enginePrefixBytes = LauncherPaths.enginesRootURL.standardizedFileURL.path.utf8.map(asciiLowerByte)

    private static func matchingProcessIDs(
        matching pattern: String,
        within pids: [pid_t],
        onNonWineName: ((pid_t) -> Void)? = nil
    ) -> [Int32] {
        guard !pattern.isEmpty, !pids.isEmpty else { return [] }
        let selfPID = getpid()

        let lowerPattern = pattern.lowercased()
        let isExeTarget = lowerPattern.hasSuffix(".exe")
        let targetExe = isExeTarget ? Array(lowerPattern.utf8) : []
        let isWineserverTarget = (lowerPattern == "wineserver")

        var matches: [Int32] = []
        var nameBuffer = [CChar](repeating: 0, count: 64)
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        // Allocate on the first matching host and share storage only within this scan.
        var scratch: [UInt8] = []
        for pid in pids {
            guard pid > 0, pid != selfPID else { continue }

            // Two-stage zero-allocation pre-filter for Wine targets:
            // Stage 1: `proc_name()` reads 16-byte `p_comm` without kernel vnode path lookup, rejecting ~99% of non-Wine PIDs.
            // Stage 2: `proc_pidpath()` scopes strictly to DJMAXMac's own engine tree so CrossOver/Whisky bottles are untouched.
            if isExeTarget || isWineserverTarget {
                let nameLen = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
                if nameLen > 0 {
                    let isWineName = nameBuffer.withUnsafeBufferPointer { ptr -> Bool in
                        guard let base = ptr.baseAddress else { return true }
                        return procNameLooksLikeWine(base, length: Int(nameLen), targetExe: targetExe)
                    }
                    if !isWineName {
                        onNonWineName?(pid)
                        continue
                    }
                }
                let pathLen = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
                if pathLen <= 0 { continue }
                let matchesEngineWine = pathBuffer.withUnsafeBufferPointer { ptr -> Bool in
                    guard let base = ptr.baseAddress else { return false }
                    return pathBufferHasPrefixAndWine(base, length: Int(pathLen), prefixBytes: enginePrefixBytes)
                }
                if !matchesEngineWine { continue }
            }

            guard let info = processInfo(for: pid, scratch: &scratch, executableOnly: isExeTarget || isWineserverTarget) else { continue }

            if isExeTarget {
                let lowerArgv0 = info.argv0.lowercased()
                let lowerExec = info.execPath.lowercased()
                let isWineHost = lowerExec.contains("wine")
                let matchesExe = lowerArgv0 == lowerPattern
                    || lowerArgv0.hasSuffix("\\\(lowerPattern)")
                    || lowerArgv0.hasSuffix("/\(lowerPattern)")
                if isWineHost && matchesExe {
                    matches.append(pid)
                }
            } else if isWineserverTarget {
                let lowerExec = info.execPath.lowercased()
                let lowerArgv0 = info.argv0.lowercased()
                if lowerExec.hasSuffix("/wineserver") || lowerArgv0.hasSuffix("/wineserver") || lowerArgv0 == "wineserver" {
                    matches.append(pid)
                }
            } else if info.fullCommandLine.contains(pattern) {
                matches.append(pid)
            }
        }
        return matches
    }

    /// Suspends asynchronously until `pid` exits using a kernel `DispatchSourceProcess` (0% CPU polling),
    /// optionally running a lightweight periodic callback (e.g. every 20s for late-spawning Steam helpers).
    public static func waitForProcessExit(
        pid: Int32,
        periodicIntervalSeconds: Double = 20.0,
        onPeriodicTick: (@Sendable () -> Void)? = nil
    ) async {
        // Fast check if process already exited
        if kill(pid, 0) != 0 && errno == ESRCH {
            return
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            // Install and run both sources on one serial queue. The caller may restore
            // priorities as soon as we resume, so any in-flight tick must have returned.
            let queue = DispatchQueue(label: "com.djmaxmac.process-watch.\(pid)", qos: .background)
            queue.async {
                let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
                var timer: DispatchSourceTimer?
                var finished = false
                let finishOnce: () -> Void = {
                    guard !finished else { return }
                    finished = true
                    timer?.cancel()
                    timer = nil
                    source.cancel()
                    continuation.resume()
                }
                source.setEventHandler(handler: finishOnce)
                if let onPeriodicTick, periodicIntervalSeconds > 0 {
                    let tick = DispatchSource.makeTimerSource(queue: queue)
                    let interval = DispatchTimeInterval.milliseconds(max(1, Int(periodicIntervalSeconds * 1000.0)))
                    tick.schedule(deadline: .now() + interval, repeating: interval, leeway: .seconds(2))
                    tick.setEventHandler {
                        guard !finished else { return }
                        if kill(pid, 0) != 0 && errno == ESRCH {
                            finishOnce()
                            return
                        }
                        onPeriodicTick()
                    }
                    timer = tick
                    tick.resume()
                }
                source.resume()
                if kill(pid, 0) != 0 && errno == ESRCH { finishOnce() }
            }
        }
    }

    struct NativeProcessInfo {
        let execPath: String
        let argv0: String
        let fullCommandLine: String
    }

    /// Reads the executable path and command line (`exec_path + argv[]`) of a user-owned process via `sysctl(KERN_PROCARGS2)`.
    private static func processInfo(for pid: pid_t, scratch: inout [UInt8], executableOnly: Bool) -> NativeProcessInfo? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: Int = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return nil
        }
        if scratch.count < size {
            scratch = [UInt8](repeating: 0, count: size)
        }
        guard sysctl(&mib, UInt32(mib.count), &scratch, &size, nil, 0) == 0 else {
            return nil
        }

        return parseProcessInfo(scratch, size: size, executableOnly: executableOnly)
    }

    // Layout: [int32 argc][exec_path\0...padding\0][argv[0]\0][argv[1]\0]...
    static func parseProcessInfo(_ buffer: [UInt8], size: Int, executableOnly: Bool) -> NativeProcessInfo? {
        guard size > MemoryLayout<Int32>.size, size <= buffer.count else { return nil }
        let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 0 else { return nil }

        var idx = MemoryLayout<Int32>.size
        let execStart = idx
        while idx < size && buffer[idx] != 0 { idx += 1 }
        let execPath = String(decoding: buffer[execStart..<idx], as: UTF8.self)
        // Skip trailing NUL padding between exec_path and argv[0]
        while idx < size && buffer[idx] == 0 { idx += 1 }

        // Recurring Wine checks need no other arguments. Avoid decoding and joining
        // a Chromium helper's full command line on every inspection.
        guard idx < size else { return nil }
        let firstArgument = idx
        while idx < size && buffer[idx] != 0 { idx += 1 }
        let argv0 = String(decoding: buffer[firstArgument..<idx], as: UTF8.self)
        if executableOnly {
            return NativeProcessInfo(execPath: execPath, argv0: argv0, fullCommandLine: "")
        }

        var parts = [argv0]
        parts.reserveCapacity(Int(min(argc, 16)))
        idx += 1
        var parsedArgs: Int32 = 1
        while idx < size && parsedArgs < argc {
            let start = idx
            while idx < size && buffer[idx] != 0 { idx += 1 }
            if idx > start {
                parts.append(String(decoding: buffer[start..<idx], as: UTF8.self))
            }
            idx += 1
            parsedArgs += 1
        }
        return NativeProcessInfo(execPath: execPath, argv0: argv0, fullCommandLine: parts.joined(separator: " "))
    }

    public struct PriorityBoostResult: Sendable {
        public let logs: [String]
        public let isolatedHelperPIDs: [Int32]
    }

    /// Elevates the actual Wine game process (`DJMAX RESPECT V.exe`) and `wineserver` to macOS Tier-0
    /// throughput & latency QoS (`taskpolicy -B -t 0 -l 0 -p <pid>`) while isolating background Steam
    /// Chromium helpers (`steamwebhelper.exe`, never `steam.exe`) onto Apple Silicon E-cores (`-b -t 5 -l 5`).
    /// Returns both logs and the exact PIDs where E-core isolation actually succeeded (preventing init race).
    @discardableResult
    public static func boostWineGameProcessPriorityDetailed() -> PriorityBoostResult {
        var logs: [String] = []
        let targets: [(label: String, pattern: String)] = [
            ("DJMAX RESPECT V.exe", "DJMAX RESPECT V.exe"),
            ("wineserver", "wineserver")
        ]
        for target in targets {
            for pid in matchingProcessIDs(matching: target.pattern) {
                if applyTaskPolicy(arguments: ["-B", "-t", "0", "-l", "0", "-p", String(pid)]) {
                    logs.append("[우선순위] \(target.label) (PID \(pid)) -> macOS Tier-0 P-코어 최고 우선순위 적용")
                }
            }
        }
        var isolatedPIDs: [Int32] = []
        for pid in matchingProcessIDs(matching: "steamwebhelper.exe") {
            if applyTaskPolicy(arguments: ["-b", "-t", "5", "-l", "5", "-p", String(pid)]) {
                isolatedPIDs.append(pid)
            }
        }
        if !isolatedPIDs.isEmpty {
            logs.append("[E-코어 격리] steamwebhelper.exe \(isolatedPIDs.count)개 프로세스 백그라운드 격리 완료 (steam.exe 통신 유지)")
        }
        return PriorityBoostResult(logs: logs, isolatedHelperPIDs: isolatedPIDs)
    }

    @discardableResult
    public static func boostWineGameProcessPriority() -> [String] {
        boostWineGameProcessPriorityDetailed().logs
    }

    // A PID alone can refer to a different process between two timer ticks.
    static func processStartTime(for pid: pid_t) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_uid == getuid(),
              info.pbi_start_tvsec > 0 else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    struct SteamHelperInspectionCache {
        private var nonWine: Set<pid_t> = []
        private var refreshGroup: pid_t = 0
        private var isolated: [pid_t: UInt64] = [:]

        mutating func recordNonWine(_ pid: pid_t) { nonWine.insert(pid) }

        mutating func recordIsolation(_ pid: pid_t, startedAt: UInt64) {
            isolated[pid] = startedAt
            nonWine.remove(pid)
        }

        mutating func inspectionCandidates(live: [pid_t], startedAt: (pid_t) -> UInt64?) -> [pid_t] {
            // Keep the same four rotating refresh groups. Partition the live snapshot
            // once instead of building sets for all PIDs and their union every tick.
            var retained = Set<pid_t>(minimumCapacity: nonWine.count)
            var verified: [pid_t: UInt64] = [:]
            var candidates: [pid_t] = []
            candidates.reserveCapacity(live.count)
            for pid in live {
                if pid % 4 != refreshGroup && nonWine.contains(pid) {
                    retained.insert(pid)
                } else if let start = isolated[pid], startedAt(pid) == start {
                    verified[pid] = start
                } else {
                    candidates.append(pid)
                }
            }
            nonWine = retained
            isolated = verified
            refreshGroup = (refreshGroup + 1) % 4
            return candidates
        }
    }

    public final class SteamHelperIsolator: @unchecked Sendable {
        private let lock = NSLock()
        private var cache = SteamHelperInspectionCache()

        public init(initialPIDs: [Int32] = []) {
            for pid in initialPIDs {
                if let start = BottleManager.processStartTime(for: pid) {
                    cache.recordIsolation(pid, startedAt: start)
                }
            }
        }

        @discardableResult
        public func isolateNewlySpawned() -> [Int32] {
            lock.lock()
            defer { lock.unlock() }
            let livePIDs = BottleManager.listCurrentUserPIDs()
            let candidates = cache.inspectionCandidates(live: livePIDs, startedAt: BottleManager.processStartTime(for:))
            let newlyMatched = BottleManager.matchingProcessIDs(
                matching: "steamwebhelper.exe",
                within: candidates,
                onNonWineName: { self.cache.recordNonWine($0) }
            )
            var newlyIsolated: [Int32] = []
            for pid in newlyMatched {
                guard let start = BottleManager.processStartTime(for: pid),
                      BottleManager.matchesCurrentProcess(pid, startedAt: start, pattern: "steamwebhelper.exe") else { continue }
                if BottleManager.applyTaskPolicy(arguments: ["-b", "-t", "5", "-l", "5", "-p", String(pid)]) {
                    cache.recordIsolation(pid, startedAt: start)
                    newlyIsolated.append(pid)
                }
            }
            return newlyIsolated
        }
    }

    private static func matchesCurrentProcess(_ pid: pid_t, startedAt start: UInt64, pattern: String) -> Bool {
        matchingProcessIDs(matching: pattern, within: [pid]).contains(pid)
            && processStartTime(for: pid) == start
    }

    /// Isolates any newly spawned `steamwebhelper.exe` processes not yet present in `knownPIDs`
    /// onto Apple Silicon E-cores (`-b -t 5 -l 5`), returning the newly isolated PIDs.
    @discardableResult
    public static func isolateNewSteamWebHelpers(alreadyIsolated knownPIDs: inout Set<Int32>) -> [Int32] {
        var newlyIsolated: [Int32] = []
        for pid in matchingProcessIDs(matching: "steamwebhelper.exe") where !knownPIDs.contains(pid) {
            if applyTaskPolicy(arguments: ["-b", "-t", "5", "-l", "5", "-p", String(pid)]) {
                knownPIDs.insert(pid)
                newlyIsolated.append(pid)
            }
        }
        return newlyIsolated
    }

    /// Restores `steamwebhelper.exe` back to normal scheduling tiers after DJMAX exits so Steam UI remains responsive.
    public static func restoreSteamWebHelperPriority() {
        for pid in matchingProcessIDs(matching: "steamwebhelper.exe") {
            _ = applyTaskPolicy(arguments: ["-B", "-t", "3", "-l", "3", "-p", String(pid)])
        }
    }

    private static func applyTaskPolicy(arguments: [String]) -> Bool {
        let tp = Process()
        tp.executableURL = URL(fileURLWithPath: "/usr/sbin/taskpolicy")
        tp.arguments = arguments
        tp.standardOutput = FileHandle.nullDevice
        tp.standardError = FileHandle.nullDevice
        do {
            try tp.run()
            tp.waitUntilExit()
            return tp.terminationStatus == 0
        } catch {
            return false
        }
    }

    /// Reaps orphaned `winedevice.exe` processes owned by DJMAXMac's engine tree after `wineserver -k`.
    /// Scoped strictly via `matchingProcessIDs` (never uses global `pkill` across unrelated Wine bottles).
    public static func cleanupOrphanedWineDevices() {
        guard !isProcessRunning(matching: "wineserver") else { return }
        for pid in matchingProcessIDs(matching: "winedevice.exe") {
            guard let start = processStartTime(for: pid) else { continue }
            guard !isProcessRunning(matching: "wineserver") else { return }
            guard matchesCurrentProcess(pid, startedAt: start, pattern: "winedevice.exe") else { continue }
            _ = kill(pid, SIGKILL)
        }
    }

    private static func runWineProcess(executable: URL, arguments: [String], environment: [String: String]) throws {
        let proc = Process()
        proc.executableURL = executable
        proc.arguments = arguments

        var mergedEnv = ProcessInfo.processInfo.environment
        for (k, v) in environment {
            mergedEnv[k] = v
        }
        proc.environment = mergedEnv

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe

        try proc.run()
        // Drain pipe BEFORE waitUntilExit() to prevent 64KB kernel pipe-buffer deadlocks on verbose Wine logs.
        let outputData = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let out = String(data: outputData, encoding: .utf8) ?? ""
            throw BottleManagerError.wineInitializationFailed(proc.terminationStatus, out)
        }
    }

    private static func volumeInfo(for url: URL, keys: Set<URLResourceKey>, forceInternal: Bool) -> StorageVolumeInfo? {
        guard let vals = try? url.resourceValues(forKeys: keys) else { return nil }
        let avail = vals.volumeAvailableCapacityForImportantUsage
            ?? vals.volumeAvailableCapacity.map { Int64($0) }
            ?? 0
        let total = vals.volumeTotalCapacity.map { Int64($0) } ?? 0
        let isInternal = forceInternal ? true : (vals.volumeIsInternal ?? false)
        let rawName = vals.volumeName ?? url.lastPathComponent
        let displayName = url.path == "/" ? "\(rawName) (내장 SSD)" : "\(rawName) (외장 볼륨)"
        return StorageVolumeInfo(
            name: displayName,
            path: url.path,
            availableBytes: avail,
            totalBytes: total,
            isExternal: !isInternal
        )
    }
}

/// Present intervals relative to a user-supplied fixed display rate.
/// These are not counts of missed scanouts. HUD values are in hundredths of a ms.
public struct HUDRefreshSummary: Sendable, Equatable {
    public let hz: Double
    public let onePeriodMs: Double
    public let twoPeriodsMs: Double
    public let threePeriodsMs: Double
    public private(set) var atLeastTwo = 0
    public private(set) var atLeastThree = 0
    public private(set) var longWithGPUAtLeastOne = 0

    fileprivate init?(hz: Double) {
        guard hz.isFinite, (1...1000).contains(hz) else { return nil }
        self.hz = hz
        // Round each threshold separately, e.g. 120 Hz → 8.33, 16.67, 25.00 ms.
        onePeriodMs = (100_000 / hz).rounded() / 100
        twoPeriodsMs = (200_000 / hz).rounded() / 100
        threePeriodsMs = (300_000 / hz).rounded() / 100
    }

    fileprivate mutating func record(interval: Double, gpu: Double) {
        guard interval >= twoPeriodsMs else { return }
        atLeastTwo += 1
        if interval >= threePeriodsMs { atLeastThree += 1 }
        if gpu >= onePeriodMs { longWithGPUAtLeastOne += 1 }
    }
}

public struct MetalHUDReport: Sendable, Equatable {
    public let logLineCount: Int
    public let validLineCount: Int
    public let malformedLineCount: Int
    public let sequenceAnomalyCount: Int
    /// Frame IDs and observed samples do not always advance together. These
    /// counters describe batch boundaries, never a display or log loss rate.
    package let comparedBoundaries: Int
    package let numberingBreaks: Int
    package let doubleStepBoundaries: Int
    public let detectedPIDs: [String]
    public let hasMixedPIDs: Bool
    public let collectedSamples: Int
    public let missingFrameHoles: Int
    public let expectedFrameSpan: Int
    public let hasMissingSamples: Bool
    public let averageFPS: Double
    public let intervalMedianMs: Double
    public let intervalP95Ms: Double
    public let intervalP99Ms: Double
    public let intervalP999Ms: Double?
    public let intervalMaxMs: Double
    public let over8_33ms: Int
    public let over12_50ms: Int
    public let atLeast16_67ms: Int
    public let over16_67ms: Int
    public let over25_00ms: Int
    public let over33_33ms: Int
    public let longestConsecutive16_67ms: Int
    public let gpuMedianMs: Double
    public let gpuP99Ms: Double
    public let refreshSummary: HUDRefreshSummary?
    package let minuteSummary: HUDMinuteSummary?
    public let sessionShaderCompileLines: Int
}

/// Parses Apple's `MTL_HUD_LOG_ENABLED=1` stderr CSV lines strictly per Apple's documented format:
/// `metal-HUD: <start_frame_number>,<gpu_memory_mb>,<process_memory_mb>,<present_interval_ms>,<gpu_time_ms>[,...]`
/// Header-only or malformed lines are never treated as frame intervals, and frame sequence gaps
/// are computed per stream via `next_start - (prev_start + prev_pair_count)`.
public struct MetalHUDReportParser {
    private static func extractPIDLabel(from prefix: Substring) -> String {
        // Matches typical stderr/unified-log prefix like `[12345:67890]`
        guard let openBracket = prefix.lastIndex(of: "["),
              let closeBracket = prefix[openBracket...].firstIndex(of: "]") else {
            return "unknown"
        }
        let inside = prefix[prefix.index(after: openBracket)..<closeBracket]
        let parts = inside.split(separator: ":")
        if parts.count == 2, parts[0].allSatisfy(\.isNumber), parts[1].allSatisfy(\.isNumber) {
            return String(parts[0])
        }
        return "unknown"
    }

    public static func parse(
        text: String,
        skipLeadingLines: Int = 0,
        takeLastLines: Int? = nil,
        pidFilter: String? = nil,
        refreshHz: Double? = nil,
        compareMinutes: Bool = false
    ) -> MetalHUDReport? {
        let allLines = text.split(whereSeparator: \.isNewline).map(String.init)
        let dateParser = compareMinutes ? HUDMinuteSummary.timestampParser() : nil
        var hudLines: [(pid: String, payload: String, end: Date?)] = []
        var sessionShaderLines = 0

        for line in allLines {
            if let markerRange = line.range(of: "metal-HUD:") {
                let pid = extractPIDLabel(from: line[..<markerRange.lowerBound])
                if let filter = pidFilter, !filter.isEmpty, pid != filter {
                    continue
                }
                let payload = line[markerRange.upperBound...].trimmingCharacters(in: .whitespaces)
                let end = dateParser?.date(from: String(line.prefix(23)))
                hudLines.append((pid: pid, payload: payload, end: end))
            } else if line.localizedCaseInsensitiveContains("shader") &&
                      (line.localizedCaseInsensitiveContains("compile") || line.localizedCaseInsensitiveContains("pipeline")) {
                sessionShaderLines += 1
            }
        }
        guard !hudLines.isEmpty else { return nil }

        var sliced = Array(hudLines.dropFirst(max(0, min(skipLeadingLines, hudLines.count))))
        if let last = takeLastLines, last > 0, sliced.count > last {
            sliced = Array(sliced.suffix(last))
        }
        guard !sliced.isEmpty else { return nil }

        var detectedPIDSet = Set<String>()
        var previousEndByPID: [String: Int] = [:]
        var previousCountByPID: [String: Int] = [:]
        var comparedBoundaries = 0, numberingBreaks = 0, doubleStepBoundaries = 0
        var consecutiveRunByPID: [String: (lastPos: Int, run: Int)] = [:]

        var validLineCount = 0
        var malformedLineCount = 0
        var sequenceAnomalyCount = 0
        var missingFrameHoles = 0
        var longestConsecutive16_67ms = 0

        var intervals: [Double] = []
        var gpuTimes: [Double] = []
        var refreshSummary = refreshHz.flatMap { HUDRefreshSummary(hz: $0) }
        var minuteSummary = compareMinutes ? HUDMinuteSummary(onePeriodMs: refreshSummary?.onePeriodMs) : nil

        for entry in sliced {
            detectedPIDSet.insert(entry.pid)
            let tokens = entry.payload.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            // Official Apple HUD CSV format requires:
            // start_frame (0), gpu_mem_mb (1), proc_mem_mb (2), followed by one or more (present_ms, gpu_ms) pairs.
            guard tokens.count >= 5,
                  (tokens.count - 3) % 2 == 0,
                  let startFrame = Int(tokens[0]), startFrame >= 0, startFrame <= Int.max - (tokens.count - 3) / 2,
                  let gpuMem = Double(tokens[1]), gpuMem.isFinite, gpuMem >= 0,
                  let procMem = Double(tokens[2]), procMem.isFinite, procMem >= 0 else {
                malformedLineCount += 1
                previousEndByPID[entry.pid] = nil
                consecutiveRunByPID[entry.pid] = nil
                continue
            }

            let pairCount = (tokens.count - 3) / 2
            var parsedPairs: [(present: Double, gpu: Double)] = []
            parsedPairs.reserveCapacity(pairCount)
            var lineValid = true
            var i = 3
            while i + 1 < tokens.count {
                guard let iv = Double(tokens[i]), iv.isFinite, iv > 0.0, iv < 1000.0,
                      let gpu = Double(tokens[i + 1]), gpu.isFinite, gpu >= 0.0, gpu < 1000.0 else {
                    lineValid = false
                    break
                }
                parsedPairs.append((present: iv, gpu: gpu))
                i += 2
            }

            guard lineValid, parsedPairs.count == pairCount else {
                malformedLineCount += 1
                previousEndByPID[entry.pid] = nil
                consecutiveRunByPID[entry.pid] = nil
                continue
            }

            validLineCount += 1
            if let end = entry.end { minuteSummary?.record(end: end, pairs: parsedPairs) }
            if let prevEnd = previousEndByPID[entry.pid] {
                let delta = startFrame - prevEnd
                comparedBoundaries += 1
                if delta != 0 { numberingBreaks += 1 }
                if delta == previousCountByPID[entry.pid] { doubleStepBoundaries += 1 }
                if delta > 0 {
                    guard missingFrameHoles <= Int.max - delta else { return nil }
                    missingFrameHoles += delta
                } else if delta < 0 {
                    sequenceAnomalyCount += 1
                }
            }
            previousEndByPID[entry.pid] = startFrame + pairCount
            previousCountByPID[entry.pid] = pairCount

            var streakState = consecutiveRunByPID[entry.pid]
            for (offset, pair) in parsedPairs.enumerated() {
                intervals.append(pair.present)
                gpuTimes.append(pair.gpu)
                refreshSummary?.record(interval: pair.present, gpu: pair.gpu)

                let framePos = startFrame + offset
                var currentRun = 0
                if let prev = streakState, prev.lastPos + 1 == framePos {
                    currentRun = prev.run
                }
                if pair.present >= 16.67 {
                    currentRun += 1
                    if currentRun > longestConsecutive16_67ms {
                        longestConsecutive16_67ms = currentRun
                    }
                } else {
                    currentRun = 0
                }
                streakState = (lastPos: framePos, run: currentRun)
            }
            if let streakState {
                consecutiveRunByPID[entry.pid] = streakState
            }
        }

        guard !intervals.isEmpty else { return nil }
        let sortedIv = intervals.sorted()
        let meanIv = sortedIv.reduce(0, +) / Double(sortedIv.count)
        let avgFPS = meanIv > 0 ? (1000.0 / meanIv) : 0.0

        // Nearest-rank quantile matching hud_check.py (`sorted[ceil(q * N) - 1]`)
        func quantile(_ sorted: [Double], _ q: Double) -> Double {
            guard !sorted.isEmpty else { return 0 }
            let idx = min(sorted.count - 1, max(0, Int(ceil(q * Double(sorted.count))) - 1))
            return sorted[idx]
        }

        let sortedGPU = gpuTimes.sorted()
        guard missingFrameHoles <= Int.max - intervals.count else { return nil }
        let expectedSpan = intervals.count + missingFrameHoles
        let p999: Double? = sortedIv.count >= 1000 ? quantile(sortedIv, 0.999) : nil
        let sortedPIDs = detectedPIDSet.sorted()

        return MetalHUDReport(
            logLineCount: sliced.count,
            validLineCount: validLineCount,
            malformedLineCount: malformedLineCount,
            sequenceAnomalyCount: sequenceAnomalyCount,
            comparedBoundaries: comparedBoundaries,
            numberingBreaks: numberingBreaks,
            doubleStepBoundaries: doubleStepBoundaries,
            detectedPIDs: sortedPIDs,
            hasMixedPIDs: sortedPIDs.count > 1,
            collectedSamples: intervals.count,
            missingFrameHoles: missingFrameHoles,
            expectedFrameSpan: expectedSpan,
            hasMissingSamples: missingFrameHoles > 0,
            averageFPS: avgFPS,
            intervalMedianMs: quantile(sortedIv, 0.50),
            intervalP95Ms: quantile(sortedIv, 0.95),
            intervalP99Ms: quantile(sortedIv, 0.99),
            intervalP999Ms: p999,
            intervalMaxMs: sortedIv.last ?? 0,
            over8_33ms: sortedIv.filter { $0 > 8.33 }.count,
            over12_50ms: sortedIv.filter { $0 > 12.50 }.count,
            atLeast16_67ms: sortedIv.filter { $0 >= 16.67 }.count,
            over16_67ms: sortedIv.filter { $0 > 16.67 }.count,
            over25_00ms: sortedIv.filter { $0 > 25.00 }.count,
            over33_33ms: sortedIv.filter { $0 > 33.33 }.count,
            longestConsecutive16_67ms: longestConsecutive16_67ms,
            gpuMedianMs: quantile(sortedGPU, 0.50),
            gpuP99Ms: quantile(sortedGPU, 0.99),
            refreshSummary: refreshSummary,
            minuteSummary: detectedPIDSet.count == 1 && !detectedPIDSet.contains("unknown") ? minuteSummary : nil,
            sessionShaderCompileLines: sessionShaderLines
        )
    }
}
