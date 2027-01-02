import Foundation

/// Top-level one-click play modes presented on the simplified main screen.
public enum PlayMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case autoOptimal = "auto_optimal"
    case extremeJudgment = "extreme_judgment"
    case ecoBattery = "eco_battery"
    case custom = "custom"

    public var id: String { rawValue }

    /// Only the 3 primary cards are shown on the simple main screen.
    public static var primaryModes: [PlayMode] {
        [.autoOptimal, .extremeJudgment, .ecoBattery]
    }

    public var title: String {
        switch self {
        case .autoOptimal:
            return "자동 최적 모드 (권장)"
        case .extremeJudgment:
            return "극한 판정 모드"
        case .ecoBattery:
            return "저발열 · 배터리 모드"
        case .custom:
            return "사용자 지정 (고급)"
        }
    }

    public var iconName: String {
        switch self {
        case .autoOptimal:
            return "sparkles"
        case .extremeJudgment:
            return "bolt.horizontal.circle.fill"
        case .ecoBattery:
            return "leaf.circle.fill"
        case .custom:
            return "slider.horizontal.3"
        }
    }

    public var descriptionText: String {
        switch self {
        case .autoOptimal:
            return "감지된 맥북 칩셋과 모니터 주사율에 맞춰 사운드 끊김과 발열 없이 가장 쾌적한 저지연 값을 자동 세팅합니다."
        case .extremeJudgment:
            return "오디오 버퍼를 하드웨어 한계치(32~64 샘플)까지 조이고 최대 주사율 직결로 키·싱크 반응성을 극대화합니다."
        case .ecoBattery:
            return "60Hz 정밀 고정과 하드웨어 영상 가속으로 맥북 발열·팬 소음·배터리 소모를 최소화합니다."
        case .custom:
            return "고급 설정에서 세부 버퍼·주사율·토글을 직접 조합한 상태입니다."
        }
    }
}

/// Audio output backend strategy (incorporating the Arca.live ASIO low-latency guide natively on macOS).
public enum AudioBackendMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case macCoreASIO = "mac_core_asio"
    case tunedCoreAudioWASAPI = "tuned_wasapi"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .macCoreASIO:
            return "MacCoreASIO 직결 모드 (인게임 F10 -> SOUND -> ASIO 대응)"
        case .tunedCoreAudioWASAPI:
            return "CoreAudio 48kHz 저버퍼 WASAPI 모드 (기본 호환)"
        }
    }
}

/// Rhythm-game latency presets tailored specifically for DJMAX RESPECT V on Apple Silicon.
public enum LatencyPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case extreme32 = "extreme_32"
    case ultraLow = "ultra_low"
    case balanced = "balanced"
    case compatible = "compatible"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .extreme32:
            return "ASIO 극한 (32 Samples / 0.67ms 버퍼)"
        case .ultraLow:
            return "초저지연 (64 Samples / 1.33ms 버퍼 · ASIO 권장)"
        case .balanced:
            return "균형 (128 Samples / 2.67ms 버퍼)"
        case .compatible:
            return "안정 (256 Samples / 5.33ms 버퍼)"
        }
    }

    public var subtitle: String {
        switch self {
        case .extreme32:
            return "M4 Pro/Max 유선 오디오 전용 극한 판정 세팅 (사운드 크랙 발생 시 64로 조정)"
        case .ultraLow:
            return "ASIO 가이드 표준 64샘플 세팅. M1~M4 맥북 내장 스피커/유선 이어폰 최적"
        case .balanced:
            return "백그라운드 앱(디스코드 등) 병행 시에도 노이즈 없는 안정적 저지연"
        case .compatible:
            return "저전력 모드 또는 외장 USB 허브 연결 환경용"
        }
    }

    /// Target audio period frames at 48,000 Hz (used by CoreAudio host, MacCoreASIO, & patched winecoreaudio.drv).
    public var audioPeriodFrames: UInt32 {
        switch self {
        case .extreme32: return 32
        case .ultraLow: return 64
        case .balanced: return 128
        case .compatible: return 256
        }
    }
}

/// Engine flavor allowing instant A/B comparison between stock Wine+DXMT and DJMAX custom-patched builds.
public enum EngineTrack: String, CaseIterable, Codable, Sendable, Identifiable {
    case stockBaseline = "stock_baseline"
    case djmaxPatched = "djmax_patched"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .stockBaseline:
            return "Baseline (순정 Wine + DXMT · 비교 기준점)"
        case .djmaxPatched:
            return "DJMAX Custom Low-Latency (커스텀 패치 엔진)"
        }
    }
}

/// Complete user configuration persisted at ~/Library/Application Support/DJMAXMac/config.json.
public struct LauncherConfig: Codable, Sendable, Equatable {
    public var playMode: PlayMode
    public var bottleRootPath: String
    public var steamLibraryPath: String
    public var audioBackend: AudioBackendMode
    public var latencyPreset: LatencyPreset
    public var engineTrack: EngineTrack
    public var targetRefreshRate: Int
    public var forceSDR: Bool
    public var lockSampleRate48k: Bool
    public var lockASCIIInputSource: Bool
    public var showMetalHUD: Bool
    public var borderlessWindowed: Bool
    public var centerGameWindowOnLaunch: Bool
    public var autoHideGameMenuBar: Bool
    public var hardwareBGADecoding: Bool
    public var lightweightSteamMode: Bool
    public var askBeforeGameLaunch: Bool
    public var hideOtherAppsOnLaunch: Bool
    public var rehideAppsOnGameReturn: Bool
    public var autoFocusModeWithShortcuts: Bool
    public var rawKeyFastpath: Bool

    public init(
        playMode: PlayMode = .autoOptimal,
        bottleRootPath: String = LauncherPaths.defaultBottleURL.path,
        steamLibraryPath: String? = nil,
        audioBackend: AudioBackendMode = .macCoreASIO,
        latencyPreset: LatencyPreset = .ultraLow,
        engineTrack: EngineTrack = .djmaxPatched,
        targetRefreshRate: Int = 120,
        forceSDR: Bool = true,
        lockSampleRate48k: Bool = true,
        lockASCIIInputSource: Bool = true,
        showMetalHUD: Bool = false,
        borderlessWindowed: Bool = true,
        centerGameWindowOnLaunch: Bool = true,
        autoHideGameMenuBar: Bool = false,
        hardwareBGADecoding: Bool = true,
        lightweightSteamMode: Bool = true,
        askBeforeGameLaunch: Bool = true,
        hideOtherAppsOnLaunch: Bool = false,
        rehideAppsOnGameReturn: Bool = false,
        autoFocusModeWithShortcuts: Bool = false,
        rawKeyFastpath: Bool = true
    ) {
        self.playMode = playMode
        self.bottleRootPath = bottleRootPath
        self.steamLibraryPath = steamLibraryPath ?? Self.internalLibraryPath(for: bottleRootPath)
        self.audioBackend = audioBackend
        self.latencyPreset = latencyPreset
        self.engineTrack = engineTrack
        self.targetRefreshRate = targetRefreshRate
        self.forceSDR = forceSDR
        self.lockSampleRate48k = lockSampleRate48k
        self.lockASCIIInputSource = lockASCIIInputSource
        self.showMetalHUD = showMetalHUD
        self.borderlessWindowed = borderlessWindowed
        self.centerGameWindowOnLaunch = centerGameWindowOnLaunch
        self.autoHideGameMenuBar = autoHideGameMenuBar
        self.hardwareBGADecoding = hardwareBGADecoding
        self.lightweightSteamMode = lightweightSteamMode
        self.askBeforeGameLaunch = askBeforeGameLaunch
        self.hideOtherAppsOnLaunch = hideOtherAppsOnLaunch
        self.rehideAppsOnGameReturn = rehideAppsOnGameReturn
        self.autoFocusModeWithShortcuts = autoFocusModeWithShortcuts
        self.rawKeyFastpath = rawKeyFastpath
    }

    private static func internalLibraryPath(for bottleRootPath: String) -> String {
        BottleManager.internalSteamLibrary(in: URL(fileURLWithPath: bottleRootPath, isDirectory: true)).path
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = LauncherConfig()
        self.playMode = try c.decodeIfPresent(PlayMode.self, forKey: .playMode) ?? defaults.playMode
        self.bottleRootPath = try c.decodeIfPresent(String.self, forKey: .bottleRootPath) ?? defaults.bottleRootPath
        self.steamLibraryPath = try c.decodeIfPresent(String.self, forKey: .steamLibraryPath)
            ?? Self.internalLibraryPath(for: bottleRootPath)
        self.audioBackend = try c.decodeIfPresent(AudioBackendMode.self, forKey: .audioBackend) ?? defaults.audioBackend
        self.latencyPreset = try c.decodeIfPresent(LatencyPreset.self, forKey: .latencyPreset) ?? defaults.latencyPreset
        self.engineTrack = try c.decodeIfPresent(EngineTrack.self, forKey: .engineTrack) ?? defaults.engineTrack
        self.targetRefreshRate = try c.decodeIfPresent(Int.self, forKey: .targetRefreshRate) ?? defaults.targetRefreshRate
        self.forceSDR = try c.decodeIfPresent(Bool.self, forKey: .forceSDR) ?? defaults.forceSDR
        self.lockSampleRate48k = try c.decodeIfPresent(Bool.self, forKey: .lockSampleRate48k) ?? defaults.lockSampleRate48k
        self.lockASCIIInputSource = try c.decodeIfPresent(Bool.self, forKey: .lockASCIIInputSource) ?? defaults.lockASCIIInputSource
        self.showMetalHUD = try c.decodeIfPresent(Bool.self, forKey: .showMetalHUD) ?? defaults.showMetalHUD
        self.borderlessWindowed = try c.decodeIfPresent(Bool.self, forKey: .borderlessWindowed) ?? defaults.borderlessWindowed
        self.centerGameWindowOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .centerGameWindowOnLaunch) ?? defaults.centerGameWindowOnLaunch
        self.autoHideGameMenuBar = try c.decodeIfPresent(Bool.self, forKey: .autoHideGameMenuBar) ?? defaults.autoHideGameMenuBar
        self.hardwareBGADecoding = try c.decodeIfPresent(Bool.self, forKey: .hardwareBGADecoding) ?? defaults.hardwareBGADecoding
        self.lightweightSteamMode = try c.decodeIfPresent(Bool.self, forKey: .lightweightSteamMode) ?? defaults.lightweightSteamMode
        self.askBeforeGameLaunch = try c.decodeIfPresent(Bool.self, forKey: .askBeforeGameLaunch) ?? defaults.askBeforeGameLaunch
        self.hideOtherAppsOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .hideOtherAppsOnLaunch) ?? false
        self.rehideAppsOnGameReturn = try c.decodeIfPresent(Bool.self, forKey: .rehideAppsOnGameReturn) ?? false
        self.autoFocusModeWithShortcuts = try c.decodeIfPresent(Bool.self, forKey: .autoFocusModeWithShortcuts) ?? false
        self.rawKeyFastpath = try c.decodeIfPresent(Bool.self, forKey: .rawKeyFastpath) ?? true
    }

    /// Stored presets may have been saved on AC power or another Mac. Both
    /// entry points resolve them for this launch without rewriting preferences.
    package func forCurrentHardware(_ hardware: HardwareProfile) -> LauncherConfig {
        var result = self
        result.applyPlayMode(playMode, hardware: hardware)
        return result
    }

    package func forEngine(_ track: EngineTrack) -> LauncherConfig {
        var result = self
        result.engineTrack = track
        if track == .stockBaseline {
            result.audioBackend = .tunedCoreAudioWASAPI
            result.rawKeyFastpath = false
        }
        return result
    }

    package func resolvingInstalledEngine() -> LauncherConfig {
        let resolved = try? EngineManager.resolveActiveWineBinaryWithTrack(for: engineTrack)
        return forEngine(resolved?.actualTrack ?? engineTrack)
    }

    /// Automatically configures every underlying audio, display, input, and thermal parameter
    /// for the chosen one-click `PlayMode` and detected Mac `HardwareProfile`.
    public mutating func applyPlayMode(_ mode: PlayMode, hardware: HardwareProfile) {
        self.playMode = mode
        switch mode {
        case .autoOptimal:
            self.engineTrack = .djmaxPatched
            self.audioBackend = .macCoreASIO
            // Pro/Max/Ultra Macs handle 64 samples effortlessly; base fanless Air models default to 128 samples for crackle-free safety
            self.latencyPreset = (hardware.isProOrHigherChip && !hardware.isLowPowerMode) ? .ultraLow : .balanced
            // Use immediate Metal presentDrawable (0 = no DXMT cap) so DXMT never back-pressures DJMAX's in-game FPS limiter;
            // only cap at 60Hz when macOS Low Power Mode is active.
            self.targetRefreshRate = hardware.isLowPowerMode ? 60 : 0
            self.forceSDR = true
            self.lockSampleRate48k = true
            self.lockASCIIInputSource = true
            self.borderlessWindowed = true
            self.hardwareBGADecoding = true
            self.lightweightSteamMode = true
            self.rawKeyFastpath = true
        case .extremeJudgment:
            self.engineTrack = .djmaxPatched
            self.audioBackend = .macCoreASIO
            self.latencyPreset = hardware.isProOrHigherChip ? .extreme32 : .ultraLow
            self.targetRefreshRate = 0
            self.forceSDR = true
            self.lockSampleRate48k = true
            self.lockASCIIInputSource = true
            self.borderlessWindowed = true
            self.hardwareBGADecoding = true
            self.lightweightSteamMode = true
            self.rawKeyFastpath = true
        case .ecoBattery:
            self.engineTrack = .djmaxPatched
            self.audioBackend = .macCoreASIO
            self.latencyPreset = .balanced
            self.targetRefreshRate = 60
            self.forceSDR = true
            self.lockSampleRate48k = true
            self.lockASCIIInputSource = true
            self.borderlessWindowed = true
            self.hardwareBGADecoding = true
            self.lightweightSteamMode = true
            self.rawKeyFastpath = true
        case .custom:
            self = forEngine(engineTrack)
        }
    }

    /// Generates the real `DXMT_CONFIG` string understood by 3Shain/dxmt.
    /// Always emits both keys explicitly (including `0` / `False`) so the environment variable
    /// reliably overrides any stale `dxmt.conf` remaining in the bottle or game directory.
    public func buildDXMTConfigString() -> String {
        let sdr = forceSDR ? "True" : "False"
        let fps = max(0, targetRefreshRate)
        return "dxgi.forceSDR=\(sdr);d3d11.preferredMaxFrameRate=\(fps)"
    }

    /// Generates all environment variables applied when launching Steam / DJMAX RESPECT V.
    public func buildLaunchEnvironment(winePrefix: String, mode: SteamLaunchMode = .game) -> [String: String] {
        // The Bottle also disables these DLLs. Only an explicit native override
        // for this process tree can enable the overlay without changing user.reg.
        let overlay = mode == .purchase ? "n" : "d"
        var dllOverrides = [
            "winemenubuilder.exe=d",
            "winedbg.exe=d",
            "mscoree=d",
            "mshtml=d",
            "gameoverlayrenderer64=\(overlay)",
            "gameoverlayrenderer=\(overlay)"
        ]
        if audioBackend == .tunedCoreAudioWASAPI || engineTrack == .stockBaseline {
            dllOverrides.append("maccoreasio=d")
        }

        var env: [String: String] = [
            "WINEPREFIX": winePrefix,
            "WINEDEBUG": "-all",
            "WINEESYNC": "1",
            "WINEMSYNC": "1",
            "DXMT_CONFIG": buildDXMTConfigString(),
            "DXMT_SHADER_CACHE": "1",
            // Custom patched winecoreaudio.drv / MacCoreASIO / winemac.drv / kernelbase / mfplat hooks
            "DJMAX_AUDIO_PERIOD_FRAMES": String(latencyPreset.audioPeriodFrames),
            // Only Watchdog may write hardware rates. Older drivers also
            // honor these flags on a hot swap.
            "DJMAX_AUDIO_LOCK_48K": "0",
            "DJMAX_LAUNCHER_HOTPLUG_WATCHDOG": "1",
            "DJMAX_RAW_KEY_FASTPATH": (rawKeyFastpath && engineTrack == .djmaxPatched) ? "1" : "0",
            // Steam can start DJMAX later. The Mac driver checks the PE image name
            // before applying presentation options to the game's NSApplication.
            "DJMAX_AUTO_HIDE_MENU_BAR": (autoHideGameMenuBar && engineTrack == .djmaxPatched && mode != .purchase) ? "1" : "0",
            "DJMAX_STEAM_INPROC_GPU": "1",
            "WINE_DO_NOT_CREATE_DXGI_DEVICE_MANAGER": "1",
            // Keep Steam Overlay Present hooks out of normal gameplay.
            "WINEDLLOVERRIDES": dllOverrides.joined(separator: ";")
        ]
        if showMetalHUD {
            env["MTL_HUD_ENABLED"] = "1"
            // Official Apple Metal Performance HUD logging variables (only enabled in debug HUD mode)
            env["MTL_HUD_LOG_ENABLED"] = "1"
            env["MTL_HUD_LOG_SHADER_ENABLED"] = "1"
        }
        if hardwareBGADecoding {
            // Offloads DJMAX BGA video decoding to Apple Silicon's <1W dedicated VideoToolbox media engine.
            // GStreamer valid rank names are NONE/MARGINAL/SECONDARY/PRIMARY/MAX (`HIGH` is ignored).
            env["GST_PLUGIN_FEATURE_RANK"] = "vtdec_hw:MAX,vtdec:PRIMARY"
        }
        return env
    }
}

public enum LauncherPaths {
    public static var appSupportURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("DJMAXMac", isDirectory: true)
    }

    public static var enginesRootURL: URL {
        appSupportURL.appendingPathComponent("Engines", isDirectory: true)
    }

    public static var stockWineRootURL: URL {
        enginesRootURL.appendingPathComponent("wine-baseline", isDirectory: true)
    }

    public static var patchedWineRootURL: URL {
        enginesRootURL.appendingPathComponent("wine-djmax-patched", isDirectory: true)
    }

    public static var stockDXMTRootURL: URL {
        enginesRootURL.appendingPathComponent("dxmt-baseline", isDirectory: true)
    }

    public static var patchedDXMTRootURL: URL {
        enginesRootURL.appendingPathComponent("dxmt-djmax-patched", isDirectory: true)
    }

    public static var defaultBottleURL: URL {
        appSupportURL.appendingPathComponent("Bottles/DJMAX", isDirectory: true)
    }

    public static var defaultSteamLibraryURL: URL {
        BottleManager.internalSteamLibrary(in: defaultBottleURL)
    }

    public static var configFileURL: URL {
        appSupportURL.appendingPathComponent("config.json", isDirectory: false)
    }

    public static var restoreJournalURL: URL {
        appSupportURL.appendingPathComponent("restore-journal.json", isDirectory: false)
    }

    public static var lastHUDLogURL: URL {
        appSupportURL.appendingPathComponent("last-hud-session.log", isDirectory: false)
    }

    // A missing file means first launch. Never persist fallback defaults over a file
    // we cannot read, including newer versions with unfamiliar enum cases.
    private static func validatedConfig(at url: URL) throws -> (config: LauncherConfig, bytes: Data)? {
        let bytes: Data
        do { bytes = try Data(contentsOf: url) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        return (try JSONDecoder().decode(LauncherConfig.self, from: bytes), bytes)
    }

    package static func readConfig(at url: URL = configFileURL) throws -> LauncherConfig? {
        try validatedConfig(at: url)?.config
    }

    public static func loadConfig() -> LauncherConfig {
        (try? readConfig()) ?? LauncherConfig()
    }

    public static func saveConfig(_ config: LauncherConfig, to url: URL = configFileURL) throws {
        let previous = try validatedConfig(at: url)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        if let previous {
            guard previous.bytes != data else { return }
            let backup = url.deletingPathExtension().appendingPathExtension("previous.json")
            try previous.bytes.write(to: backup, options: .atomic)
        }
        try data.write(to: url, options: .atomic)
    }
}
