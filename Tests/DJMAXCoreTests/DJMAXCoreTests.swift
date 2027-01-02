import Testing
import Foundation
import CoreGraphics
@testable import DJMAXCore

@Suite("DJMAXCore Low-Latency & Storage Tests")
struct DJMAXCoreTests {
    @Test("DXMT config & thermal/video environment flags generate accurately")
    func testEnvironmentGeneration() {
        let cfg = LauncherConfig(
            bottleRootPath: "/tmp/djmax-test-bottle",
            steamLibraryPath: "/Volumes/ExternalSSD/DJMAXSteamApps",
            audioBackend: .macCoreASIO,
            latencyPreset: .ultraLow,
            engineTrack: .djmaxPatched,
            targetRefreshRate: 120,
            forceSDR: true,
            lockSampleRate48k: true,
            lockASCIIInputSource: true,
            showMetalHUD: true,
            borderlessWindowed: true,
            hardwareBGADecoding: true,
            lightweightSteamMode: true
        )

        #expect(cfg.buildDXMTConfigString() == "dxgi.forceSDR=True;d3d11.preferredMaxFrameRate=120")

        var unlimitedCfg = cfg
        unlimitedCfg.targetRefreshRate = 0
        unlimitedCfg.forceSDR = false
        #expect(unlimitedCfg.buildDXMTConfigString() == "dxgi.forceSDR=False;d3d11.preferredMaxFrameRate=0")

        let env = cfg.buildLaunchEnvironment(winePrefix: cfg.bottleRootPath)
        #expect(env["WINEESYNC"] == "1")
        #expect(env["WINEMSYNC"] == "1")
        #expect(env["DJMAX_AUDIO_PERIOD_FRAMES"] == "64")
        #expect(env["DJMAX_RAW_KEY_FASTPATH"] == "1")
        #expect(env["DJMAX_STEAM_INPROC_GPU"] == "1")
        #expect(env["WINE_DO_NOT_CREATE_DXGI_DEVICE_MANAGER"] == "1")
        #expect(env["DJMAX_AUDIO_BACKEND"] == nil)
        #expect(env["DJMAX_METAL_MAX_DRAWABLES"] == nil)
        #expect(env["MTL_HUD_ENABLED"] == "1")
        #expect(env["MTL_HUD_LOG_ENABLED"] == "1")
        #expect(env["MTL_HUD_LOG_SHADER_ENABLED"] == "1")
        #expect(env["MTL_HUD_LOGGING_ENABLED"] == nil)
        #expect(env["GST_PLUGIN_FEATURE_RANK"] == "vtdec_hw:MAX,vtdec:PRIMARY")
        #expect(env["DXMT_SHADER_CACHE"] == "1")
        #expect(env["DXMT_SHADER_CACHE_PATH"] == nil)
        #expect(env["WINEDLLOVERRIDES"]?.contains("mscoree=d") == true)
        #expect(env["WINEDLLOVERRIDES"]?.contains("mshtml=d") == true)
        #expect(env["WINEDLLOVERRIDES"]?.contains("winedbg.exe=d") == true)
        #expect(env["WINEDLLOVERRIDES"]?.contains("gameoverlayrenderer64=d") == true)
        #expect(env["WINEDLLOVERRIDES"]?.contains("gameoverlayrenderer=d") == true)
        #expect(env["WINEDLLOVERRIDES"]?.contains("maccoreasio=d") == false)

        var wasapiCfg = cfg
        wasapiCfg.audioBackend = .tunedCoreAudioWASAPI
        wasapiCfg.rawKeyFastpath = false
        let wasapiEnv = wasapiCfg.buildLaunchEnvironment(winePrefix: cfg.bottleRootPath)
        #expect(wasapiEnv["WINEDLLOVERRIDES"]?.contains("maccoreasio=d") == true)
        #expect(wasapiEnv["DJMAX_RAW_KEY_FASTPATH"] == "0")
    }

    @Test("Auto Optimal mode lowers refresh rate and buffer when macOS Low Power Mode is active")
    func testLowPowerModeAutoScaling() {
        let lowPowerMac = HardwareProfile(
            chipName: "Apple M4 Pro",
            memoryGB: 48,
            logicalCores: 14,
            isProOrHigherChip: true,
            displayName: "내장 Liquid Retina XDR 디스플레이",
            displayMaxRefreshHz: 120,
            isLowPowerMode: true
        )
        let normalMac = HardwareProfile(
            chipName: "Apple M4 Pro",
            memoryGB: 48,
            logicalCores: 14,
            isProOrHigherChip: true,
            displayName: "내장 Liquid Retina XDR 디스플레이",
            displayMaxRefreshHz: 120,
            isLowPowerMode: false
        )

        var cfg = LauncherConfig()
        cfg.applyPlayMode(.autoOptimal, hardware: lowPowerMac)
        #expect(cfg.targetRefreshRate == 60)
        #expect(cfg.latencyPreset == .balanced)

        cfg.applyPlayMode(.autoOptimal, hardware: normalMac)
        #expect(cfg.targetRefreshRate == 0)
        #expect(cfg.latencyPreset == .ultraLow)
    }

    @Test("Registry preset registers MacCoreASIO COM driver and safe Windowed mode")
    func testRegistryPresetGeneration() {
        let cfg = LauncherConfig(borderlessWindowed: true)
        let reg = BottleManager.buildDJMAXRegistryPreset(config: cfg)
        #expect(reg.contains("DJMAX Mac CoreASIO"))
        #expect(reg.contains("maccoreasio.dll"))
        #expect(reg.contains("\"Screenmanager Fullscreen mode_h3630240806\"=dword:00000003"))
        #expect(reg.contains("\"RetinaMode\"=\"n\""))
        #expect(reg.contains("\"KeyboardDelay\"=\"0\""))
        #expect(reg.contains("\"mscoree\"=\"\""))
        #expect(reg.contains("\"mshtml\"=\"\""))
        #expect(reg.contains("\"gameoverlayrenderer64\"=\"\""))
        #expect(reg.contains("\"gameoverlayrenderer\"=\"\""))
    }

    @Test("External SSD Steam library symlink redirects steamapps cleanly")
    func testExternalSteamLibrarySymlink() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("djmax-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let bottleURL = tempRoot.appendingPathComponent("Bottle", isDirectory: true)
        let externalAppsURL = tempRoot.appendingPathComponent("ExternalSSD/DJMAXSteamApps", isDirectory: true)

        let msg = try BottleManager.configureSteamLibraryStorage(
            bottleURL: bottleURL,
            targetSteamLibraryPath: externalAppsURL.path
        )
        #expect(msg.contains("연결 완료"))

        let steamAppsLink = bottleURL.appendingPathComponent("drive_c/Program Files (x86)/Steam/steamapps")
        let attrs = try fm.attributesOfItem(atPath: steamAppsLink.path)
        #expect(attrs[.type] as? FileAttributeType == .typeSymbolicLink)

        // Switching back to the internal default steamapps path must remove the symlink and create a real directory
        let revertMsg = try BottleManager.configureSteamLibraryStorage(
            bottleURL: bottleURL,
            targetSteamLibraryPath: steamAppsLink.path
        )
        #expect(revertMsg.contains("기본 Bottle 내부"))
        let revertedAttrs = try fm.attributesOfItem(atPath: steamAppsLink.path)
        #expect(revertedAttrs[.type] as? FileAttributeType == .typeDirectory)
    }

    @Test("CoreAudio telemetry probes active MacBook output device or reports clean error in headless CI")
    func testAudioTelemetryMath() {
        let sample = AudioDeviceTelemetry(
            deviceID: 1,
            deviceName: "MacBook Pro Speakers",
            transportType: "Built-in",
            isBluetooth: false,
            sampleRateHz: 48_000.0,
            bufferFrameSize: 64,
            minBufferFrameSize: 16,
            maxBufferFrameSize: 4096,
            deviceLatencyFrames: 24,
            streamLatencyFrames: 8,
            safetyOffsetFrames: 24
        )
        #expect(sample.isNative48kHz)
        // (64 + 24 + 8 + 24) / 48000 * 1000 = 120 / 48 = 2.5 ms
        #expect(abs(sample.totalEstimatedLatencyMs - 2.5) < 0.001)
    }

    @Test("Legacy config JSON without hideOtherAppsOnLaunch decodes cleanly with default false")
    func testLegacyConfigDecoding() throws {
        let legacyJSON = #"{"playMode":"auto_optimal","targetRefreshRate":0}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(LauncherConfig.self, from: legacyJSON)
        #expect(decoded.playMode == .autoOptimal)
        #expect(decoded.targetRefreshRate == 0)
        #expect(decoded.hideOtherAppsOnLaunch == false)
        #expect(decoded.autoFocusModeWithShortcuts == false)
        #expect(decoded.rawKeyFastpath == true)
    }

    @Test("SystemRestoreJournal preserves multi-device audio entries and decodes legacy journals cleanly")
    func testRestoreJournalAudioDeviceID() throws {
        let entries = [
            AudioDeviceRestoreEntry(deviceID: 81, previousSampleRateHz: 48_000.0, previousBufferFrames: 512),
            AudioDeviceRestoreEntry(deviceID: 95, previousSampleRateHz: 44_100.0, previousBufferFrames: 256)
        ]
        let journal = SystemRestoreJournal(
            previousAudioDeviceID: 81,
            previousSampleRateHz: 48_000.0,
            previousBufferFrames: 512,
            audioDevices: entries,
            previousInputSourceID: "com.apple.inputmethod.Korean.2SetKorean",
            enabledFocusShortcut: true
        )
        let data = try JSONEncoder().encode(journal)
        let roundtrip = try JSONDecoder().decode(SystemRestoreJournal.self, from: data)
        #expect(roundtrip.previousAudioDeviceID == 81)
        #expect(roundtrip.audioDevices?.count == 2)
        #expect(roundtrip.audioDevices?[1].deviceID == 95)
        #expect(roundtrip.audioDevices?[1].previousSampleRateHz == 44_100.0)
        #expect(roundtrip.enabledFocusShortcut == true)

        let legacyJSON = #"{"timestamp":0,"previousSampleRateHz":44100,"hadExplicitPressAndHoldValue":false}"#.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(SystemRestoreJournal.self, from: legacyJSON)
        #expect(decodedLegacy.previousAudioDeviceID == nil)
        #expect(decodedLegacy.audioDevices == nil)
        #expect(decodedLegacy.previousSampleRateHz == 44100.0)

        // Verify recovery skips PressAndHold restoration when modifiedPressAndHold == false
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("djmax-watchdog-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let noInputJournal = SystemRestoreJournal(
            audioDevices: [],
            hadExplicitPressAndHoldValue: false,
            modifiedPressAndHold: false
        )
        let noInputURL = tmpDir.appendingPathComponent("no-input-journal.json")
        try WatchdogGuard.saveJournal(noInputJournal, to: noInputURL)
        let logs = WatchdogGuard.recoverIfNeeded(journalURL: noInputURL)
        #expect(!logs.contains(where: { $0.contains("PressAndHold") }))
    }

    @Test("Native libproc matchingProcessIDs & DispatchSource waitForProcessExit work without spawning pgrep")
    func testNativeProcessMonitoring() async throws {
        let marker = "djmax-native-watch-\(UUID().uuidString)"
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", "sleep 0.35; printf '' '\(marker)'"]
        try child.run()
        let pid = child.processIdentifier

        let found = BottleManager.matchingProcessIDs(matching: marker)
        #expect(found.contains(pid))
        #expect(BottleManager.isProcessRunning(matching: marker))

        await BottleManager.waitForProcessExit(pid: pid, periodicIntervalSeconds: 5.0)
        // The kernel already reported exit. A second wait on a different
        // cooperative thread can hang Foundation's Process run loop.
        #expect(!BottleManager.isProcessRunning(matching: marker))

        // Verify a non-Wine shell mentioning "DJMAX RESPECT V.exe" in its arguments never triggers false positives
        let decoy = Process()
        decoy.executableURL = URL(fileURLWithPath: "/bin/sh")
        decoy.arguments = ["-c", "sleep 0.35; printf '' 'DJMAX RESPECT V.exe' '\(marker)'"]
        try decoy.run()
        let decoyPID = decoy.processIdentifier
        #expect(!BottleManager.matchingProcessIDs(matching: "DJMAX RESPECT V.exe").contains(decoyPID))
        await BottleManager.waitForProcessExit(pid: decoyPID, periodicIntervalSeconds: 5.0)
        #expect(!BottleManager.isProcessRunning(matching: marker))

        // Verify proc_listallpids scans ALL running processes (including user-owned launchd children across full PID table)
        #expect(!BottleManager.matchingProcessIDs(matching: "Finder").isEmpty || !BottleManager.matchingProcessIDs(matching: "Dock").isEmpty)
    }

    @Test("MetalHUDReportParser checks adjacent frame holes, rejects header-only memory values, and tracks streaks")
    func testMetalHUDReportParser() {
        // Line 1: frames 100..103 (4 pairs) -> next expected = 104
        // Line 2: header-only (512 MB GPU memory must NEVER be misread as 512ms interval!)
        // Line 3: frames 120..123 (4 pairs) -> after malformed line, valid samples only
        let sampleWithMalformed = """
        metal-HUD: 100,512.00,600.00,4.16,0.72,4.18,0.74,16.67,0.73,17.20,0.95
        metal-HUD: 104,512.00,600.00
        metal-HUD: 120,512.00,601.50,4.15,0.70,4.19,0.75,26.10,1.10,4.17,0.71
        shader compile pipeline event
        """
        let malformedReport = MetalHUDReportParser.parse(text: sampleWithMalformed)
        #expect(malformedReport != nil)
        #expect(malformedReport?.validLineCount == 2)
        #expect(malformedReport?.malformedLineCount == 1)
        #expect(malformedReport?.collectedSamples == 8)
        #expect(malformedReport?.intervalMaxMs == 26.10) // 512.00 MB NOT counted as interval!
        #expect(malformedReport?.intervalP999Ms == nil)  // < 1000 samples -> insufficient for p99.9
        #expect(malformedReport?.atLeast16_67ms == 3)
        #expect(malformedReport?.over16_67ms == 2)
        #expect(malformedReport?.longestConsecutive16_67ms == 2)
        #expect(malformedReport?.sessionShaderCompileLines == 1)

        // Adjacent-line hole test: Line 1 = frames 100..103 (4 pairs, ends at 104), Line 2 starts at 107 -> 3 missing holes, span = 11
        let sampleWithHole = """
        metal-HUD: 100,8.50,194.39,8.33,0.04,8.33,0.04,8.33,0.04,8.33,0.04
        metal-HUD: 107,8.50,194.39,8.33,0.04,13.00,0.05,8.33,0.04,8.33,0.04
        """
        let holeReport = MetalHUDReportParser.parse(text: sampleWithHole)
        #expect(holeReport?.collectedSamples == 8)
        #expect(holeReport?.missingFrameHoles == 3)
        #expect(holeReport?.expectedFrameSpan == 11)
        #expect(holeReport?.hasMissingSamples == true)
        #expect(holeReport?.over12_50ms == 1)

        // Header-only log returns nil (never fabricates intervals from memory MB)
        #expect(MetalHUDReportParser.parse(text: "metal-HUD: 10,512.00,1024.00\n") == nil)

        // Slicing with skipLeadingLines excludes the first line
        let sliced = MetalHUDReportParser.parse(text: sampleWithHole, skipLeadingLines: 1)
        #expect(sliced?.logLineCount == 1)
        #expect(sliced?.collectedSamples == 4)
        #expect(sliced?.missingFrameHoles == 0)

        // Verify HUD log handle preserves the exact file inode when reusing a running Steam session (prevents 0-byte log loss)
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("djmax-hud-inode-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let hudURL = tmpDir.appendingPathComponent("last-hud-session.log")
        if let fh1 = BottleManager.openHUDLogFileHandle(at: hudURL, reuseExistingSession: false) {
            fh1.write(Data("line1\n".utf8))
            let attrs1 = try? FileManager.default.attributesOfItem(atPath: hudURL.path)
            let inode1 = attrs1?[.systemFileNumber] as? UInt64
            // Reusing Steam opens same inode with O_APPEND without unlinking fh1's target file
            if let fh2 = BottleManager.openHUDLogFileHandle(at: hudURL, reuseExistingSession: true) {
                fh2.write(Data("line2\n".utf8))
                try? fh2.close()
            }
            fh1.write(Data("line3\n".utf8))
            try? fh1.close()
            let attrs2 = try? FileManager.default.attributesOfItem(atPath: hudURL.path)
            let inode2 = attrs2?[.systemFileNumber] as? UInt64
            #expect(inode1 != nil && inode1 == inode2)
            let combined = (try? String(contentsOf: hudURL, encoding: .utf8)) ?? ""
            #expect(combined.contains("line1") && combined.contains("line2") && combined.contains("line3"))
        } else {
            Issue.record("Failed to open initial HUD log handle")
        }
    }

    @Test("PrebuiltEngineRelease resolves pinned GitHub Release URLs and parses SHA-256 checksums")
    func testPrebuiltEngineReleaseMetadata() {
        let rel = PrebuiltEngineRelease.pinned()
        #expect(rel.tag == "v0.2.11")
        #expect(PrebuiltEngineRelease.pinned(tag: "v0.2.0").pinnedSHA256 == nil)
        #expect(rel.archiveURL.absoluteString == "https://github.com/hangyodong123/djmax-respect-v-on-macos/releases/download/v0.2.11/djmax-mac-engine-v0.2.11.tar.xz")
        #expect(rel.checksumURL.absoluteString == "https://github.com/hangyodong123/djmax-respect-v-on-macos/releases/download/v0.2.11/djmax-mac-engine-v0.2.11.tar.xz.sha256")
        #expect(rel.pinnedSHA256 == PrebuiltEngineRelease.defaultPinnedSHA256)
        #expect(rel.pinnedSHA256?.count == 64)

        let validLine = "a1b2c3d4e5f60718293a4b5c6d7e8f90123456789abcdef0123456789abcdef0  djmax-mac-engine-v0.2.11.tar.xz\n"
        #expect(PrebuiltEngineRelease.parseSHA256Checksum(from: validLine) == "a1b2c3d4e5f60718293a4b5c6d7e8f90123456789abcdef0123456789abcdef0")
        #expect(PrebuiltEngineRelease.parseSHA256Checksum(from: "not-a-hash file.tar.xz") == nil)
    }

    @Test("Only supported prebuilt engines can upgrade to v0.2.11")
    func testLegacyEngineUpdateEligibility() {
        #expect(PrebuiltEngineRelease.supportsEngineUpdate(from: "v0.2.0"))
        #expect(PrebuiltEngineRelease.supportsEngineUpdate(from: "v0.2.7"))
        for tag: String? in [nil, "local", "v0.2.8", "v0.2.11", "v0.3.0"] {
            #expect(!PrebuiltEngineRelease.supportsEngineUpdate(from: tag))
        }
    }

    @Test("ASIO update can resume, leaves an unprovisioned Bottle alone and rejects custom or linked DLLs")
    func testLegacyASIOUpdateGuards() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let current = root.appendingPathComponent("current")
        let verified = root.appendingPathComponent("verified")
        let bottle = root.appendingPathComponent("bottle")
        let dll = "lib/wine/x86_64-windows/maccoreasio.dll"
        let system = bottle.appendingPathComponent("drive_c/windows/system32/maccoreasio.dll")
        for engine in [current, verified] {
            for path in EngineManager.legacyEngineHashes.keys {
                let url = engine.appendingPathComponent(path)
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(path.utf8).write(to: url)
            }
        }
        func update() throws {
            try EngineManager.updateLegacyEngine(engine: current, bottle: bottle, verifiedEngine: verified)
        }
        let license = current.appendingPathComponent("LICENSES/COPYING.LIB")
        try fm.removeItem(at: license)
        #expect(throws: Error.self) {
            try EngineManager.updateLegacyEngine(engine: current, bottle: bottle, verifiedEngine: verified) {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        #expect(!fm.fileExists(atPath: license.path))
        try update()
        #expect(fm.fileExists(atPath: license.path))
        #expect(!fm.fileExists(atPath: bottle.path))
        try fm.createDirectory(at: system.deletingLastPathComponent(), withIntermediateDirectories: true)
        let custom = Data("custom build".utf8)
        try custom.write(to: system)
        #expect(throws: EngineManagerError.self) { try update() }
        #expect(try Data(contentsOf: system) == custom)
        try fm.removeItem(at: system)
        try fm.createSymbolicLink(at: system, withDestinationURL: current.appendingPathComponent(dll))
        #expect(throws: EngineManagerError.self) { try update() }
        #expect(try fm.destinationOfSymbolicLink(atPath: system.path) == current.appendingPathComponent(dll).path)
    }

    @Test("Archive entry validator rejects path traversal and absolute paths")
    func testTarArchiveEntryValidation() throws {
        try EngineManager.validateTarArchiveEntries([
            "wine-djmax-patched/",
            "wine-djmax-patched/bin/wine",
            "wine-djmax-patched/lib/wine/x86_64-unix/maccoreasio.so"
        ])

        for unsafeEntry in ["../escape.txt", "/etc/passwd", "wine-djmax-patched/../../escape", "bad\0name"] {
            do {
                try EngineManager.validateTarArchiveEntries(["wine-djmax-patched/bin/wine", unsafeEntry])
                Issue.record("Expected EngineManagerError.unsafeArchiveEntry for \(unsafeEntry)")
            } catch let err as EngineManagerError {
                if case .unsafeArchiveEntry = err {
                    // Expected rejection
                } else {
                    Issue.record("Unexpected EngineManagerError: \(err)")
                }
            }
        }
    }

    @Test("WatchdogGuard aborts without mutating system settings if write-ahead journal cannot be saved")
    func testWatchdogWriteAheadJournalAbort() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("djmax-wa-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // Create a regular file at `blocker` so `blocker/restore-journal.json` cannot be created as a directory
        let blockerFile = tmpDir.appendingPathComponent("blocker")
        try Data("not-a-directory".utf8).write(to: blockerFile)
        let unwritableJournalURL = blockerFile.appendingPathComponent("restore-journal.json")

        let cfg = LauncherConfig(lockSampleRate48k: true, lockASCIIInputSource: true, autoFocusModeWithShortcuts: false)
        let logs = WatchdogGuard.applySessionOptimizations(config: cfg, journalURL: unwritableJournalURL)
        #expect(logs.contains(where: { $0.contains("복구 저널 선저장에 실패") }))
        #expect(!logs.contains(where: { $0.contains("비활성화 완료") }))
    }

    @Test("Engine download fails closed when SHA-256 checksum cannot be fetched")
    func testPrebuiltEngineRequiresChecksum() async {
        let brokenRelease = PrebuiltEngineRelease(
            tag: "v0.0.0-test",
            archiveURL: URL(string: "http://127.0.0.1:1/missing.tar.xz")!,
            checksumURL: URL(string: "http://127.0.0.1:1/missing.tar.xz.sha256")!
        )
        do {
            _ = try await EngineManager.downloadAndInstallPrebuiltEngine(release: brokenRelease) { _ in }
            Issue.record("Expected EngineManagerError.checksumUnavailable when checksum URL fails")
        } catch let err as EngineManagerError {
            if case .checksumUnavailable = err {
                // Expected fail-closed behavior
            } else {
                Issue.record("Unexpected EngineManagerError: \(err)")
            }
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test("Watchdog recovery logs failure honestly and retains failed entries in journal")
    func testWatchdogRecoveryPreservesFailedEntries() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("djmax-watchdog-fail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let bogusInputID = "com.example.djmax.nonexistent.inputsource"
        let journal = SystemRestoreJournal(
            audioDevices: [],
            previousInputSourceID: bogusInputID,
            hadExplicitPressAndHoldValue: false,
            modifiedPressAndHold: false
        )
        let journalURL = tmpDir.appendingPathComponent("failed-recovery.json")
        try WatchdogGuard.saveJournal(journal, to: journalURL)

        let logs = WatchdogGuard.recoverIfNeeded(journalURL: journalURL)
        #expect(logs.contains(where: { $0.contains("실패") && $0.contains(bogusInputID) }))
        #expect(!logs.contains(where: { $0.contains("원상복구 완료 (\(bogusInputID))") }))
        #expect(FileManager.default.fileExists(atPath: journalURL.path))

        let remainingData = try Data(contentsOf: journalURL)
        let remaining = try JSONDecoder().decode(SystemRestoreJournal.self, from: remainingData)
        #expect(remaining.previousInputSourceID == bogusInputID)
        #expect(remaining.modifiedPressAndHold == false)
    }

    @Test("One purchase launch changes only the overlay DLL policy and preserves saved settings")
    func testPurchaseOverlayIsEphemeral() throws {
        for track in [EngineTrack.djmaxPatched, .stockBaseline] {
            let config = LauncherConfig(engineTrack: track, targetRefreshRate: 0, showMetalHUD: true)
            let before = config.buildLaunchEnvironment(winePrefix: "/tmp/test")
            var expected = before
            expected["WINEDLLOVERRIDES"] = try #require(before["WINEDLLOVERRIDES"])
                .replacingOccurrences(of: "gameoverlayrenderer64=d", with: "gameoverlayrenderer64=n")
                .replacingOccurrences(of: "gameoverlayrenderer=d", with: "gameoverlayrenderer=n")
            let purchase = config.buildLaunchEnvironment(winePrefix: "/tmp/test", mode: .purchase)
            #expect(purchase == expected)
            #expect(purchase != before)
            let restored = try JSONDecoder().decode(LauncherConfig.self, from: JSONEncoder().encode(config))
            #expect(restored.buildLaunchEnvironment(winePrefix: "/tmp/test") == before)
            #expect(config.buildLaunchEnvironment(winePrefix: "/tmp/test", mode: .steamOnly) == before)
            #expect(config.buildLaunchEnvironment(winePrefix: "/tmp/test", mode: .game) == before)
            #expect(BottleManager.buildDJMAXRegistryPreset(config: config).contains("\"gameoverlayrenderer64\"=\"\""))
        }
    }

    @Test("Checkout opens DJMAX directly with full Steam UI without changing normal launch flags")
    func testPurchaseSteamArguments() {
        for lightweight in [false, true] {
            let config = LauncherConfig(lightweightSteamMode: lightweight)
            let checkout = BottleManager.steamArguments(config: config, mode: .purchase)
            #expect(Array(checkout.suffix(2)) == ["-applaunch", "960170"])
            for flag in ["-silent", "-nochatui", "-nofriendsui"] {
                #expect(!checkout.contains(flag))
            }
            let standard = BottleManager.steamArguments(config: config, mode: .game)
            #expect(standard.contains("-silent") == lightweight)
            #expect(standard.contains("-nofriendsui") == lightweight)
            #expect(standard.contains("-nochatui") == lightweight)
            let steam = BottleManager.steamArguments(config: config, mode: .steamOnly)
            #expect(!steam.contains("-silent"))
            #expect(!steam.contains("-applaunch"))
        }
    }

    @Test("Wine task names can be the executable itself or a truncated name")
    func testSteamProcessNamePreFilter() {
        func matches(_ name: String, _ exe: String = "steam.exe") -> Bool {
            name.withCString {
                BottleManager.procNameLooksLikeWine($0, length: name.utf8.count, targetExe: Array(exe.lowercased().utf8))
            }
        }
        #expect(matches("steam.exe"))
        #expect(matches("Steam.EXE"))
        #expect(matches("wine64-preloader"))
        #expect(matches("steamwebhelper.", "steamwebhelper.exe"))
        #expect(matches("DJMAX RESPECT V", "DJMAX RESPECT V.exe"))
        #expect(matches("DJMAX RESPECT V.exe", "DJMAX RESPECT V.exe"))
        #expect(!matches("steamwebhelper.exe"))
        #expect(!matches("steam.exe.bak"))
        #expect(!matches("Steam Helper"))
        #expect(!matches("launchd"))
    }

    @Test("Purchase and normal launches never reuse each other's active Steam via IPC")
    func testPurchaseSessionBoundaries() throws {
        func stamp(_ mode: SteamLaunchMode) throws -> BottleManager.SteamEnvStamp {
            let env = LauncherConfig().buildLaunchEnvironment(winePrefix: "/tmp/test", mode: mode)
            let value = BottleManager.SteamEnvStamp(engineTrack: "djmax_patched", audioPeriodFrames: 64,
                showMetalHUD: false, hardwareBGADecoding: true, targetRefreshRate: 0, forceSDR: true,
                dllOverrides: try #require(env["WINEDLLOVERRIDES"]), rawKeyFastpath: "1")
            return try JSONDecoder().decode(BottleManager.SteamEnvStamp.self, from: JSONEncoder().encode(value))
        }
        let normal = try stamp(.game)
        let purchase = try stamp(.purchase)
        #expect(!normal.allowsOverlay)
        #expect(purchase.allowsOverlay)
        for mode in [SteamLaunchMode.game, .steamOnly, .purchase] {
            try BottleManager.validateOverlaySession(mode: mode, previousStamp: purchase, steamActive: false, gameActive: false)
            for (steam, game) in [(true, false), (true, true), (false, true)] {
                #expect(throws: BottleManagerError.self) {
                    try BottleManager.validateOverlaySession(mode: mode, previousStamp: purchase, steamActive: steam, gameActive: game)
                }
                if mode == .purchase {
                    for prior in [normal, nil] {
                        #expect(throws: BottleManagerError.self) {
                            try BottleManager.validateOverlaySession(mode: mode, previousStamp: prior, steamActive: steam, gameActive: game)
                        }
                    }
                } else {
                    try BottleManager.validateOverlaySession(mode: mode, previousStamp: normal, steamActive: steam, gameActive: game)
                }
            }
        }
    }

    @Test("Stale headless -silent Steam sessions are always restarted while live visible Steam sessions are reused")
    func testStaleSilentSteamRestartPolicy() {
        let baseStamp = BottleManager.SteamEnvStamp(
            engineTrack: "djmax_patched",
            audioPeriodFrames: 64,
            showMetalHUD: false,
            hardwareBGADecoding: true,
            targetRefreshRate: 0,
            forceSDR: true,
            dllOverrides: "mscoree=d",
            rawKeyFastpath: "1"
        )
        var changedStamp = baseStamp
        changedStamp = BottleManager.SteamEnvStamp(
            engineTrack: "djmax_patched",
            audioPeriodFrames: 128,
            showMetalHUD: false,
            hardwareBGADecoding: true,
            targetRefreshRate: 0,
            forceSDR: true,
            dllOverrides: "mscoree=d",
            rawKeyFastpath: "1"
        )

        // Visible Steam UI (`Steam 열기`) with identical settings -> reuse live session
        #expect(!BottleManager.shouldRestartExistingSteam(previousStamp: baseStamp, desiredStamp: baseStamp, isSilentBackgroundSteam: false))
        // Headless `-silent` Steam leftover -> always restart even when settings match
        #expect(BottleManager.shouldRestartExistingSteam(previousStamp: baseStamp, desiredStamp: baseStamp, isSilentBackgroundSteam: true))
        // Settings changed -> always restart
        #expect(BottleManager.shouldRestartExistingSteam(previousStamp: baseStamp, desiredStamp: changedStamp, isSilentBackgroundSteam: false))
        // Missing stamp -> always restart
        #expect(BottleManager.shouldRestartExistingSteam(previousStamp: nil, desiredStamp: baseStamp, isSilentBackgroundSteam: false))
    }

    @Test("SyncProfileStore remembers per-device profiles and converts CoreAudio latency delta at 1ms per DJMAX step")
    func testDeviceSyncProfileAutoConversion() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("djmax-sync-profile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fileURL = tmpDir.appendingPathComponent("sync-profiles.json")

        let speakerProfile = DeviceSyncProfile(
            audioDeviceName: "MacBook Pro 스피커",
            displayName: "내장 Retina 디스플레이",
            displayRefreshHz: 120,
            measuredAudioLatencyMs: 17.96,
            judgmentTiming: 2
        )
        let saved = try SyncProfileStore.upsertProfile(speakerProfile, at: fileURL)
        #expect(saved.count == 1)

        // Exact match returns saved profile directly
        let exact = SyncProfileStore.resolveRecommendation(
            profiles: saved,
            audioDeviceName: "MacBook Pro 스피커",
            currentAudioLatencyMs: 17.96,
            displayName: "내장 Retina 디스플레이",
            displayRefreshHz: 120
        )
        #expect(exact.suggestedJudgmentTiming == 2)

        // Switching to wired earphones (4.04ms = 13.92ms faster) raises judgment timing by +14 -> +16
        let converted = SyncProfileStore.resolveRecommendation(
            profiles: saved,
            audioDeviceName: "외장 헤드폰",
            currentAudioLatencyMs: 4.04,
            displayName: "내장 Retina 디스플레이",
            displayRefreshHz: 120
        )
        #expect(converted.suggestedJudgmentTiming == 16)
    }

    @Test("LaneNoteTracker achieves sub-millisecond arrival prediction while ignoring uniform vertical key beams")
    func testLaneNoteTrackerSubMillisecondPrecision() {
        let w = 640
        let h = 480
        let bpr = w * 4
        let layout = GearLayoutConfig(
            buttonMode: .fourB,
            gearLeft: 0.25,
            gearRight: 0.75,
            gearTop: 0.05,
            judgmentLineY: 0.80
        )
        let tracker = LaneNoteTracker(layout: layout)

        let judgeY = Double(h) * layout.judgmentLineY // 384.0 px
        let speedPxPerSec = 900.0
        let trueArrivalSec = 0.500 // note center hits y=384.0 at exact t=0.500s

        var buffer = [UInt8](repeating: 0, count: h * bpr)
        var emitted: [NoteArrivalEvent] = []

        // Render 40 frames at 60fps (t = 0.000 .. 0.650s) with:
        // - Lane 1: real bright falling note bar (height 14px)
        // - Lane 2: constant bright uniform vertical key beam (must produce 0 false arrivals!)
        for f in 0..<40 {
            let t = Double(f) / 60.0
            _ = buffer.withUnsafeMutableBytes { raw in
                memset(raw.baseAddress!, 0, raw.count)
            }

            // Lane 2 uniform vertical key beam (lum = 60 across entire height)
            let lane2X0 = Int(Double(w) * (0.25 + 0.5 * 2.0 / 4.0))
            let lane2X1 = Int(Double(w) * (0.25 + 0.5 * 3.0 / 4.0))
            for y in 0..<h {
                for x in lane2X0..<lane2X1 {
                    let off = y * bpr + x * 4
                    buffer[off] = 80; buffer[off + 1] = 60; buffer[off + 2] = 40; buffer[off + 3] = 255
                }
            }

            // Lane 0: asymmetric bright white note (brighter bottom half like Blue Sky white note, height 21px)
            let noteY = judgeY - speedPxPerSec * (trueArrivalSec - t)
            let lane0X0 = Int(Double(w) * (0.25 + 0.5 * 0.0 / 4.0)) + 4
            let lane0X1 = Int(Double(w) * (0.25 + 0.5 * 1.0 / 4.0)) - 4
            // Lane 1: 3-stripe darker blue note (bright top/mid/bottom rims with lum=90 interior, exact Blue Sky blue profile!)
            let lane1X0 = Int(Double(w) * (0.25 + 0.5 * 1.0 / 4.0)) + 4
            let lane1X1 = Int(Double(w) * (0.25 + 0.5 * 2.0 / 4.0)) - 4
            let yLo = max(0, Int((noteY - 10.0).rounded()))
            let yHi = min(h - 1, Int((noteY + 10.0).rounded()))
            if yLo <= yHi {
                for y in yLo...yHi {
                    let dy = Double(y) - noteY
                    let whiteLum: UInt8 = dy > 2.0 ? 250 : 195
                    for x in lane0X0..<lane0X1 {
                        let off = y * bpr + x * 4
                        buffer[off] = whiteLum; buffer[off + 1] = whiteLum; buffer[off + 2] = whiteLum; buffer[off + 3] = 255
                    }
                    let isRimOrCenter = abs(dy) >= 8.0 || abs(dy) <= 1.5
                    let blueLum: UInt8 = isRimOrCenter ? 175 : 90
                    for x in lane1X0..<lane1X1 {
                        let off = y * bpr + x * 4
                        buffer[off] = 240; buffer[off + 1] = blueLum; buffer[off + 2] = 55; buffer[off + 3] = 255
                    }
                }
            }

            buffer.withUnsafeBufferPointer { ptr in
                emitted.append(contentsOf: tracker.processBGRAFrame(
                    baseAddress: ptr.baseAddress!,
                    width: w,
                    height: h,
                    bytesPerRow: bpr,
                    timestampSec: t
                ))
            }
        }

        // Both Lane 0 (white) and Lane 1 (3-stripe blue) detected with ZERO false triggers on Lane 2 key beam,
        // and white vs blue chord arrival agreement must be < 0.8ms (fixes 15ms Blue Sky skin split!)
        #expect(emitted.count == 2)
        let arr0 = emitted.first(where: { $0.lane == 0 })
        let arr1 = emitted.first(where: { $0.lane == 1 })
        #expect(arr0 != nil && arr1 != nil)
        if let arr0, let arr1 {
            #expect(abs(arr0.arrivalTimeSec - trueArrivalSec) * 1000.0 < 1.5)
            #expect(abs(arr1.arrivalTimeSec - trueArrivalSec) * 1000.0 < 1.5)
            #expect(abs(arr0.arrivalTimeSec - arr1.arrivalTimeSec) * 1000.0 < 0.8)
            #expect(abs(arr1.scrollSpeedPxPerSec - speedPxPerSec) < 25.0)
        }
    }

    @Test("SyncEstimator computes accurate recommended judgment timing, filters chatter, and solves ML zero bias")
    func testSyncEstimatorAndZeroBiasML() {
        var arrivals: [NoteArrivalEvent] = []
        var keys: [LaneKeyPressEvent] = []

        // 160 notes across 4 lanes, pressed consistently -12.0ms (FAST) with small ±3ms deterministic spread
        let offsets = [-15.0, -13.0, -12.0, -11.0, -9.0]
        for i in 0..<160 {
            let lane = i % 4
            let tArr = 1.0 + Double(i) * 0.25
            let errMs = offsets[i % offsets.count]
            let tPress = tArr + errMs / 1000.0
            arrivals.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: tArr, scrollSpeedPxPerSec: 1200, observations: 8, fitResidualPx: 0.5))
            keys.append(LaneKeyPressEvent(lane: lane, timestampSec: tPress, isDown: true))
            keys.append(LaneKeyPressEvent(lane: lane, timestampSec: tPress + 0.05, isDown: false))
            // Inject a switch-chatter bounce 10ms after release on every 20th note (must be filtered out)
            if i % 20 == 0 {
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: tPress + 0.06, isDown: true))
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: tPress + 0.08, isDown: false))
            }
        }

        let report = SyncEstimator.analyze(
            arrivals: arrivals,
            keyEvents: keys,
            currentInGameTiming: 2,
            fallbackZeroBiasAtTimingZeroMs: -2.0,
            expectedLaneCount: 4,
            baselineCIHalfWidthMs: 1.5
        )
        #expect(report.matchedNotes == 160)
        #expect(report.chatterCount == 8)
        #expect(report.silentLaneIndices.isEmpty)
        #expect(report.hasCalibratedZeroBias == true)
        #expect(abs(report.effectiveMeanErrorMs - (-12.0)) < 0.5)
        // Hitting 12ms FAST at +2 -> recommends +14 (+12 adjustment)
        #expect(report.recommendedInGameTiming == 14)
        #expect(report.timingDelta == 12)
        #expect(report.confidence == .high)

        // Re-testing after user applies recommended +14 (visual rawError unchanged at -12ms, 0 FAST/SLOW labels):
        // B_0 = -2.0 + T(+14) = +12.0 -> effectiveMean = -12.0 + 12.0 = 0.0ms -> keeps +14 (delta == 0)!
        let verifiedCentered = SyncEstimator.analyze(
            arrivals: arrivals,
            keyEvents: keys,
            currentInGameTiming: 14,
            fallbackZeroBiasAtTimingZeroMs: report.captureZeroBiasAtTimingZeroMs,
            expectedLaneCount: 4
        )
        #expect(abs(verifiedCentered.effectiveMeanErrorMs) < 0.5)
        #expect(verifiedCentered.recommendedInGameTiming == 14)
        #expect(verifiedCentered.timingDelta == 0)

        // Verify uncalibrated zero bias guard & silent-lane mismatch detection (e.g. DFJK vs DFKL where L3 has 0 hits)
        let keysWithoutLane2 = keys.filter { $0.lane != 2 }
        let mismatchReport = SyncEstimator.analyze(
            arrivals: arrivals,
            keyEvents: keysWithoutLane2,
            currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: nil,
            expectedLaneCount: 4
        )
        #expect(mismatchReport.silentLaneIndices == [2])
        #expect(mismatchReport.hasCalibratedZeroBias == false)
        #expect(mismatchReport.confidence == .low)

        // Verify ML zero-bias solver recovers a large +42.0ms ScreenCaptureKit + line offset from FAST/SLOW boundary labels
        let trueBias = 42.0
        var hits: [MatchedNoteHit] = []
        for idx in 0..<120 {
            // Spread raw errors from -100ms to +10ms; true game error = raw + trueBias (-58ms .. +52ms)
            let raw = -100.0 + Double(idx) * (110.0 / 119.0)
            let gameErr = raw + trueBias
            let label: Int = gameErr < -41.67 ? -1 : (gameErr > 41.67 ? 1 : 0)
            hits.append(MatchedNoteHit(lane: idx % 4, arrivalTimeSec: Double(idx), pressTimeSec: Double(idx) + raw / 1000.0, rawErrorMs: raw, gameLabel: label))
        }
        let solved = SyncEstimator.solveCaptureZeroBiasML(hits: hits)
        #expect(solved != nil)
        if let solved {
            #expect(abs(solved - trueBias) <= 1.5)
        }

        // Verify two-pass centered matching prevents 16th-note jack press stealing under -35ms capture lag!
        var jackArrivals: [NoteArrivalEvent] = []
        var jackKeys: [LaneKeyPressEvent] = []
        for i in 0..<40 {
            let tArr = 2.0 + Double(i) * 0.100 // 100ms rapid single-lane jack (150 BPM 16ths)
            let rawMs = (i == 10) ? -55.0 : -35.0 // Note 10 hit 20ms early (-55ms raw); next press is at +65ms from Note 10
            let tPress = tArr + rawMs / 1000.0
            jackArrivals.append(NoteArrivalEvent(lane: 0, arrivalTimeSec: tArr, scrollSpeedPxPerSec: 1200, observations: 8, fitResidualPx: 0.4))
            jackKeys.append(LaneKeyPressEvent(lane: 0, timestampSec: tPress, isDown: true))
            jackKeys.append(LaneKeyPressEvent(lane: 0, timestampSec: tPress + 0.03, isDown: false))
        }
        let jackReport = SyncEstimator.analyze(
            arrivals: jackArrivals,
            keyEvents: jackKeys,
            currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: 35.0,
            expectedLaneCount: 1
        )
        #expect(jackReport.matchedNotes == 40)
        #expect(abs(jackReport.rawMedianErrorMs - (-35.0)) < 0.5)
        #expect(abs(jackReport.effectiveMeanErrorMs) < 1.0)

        // Verify one-sided low-label ML calibration (only 4 FAST labels, 0 SLOW, no prior B0) in calibrateBaseline mode
        let sparseLabels = (0..<4).map { idx in
            GameJudgmentLabelEvent(timestampSec: 1.0 + Double(idx * 4) * 0.25 + 0.03, isFast: true)
        }
        let sparseReport = SyncEstimator.analyze(
            arrivals: arrivals,
            keyEvents: keys,
            gameLabels: sparseLabels,
            mode: .calibrateBaseline,
            currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: nil,
            expectedLaneCount: 4
        )
        #expect(sparseReport.zeroBiasLockedFromLabels == true)
        #expect(sparseReport.confidence == .low)
    }

    @Test("selectDJMAXWindowIndex strictly picks DJMAX Wine window and rejects larger IDE/Launcher windows")
    func testSelectDJMAXWindowRejectsDecoyIDEWindow() {
        let candidates: [LiveSyncCalibrator.CaptureWindowCandidate] = [
            // Larger Antigravity IDE window whose title mentions DJMAX (exact bug reproduced by user)
            .init(title: "djmax_mac - MacBook DJMAX Custom Laun...", ownerAppName: "Antigravity", ownerPID: 1001, width: 1800, height: 965, windowLayer: 0),
            // Tiny Wine menubar helper on game PID
            .init(title: "", ownerAppName: "wine", ownerPID: 57378, width: 1920, height: 30, windowLayer: 0),
            // Wine 500x500 hidden helper on game PID
            .init(title: "", ownerAppName: "wine", ownerPID: 57378, width: 500, height: 500, windowLayer: 0),
            // True DJMAX RESPECT V game window
            .init(title: "DJMAX RESPECT V", ownerAppName: "wine", ownerPID: 57378, width: 1280, height: 752, windowLayer: 0),
            // DJMAX Launcher window itself
            .init(title: "DJMAX Mac Launcher", ownerAppName: "DJMAXLauncher", ownerPID: 57020, width: 820, height: 700, windowLayer: 0)
        ]

        // Primary path: exact PID match selects only index 3
        let idxByPID = LiveSyncCalibrator.selectDJMAXWindowIndex(candidates: candidates, gamePIDs: [57378])
        #expect(idxByPID == 3)

        // Fallback path (empty PID set): still picks only index 3 and ignores Antigravity
        let idxFallback = LiveSyncCalibrator.selectDJMAXWindowIndex(candidates: candidates, gamePIDs: [])
        #expect(idxFallback == 3)

        // When no game is running (only Antigravity + Launcher open): returns nil instead of capturing Antigravity!
        let onlyDecoys = [candidates[0], candidates[4]]
        #expect(LiveSyncCalibrator.selectDJMAXWindowIndex(candidates: onlyDecoys, gamePIDs: []) == nil)
    }

    @Test("2-Step Baseline Calibration (bimodal FAST+SLOW with partial OCR recall) and Auto-Center B0 immutability")
    func testTwoStepBaselineCalibrationAndAutoCenterLock() {
        // 1. Intentional bimodal boundary calibration: half played early (~-42ms), half played late (~+42ms)
        //    under true hardware bias K = +36.5ms (B_0 = +16.5ms at T = +20) and only 30% OCR detection recall!
        let trueK = 36.5
        var hits: [MatchedNoteHit] = []
        for idx in 0..<400 {
            let isFastHalf = idx < 220 // intentionally asymmetric (220 early vs 180 late)
            let spread = Double((idx % 25) - 12) * 2.0 // -24 .. +24 ms around each wall
            let trueGameErr = (isFastHalf ? -42.0 : 42.0) + spread
            let raw = trueGameErr - trueK
            // Simulate partial 30% Vision OCR recall (only every ~3rd out-of-window hit gets tagged)
            let outsideFast = trueGameErr < -SyncEstimator.normalMax100HalfWindowMs
            let outsideSlow = trueGameErr > SyncEstimator.normalMax100HalfWindowMs
            let ocrCaught = (idx % 3 == 0)
            let label: Int = (outsideFast && ocrCaught) ? -1 : ((outsideSlow && ocrCaught) ? 1 : 0)
            hits.append(MatchedNoteHit(lane: idx % 4, arrivalTimeSec: Double(idx) * 0.2, pressTimeSec: Double(idx) * 0.2 + raw / 1000.0, rawErrorMs: raw, gameLabel: label))
        }
        let mlRes = SyncEstimator.solveCaptureZeroBiasMLResult(hits: hits)
        #expect(mlRes != nil)
        if let mlRes {
            #expect(abs(mlRes.biasMs - trueK) <= 1.0)
            #expect(mlRes.ciHalfWidthMs <= 2.5)
        }

        // 2. Auto-Center mode MUST NEVER overwrite locked B_0 even if stray FAST/SLOW labels are passed!
        var arrivals: [NoteArrivalEvent] = []
        var keys: [LaneKeyPressEvent] = []
        let lockedB0 = 16.5
        // Player plays at T = +16 while true optimal is +22 (hitting 6.0ms FAST: raw = -16.5 - 16 - 6 = -38.5ms)
        for i in 0..<240 {
            let lane = i % 4
            let tArr = 1.0 + Double(i) * 0.18
            let jitter = Double((i % 5) - 2) * 1.5
            let rawMs = -38.5 + jitter
            arrivals.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: tArr, scrollSpeedPxPerSec: 1200, observations: 8, fitResidualPx: 0.4))
            keys.append(LaneKeyPressEvent(lane: lane, timestampSec: tArr + rawMs / 1000.0, isDown: true))
            keys.append(LaneKeyPressEvent(lane: lane, timestampSec: tArr + rawMs / 1000.0 + 0.04, isDown: false))
        }
        // Inject 20 bogus FAST/SLOW labels — Auto-Center must IGNORE them and preserve B_0 = +16.5ms!
        let bogusLabels = (0..<10).map { GameJudgmentLabelEvent(timestampSec: 1.5 + Double($0) * 0.5, isFast: true) }
            + (0..<10).map { GameJudgmentLabelEvent(timestampSec: 10.0 + Double($0) * 0.5, isFast: false) }
        let acReport1 = SyncEstimator.analyze(
            arrivals: arrivals,
            keyEvents: keys,
            gameLabels: bogusLabels,
            mode: .autoCenter,
            currentInGameTiming: 16,
            fallbackZeroBiasAtTimingZeroMs: lockedB0,
            expectedLaneCount: 4
        )
        #expect(acReport1.zeroBiasLockedFromLabels == false)
        #expect(abs(acReport1.captureZeroBiasAtTimingZeroMs - lockedB0) < 0.001)
        #expect(abs(acReport1.effectiveMeanErrorMs - (-6.0)) < 0.4)
        #expect(acReport1.recommendedInGameTiming == 22)
        #expect(acReport1.timingDelta == 6)

        // Round 2 after changing in-game timing to +22 (exact same physical hand timing raw = -38.5ms):
        // gameError = -38.5 + 16.5 + 22 = 0.0ms -> within 1ms convergence!
        let acReport2 = SyncEstimator.analyze(
            arrivals: arrivals,
            keyEvents: keys,
            gameLabels: [],
            mode: .autoCenter,
            currentInGameTiming: 22,
            fallbackZeroBiasAtTimingZeroMs: lockedB0,
            expectedLaneCount: 4
        )
        #expect(abs(acReport2.effectiveMeanErrorMs) <= 1.0)
        #expect(acReport2.recommendedInGameTiming == 22)
        #expect(acReport2.timingDelta == 0)
    }

    @Test("Real DJMAX RATE scoring, Hard/Max judgment windows, early/late margins, and ±100 timing bounds")
    func testRealRateSimulationJudgmentWindowsAndExtendedBounds() {
        // 1. Exact DJMAX RATE (%) check: 970 notes inside MAX 100% + 30 notes in MAX 90% (50ms) = 99.70% (not 97.0%!)
        let mixedErrors = Array(repeating: 0.0, count: 970) + Array(repeating: 50.0, count: 30)
        let exactRate = SyncEstimator.djmaxRatePct(errorsMs: mixedErrors, halfWindowMs: SyncJudgmentWindow.normal.halfWindowMs)
        #expect(abs(exactRate - 99.70) < 0.001)

        // 2. Asymmetric skew rescue + positive margins on clean PERFECT PLAY distribution
        let cleanHits = (0..<210).map { Double(($0 % 21) - 10) * 2.0 } // exact 10x symmetric -20ms .. +20ms around 0ms
        let cleanRec = SyncEstimator.recommendTiming(
            alignedErrorsMs: cleanHits,
            playedTiming: 22,
            halfWindowMs: SyncJudgmentWindow.normal.halfWindowMs
        )
        #expect(cleanRec.recommendedTiming == 22)
        #expect(abs(cleanRec.bestRatePct - 100.0) < 0.001)
        // Margins at ±41.67ms for [-20, +20] should be ~+21.67ms on both sides!
        #expect(abs(cleanRec.marginEarlyMs - (SyncJudgmentWindow.normal.halfWindowMs - 20.0)) < 0.05)
        #expect(abs(cleanRec.marginLateMs - (SyncJudgmentWindow.normal.halfWindowMs - 20.0)) < 0.05)

        // Strongly skewed late tail: 180 hits at 0ms + 20 hits at +45ms (just outside +41.67ms)
        // Shifting timing -4ms puts ALL 200 hits inside ±41.67ms -> raises RATE from 99.00% to 100.00%!
        let skewed = Array(repeating: 0.0, count: 180) + Array(repeating: 45.0, count: 20)
        let skewedRec = SyncEstimator.recommendTiming(
            alignedErrorsMs: skewed,
            playedTiming: 20,
            halfWindowMs: SyncJudgmentWindow.normal.halfWindowMs
        )
        #expect(skewedRec.currentRatePct < 99.5)
        #expect(abs(skewedRec.bestRatePct - 100.0) < 0.001)
        #expect(skewedRec.recommendedTiming < 20)

        // 3. Hard judgment window (±29.17ms) Step 1 ML calibration recovers exact B_0 at ±29.17ms walls!
        let hardWin = SyncJudgmentWindow.hard.halfWindowMs
        let trueKHard = 34.0
        var hardHits: [MatchedNoteHit] = []
        for idx in 0..<300 {
            let isFast = idx < 150
            let spread = Double((idx % 21) - 10) * 1.5
            let gameErr = (isFast ? -hardWin : hardWin) + spread
            let raw = gameErr - trueKHard
            let lbl: Int = (gameErr < -hardWin && idx % 2 == 0) ? -1 : ((gameErr > hardWin && idx % 2 == 0) ? 1 : 0)
            hardHits.append(MatchedNoteHit(lane: idx % 4, arrivalTimeSec: Double(idx) * 0.2, pressTimeSec: Double(idx) * 0.2 + raw / 1000.0, rawErrorMs: raw, gameLabel: lbl))
        }
        let hardML = SyncEstimator.solveCaptureZeroBiasMLResult(hits: hardHits, halfWindowMs: hardWin)
        #expect(hardML != nil)
        if let hardML {
            #expect(abs(hardML.biasMs - trueKHard) <= 1.0)
        }

        // 4. Extended ±100 timing bounds (e.g. high-latency Bluetooth/TV setup at +75 / -75)
        let btRec = SyncEstimator.recommendTiming(
            alignedErrorsMs: Array(repeating: -30.0, count: 150),
            playedTiming: 45,
            halfWindowMs: SyncJudgmentWindow.normal.halfWindowMs
        )
        #expect(btRec.recommendedTiming == 75) // previously clamped at +50!

        let refProfile = DeviceSyncProfile(
            audioDeviceName: "Wired",
            displayName: "Monitor",
            displayRefreshHz: 165,
            measuredAudioLatencyMs: 4.0,
            judgmentTiming: 20
        )
        let btConverted = SyncProfileStore.resolveRecommendation(
            profiles: [refProfile],
            audioDeviceName: "Bluetooth Earbuds",
            currentAudioLatencyMs: 94.0, // +90ms audio lag -> 20 - 90 = -70 (previously clamped at -50!)
            displayName: "Monitor",
            displayRefreshHz: 165
        )
        #expect(btConverted.suggestedJudgmentTiming == -70)
    }

    @Test("v0.2.3 regression suite: layout validation, bounds safety, aspect ratio, shift masks, high timing, multi-BPM, missed-note lookahead, and ASIO delta")
    func testV023AuditRegressionSuite() {
        // C1: Duplicate lane keys & out-of-range gear bounds fail GearLayoutConfig.isValid
        let dupKeysLayout = GearLayoutConfig(
            buttonMode: .fourB,
            gearLeft: 0.25,
            gearRight: 0.75,
            gearTop: 0.05,
            judgmentLineY: 0.80,
            laneKeyCodes: [2, 3, 40, 40] // duplicate 'K'
        )
        #expect(!dupKeysLayout.isValid)

        let outOfRangeLayout = GearLayoutConfig(
            buttonMode: .fourB,
            gearLeft: -0.1,
            gearRight: 1.2,
            gearTop: 0.05,
            judgmentLineY: 0.80,
            laneKeyCodes: [2, 3, 40, 37]
        )
        #expect(!outOfRangeLayout.isValid)

        // C2: Extreme / invalid layout or tiny frames never crash LaneNoteTracker.processBGRAFrame
        let trackerBad = LaneNoteTracker(layout: outOfRangeLayout)
        let tinyBuf = [UInt8](repeating: 255, count: 16 * 16 * 4)
        tinyBuf.withUnsafeBufferPointer { ptr in
            let res = trackerBad.processBGRAFrame(
                baseAddress: ptr.baseAddress!,
                width: 16,
                height: 16,
                bytesPerRow: 16 * 4,
                timestampSec: 1.0
            )
            #expect(res.isEmpty)
        }

        // C5: Snapshot (maxH=900) and live stream (maxH=720) keep identical aspect ratio across 16:9, 21:9, 5:4
        let windowSizes: [(Double, Double)] = [
            (1920, 1080),
            (2560, 1440),
            (3440, 1440),
            (1280, 1024),
            (1600, 900)
        ]
        for (ww, wh) in windowSizes {
            let snap = LiveSyncCalibrator.captureDimensions(windowWidth: ww, windowHeight: wh, maxHeight: 900)
            let live = LiveSyncCalibrator.captureDimensions(windowWidth: ww, windowHeight: wh, maxHeight: 720)
            let origAspect = ww / wh
            let snapAspect = Double(snap.width) / Double(snap.height)
            let liveAspect = Double(live.width) / Double(live.height)
            #expect(abs(snapAspect - origAspect) < 0.015)
            #expect(abs(liveAspect - origAspect) < 0.015)
            #expect(snap.width % 2 == 0 && snap.height % 2 == 0)
            #expect(live.width % 2 == 0 && live.height % 2 == 0)
        }

        // C6: Unmatched raw OCR labels (timestamps far from any note) must NOT grant two-sided high confidence
        var c6Arrivals: [NoteArrivalEvent] = []
        var c6Keys: [LaneKeyPressEvent] = []
        for i in 0..<120 {
            let tArr = 1.0 + Double(i) * 0.25
            c6Arrivals.append(NoteArrivalEvent(lane: i % 4, arrivalTimeSec: tArr, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.4))
            c6Keys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: tArr - 0.030, isDown: true))
            c6Keys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: tArr + 0.010, isDown: false))
        }
        // Labels emitted 50 seconds after the song ended -> 0 matched label hits!
        let strayLabels = (0..<12).map { GameJudgmentLabelEvent(timestampSec: 80.0 + Double($0) * 0.5, isFast: true) }
            + (0..<12).map { GameJudgmentLabelEvent(timestampSec: 90.0 + Double($0) * 0.5, isFast: false) }
        let c6Report = SyncEstimator.analyze(
            arrivals: c6Arrivals,
            keyEvents: c6Keys,
            gameLabels: strayLabels,
            mode: .calibrateBaseline,
            currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: nil,
            expectedLaneCount: 4
        )
        #expect(c6Report.observedFastLabels == 12 && c6Report.observedSlowLabels == 12)
        #expect(c6Report.matchedFastLabelHits == 0 && c6Report.matchedSlowLabelHits == 0)
        #expect(c6Report.zeroBiasLockedFromLabels == false)
        #expect(c6Report.confidence == .low)

        // C8: LShift (56, 0x2) and RShift (60, 0x4) distinguish independent release during simultaneous hold
        let shiftFlag = CGEventFlags.maskShift.rawValue
        let bothDown = shiftFlag | 0x0000_0002 | 0x0000_0004
        let onlyRightDown = shiftFlag | 0x0000_0004
        let onlyLeftDown = shiftFlag | 0x0000_0002
        #expect(LiveSyncCalibrator.shiftKeyIsDown(keyCode: 56, rawFlags: bothDown) == true)
        #expect(LiveSyncCalibrator.shiftKeyIsDown(keyCode: 60, rawFlags: bothDown) == true)
        // User releases LShift while still holding RShift -> maskShift stays 1, but LShift MUST report false!
        #expect(LiveSyncCalibrator.shiftKeyIsDown(keyCode: 56, rawFlags: onlyRightDown) == false)
        #expect(LiveSyncCalibrator.shiftKeyIsDown(keyCode: 60, rawFlags: onlyRightDown) == true)
        // Vice versa: release RShift while holding LShift
        #expect(LiveSyncCalibrator.shiftKeyIsDown(keyCode: 60, rawFlags: onlyLeftDown) == false)
        #expect(LiveSyncCalibrator.shiftKeyIsDown(keyCode: 56, rawFlags: onlyLeftDown) == true)

        // C9: High in-game timing (T = +85, B0 = +25 -> raw center = -110ms) pairs cleanly without Pass-1 truncation
        var highTArrivals: [NoteArrivalEvent] = []
        var highTKeys: [LaneKeyPressEvent] = []
        for i in 0..<120 {
            let tArr = 2.0 + Double(i) * 0.25
            let rawMs = -110.0 + Double((i % 5) - 2) * 2.0 // -114 .. -106ms (0ms true game error!)
            highTArrivals.append(NoteArrivalEvent(lane: i % 4, arrivalTimeSec: tArr, scrollSpeedPxPerSec: 1200, observations: 8, fitResidualPx: 0.4))
            highTKeys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: tArr + rawMs / 1000.0, isDown: true))
            highTKeys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: tArr + rawMs / 1000.0 + 0.04, isDown: false))
        }
        let highTReport = SyncEstimator.analyze(
            arrivals: highTArrivals,
            keyEvents: highTKeys,
            mode: .autoCenter,
            currentInGameTiming: 85,
            fallbackZeroBiasAtTimingZeroMs: 25.0,
            expectedLaneCount: 4
        )
        #expect(highTReport.matchedNotes == 120)
        #expect(abs(highTReport.effectiveMeanErrorMs) < 1.0)
        #expect(highTReport.recommendedInGameTiming == 85)

        // M1: LaneNoteTracker adapts cleanly from slow Song 1 (600 px/s) to fast Song 2 (1400 px/s) after a 2.0s break
        let w = 640
        let h = 480
        let bpr = w * 4
        let m1Layout = GearLayoutConfig(buttonMode: .fourB, gearLeft: 0.25, gearRight: 0.75, gearTop: 0.05, judgmentLineY: 0.80)
        let m1Tracker = LaneNoteTracker(layout: m1Layout)
        let judgeY = Double(h) * m1Layout.judgmentLineY
        var frameBuf = [UInt8](repeating: 0, count: h * bpr)

        func runSyntheticNote(startSec: Double, arrivalSec: Double, speedPxPerSec: Double, durationSec: Double) -> [NoteArrivalEvent] {
            var out: [NoteArrivalEvent] = []
            let steps = Int(durationSec * 60.0)
            let x0 = Int(Double(w) * 0.25) + 4
            let x1 = Int(Double(w) * 0.375) - 4
            for s in 0..<steps {
                let t = startSec + Double(s) / 60.0
                _ = frameBuf.withUnsafeMutableBytes { memset($0.baseAddress!, 0, $0.count) }
                let ny = judgeY - speedPxPerSec * (arrivalSec - t)
                let yLo = max(0, Int((ny - 6.0).rounded()))
                let yHi = min(h - 1, Int((ny + 6.0).rounded()))
                if yLo <= yHi && ny > 20 && ny < judgeY {
                    for y in yLo...yHi {
                        for x in x0..<x1 {
                            let off = y * bpr + x * 4
                            frameBuf[off] = 240; frameBuf[off + 1] = 240; frameBuf[off + 2] = 240; frameBuf[off + 3] = 255
                        }
                    }
                }
                frameBuf.withUnsafeBufferPointer { ptr in
                    out.append(contentsOf: m1Tracker.processBGRAFrame(
                        baseAddress: ptr.baseAddress!, width: w, height: h, bytesPerRow: bpr, timestampSec: t
                    ))
                }
            }
            return out
        }

        let song1 = runSyntheticNote(startSec: 0.0, arrivalSec: 0.75, speedPxPerSec: 600.0, durationSec: 0.90)
        // 2.2s gap between Song 1 and Song 2 (menu / loading), then Song 2 at 1400 px/s
        let song2 = runSyntheticNote(startSec: 3.1, arrivalSec: 3.45, speedPxPerSec: 1400.0, durationSec: 0.50)
        #expect(song1.count == 1)
        #expect(song2.count == 1)
        if let a1 = song1.first, let a2 = song2.first {
            #expect(abs(a1.arrivalTimeSec - 0.75) * 1000.0 < 2.0)
            #expect(abs(a2.arrivalTimeSec - 3.45) * 1000.0 < 2.0)
            #expect(abs(a2.scrollSpeedPxPerSec - 1400.0) < 60.0)
        }

        // M3: Missed note in rapid 110ms stream does NOT steal the next note's keypress
        let missedArrivals = [
            NoteArrivalEvent(lane: 0, arrivalTimeSec: 1.000, scrollSpeedPxPerSec: 1200, observations: 8, fitResidualPx: 0.3), // MISSED!
            NoteArrivalEvent(lane: 0, arrivalTimeSec: 1.110, scrollSpeedPxPerSec: 1200, observations: 8, fitResidualPx: 0.3), // Hit at 0ms
            NoteArrivalEvent(lane: 0, arrivalTimeSec: 1.220, scrollSpeedPxPerSec: 1200, observations: 8, fitResidualPx: 0.3)  // Hit at 0ms
        ]
        let missedKeys = [
            LaneKeyPressEvent(lane: 0, timestampSec: 1.110, isDown: true),
            LaneKeyPressEvent(lane: 0, timestampSec: 1.140, isDown: false),
            LaneKeyPressEvent(lane: 0, timestampSec: 1.220, isDown: true),
            LaneKeyPressEvent(lane: 0, timestampSec: 1.250, isDown: false)
        ]
        let m3Report = SyncEstimator.analyze(
            arrivals: missedArrivals,
            keyEvents: missedKeys,
            mode: .autoCenter,
            currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: 0.0,
            expectedLaneCount: 1
        )
        #expect(m3Report.matchedNotes == 2)
        #expect(abs(m3Report.rawMedianErrorMs) < 0.5)

        // M8: Same device with changed ASIO buffer latency (4.0ms -> 8.0ms) converts via delta; different display warns displayMatched == false
        let baseProfile = DeviceSyncProfile(
            audioDeviceName: "외장 헤드폰",
            displayName: "BenQ EX2710S",
            displayRefreshHz: 165,
            measuredAudioLatencyMs: 4.0,
            judgmentTiming: 22,
            isBaselineVerified: true
        )
        let bufferChanged = SyncProfileStore.resolveRecommendation(
            profiles: [baseProfile],
            audioDeviceName: "외장 헤드폰",
            currentAudioLatencyMs: 8.0, // +4ms slower buffer -> 22 - 4 = +18
            displayName: "BenQ EX2710S",
            displayRefreshHz: 165
        )
        if case .convertedFromReference(let timing, _, let delta, _, let displayMatched) = bufferChanged {
            #expect(timing == 18)
            #expect(abs(delta - 4.0) < 0.01)
            #expect(displayMatched == true)
        } else {
            Issue.record("Expected convertedFromReference when ASIO buffer latency changes by >= 0.5ms")
        }

        let displayChanged = SyncProfileStore.resolveRecommendation(
            profiles: [baseProfile],
            audioDeviceName: "외장 헤드폰",
            currentAudioLatencyMs: 4.0,
            displayName: "내장 Retina 디스플레이",
            displayRefreshHz: 120
        )
        if case .convertedFromReference(_, _, _, _, let displayMatched) = displayChanged {
            #expect(displayMatched == false)
            #expect(displayChanged.summaryBadgeText.contains("재측정 권장"))
        } else {
            Issue.record("Expected convertedFromReference with displayMatched == false when display changes")
        }

        // Unbalanced Step-1 bimodal session (40 intentional FAST at -65ms + 160 intentional SLOW at +60ms under K=+35ms):
        // Pass-2 outer-quantile midpoint must preserve ALL 40 FAST hits AND solve K within ±1.5ms!
        var bimodalArrivals: [NoteArrivalEvent] = []
        var bimodalKeys: [LaneKeyPressEvent] = []
        var bimodalLabels: [GameJudgmentLabelEvent] = []
        let trueKBimodal = 35.0
        for i in 0..<200 {
            let tArr = 1.0 + Double(i) * 0.30
            let isFast = i < 40
            let gameErr = isFast ? (-65.0 + Double(i % 10) * 1.5) : (60.0 + Double(i % 10) * 1.5)
            let rawMs = gameErr - trueKBimodal
            let tPress = tArr + rawMs / 1000.0
            bimodalArrivals.append(NoteArrivalEvent(lane: i % 4, arrivalTimeSec: tArr, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.4))
            bimodalKeys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: tPress, isDown: true))
            bimodalKeys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: tPress + 0.04, isDown: false))
            if i % 2 == 0 {
                bimodalLabels.append(GameJudgmentLabelEvent(timestampSec: tPress + 0.03, isFast: isFast))
            }
        }
        let bimodalReport = SyncEstimator.analyze(
            arrivals: bimodalArrivals,
            keyEvents: bimodalKeys,
            gameLabels: bimodalLabels,
            mode: .calibrateBaseline,
            currentInGameTiming: 20,
            fallbackZeroBiasAtTimingZeroMs: nil,
            expectedLaneCount: 4
        )
        #expect(bimodalReport.matchedNotes == 200)
        #expect(bimodalReport.matchedFastLabelHits >= 15)
        #expect(bimodalReport.matchedSlowLabelHits >= 60)
        #expect(bimodalReport.zeroBiasLockedFromLabels == true)
    }

    @Test("v0.2.4 improvements: 5B dual center key mapping, 8B 6-column alignment, and mid-capture window resize guard")
    func testFiveBDualCenterKeyAndWindowResizeGuard() {
        // 1. 5B default binds S(1), D(2), F(3), K(40), L(37) + secondary center key J(38) both mapped to Lane 3 (index 2)
        let fiveB = GearLayoutConfig(buttonMode: .fiveB)
        #expect(fiveB.isValid)
        #expect(fiveB.secondaryCenterKeyCode == 38)
        let fiveBMap = fiveB.effectiveKeyCodeToLaneMap
        #expect(fiveBMap[3] == 2)  // F -> Lane 3
        #expect(fiveBMap[38] == 2) // J -> Lane 3
        #expect(fiveBMap.count == 6)

        // Duplicate secondary center key colliding with an existing lane fails validation
        var badFiveB = fiveB
        badFiveB.secondaryCenterKeyCode = 3 // collides with F on Lane 3
        #expect(!badFiveB.isValid)

        // 2. 8B cleanly maps the 6 visual main columns (S D F J K L) with no secondary key
        let eightB = GearLayoutConfig(buttonMode: .eightB)
        #expect(eightB.isValid)
        #expect(eightB.buttonMode.laneCount == 6)
        #expect(eightB.effectiveKeyCodeToLaneMap.count == 6)

        // 3. Mid-capture window resize / aspect change guard
        #expect(!LiveSyncCalibrator.hasSignificantFrameResize(initialWidth: 1280, initialHeight: 720, currentWidth: 1280, currentHeight: 720))
        #expect(!LiveSyncCalibrator.hasSignificantFrameResize(initialWidth: 1280, initialHeight: 720, currentWidth: 1284, currentHeight: 720))
        #expect(LiveSyncCalibrator.hasSignificantFrameResize(initialWidth: 1280, initialHeight: 720, currentWidth: 1024, currentHeight: 720))
        #expect(LiveSyncCalibrator.hasSignificantFrameResize(initialWidth: 1280, initialHeight: 720, currentWidth: 1280, currentHeight: 600))
    }

    @Test("v0.2.5 fixes: 5B alternating chatter isolation, dual-monitor CG-to-AppKit mapping, Watchdog disconnected-device cleanup, and MAX 1% weight")
    func testV025FullRepoAuditFixes() throws {
        // 1. 5B alternating F(3) -> J(38) on Lane 3 within 10ms MUST NOT be dropped as chatter,
        //    whereas same-key F(3) -> F(3) bounce within 10ms MUST be counted as chatter!
        let fiveBArrivals = [
            NoteArrivalEvent(lane: 2, arrivalTimeSec: 1.000, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3),
            NoteArrivalEvent(lane: 2, arrivalTimeSec: 1.070, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3),
            NoteArrivalEvent(lane: 2, arrivalTimeSec: 1.300, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3)
        ]
        let fiveBKeys = [
            LaneKeyPressEvent(lane: 2, timestampSec: 1.000, isDown: true, keyCode: 3),   // F down
            LaneKeyPressEvent(lane: 2, timestampSec: 1.055, isDown: false, keyCode: 3),  // F up
            LaneKeyPressEvent(lane: 2, timestampSec: 1.068, isDown: true, keyCode: 38),  // J down 13ms after F up -> NOT chatter!
            LaneKeyPressEvent(lane: 2, timestampSec: 1.110, isDown: false, keyCode: 38), // J up
            LaneKeyPressEvent(lane: 2, timestampSec: 1.300, isDown: true, keyCode: 3),   // F down
            LaneKeyPressEvent(lane: 2, timestampSec: 1.330, isDown: false, keyCode: 3),  // F up
            LaneKeyPressEvent(lane: 2, timestampSec: 1.340, isDown: true, keyCode: 3),   // F bounce 10ms after F up -> CHATTER!
            LaneKeyPressEvent(lane: 2, timestampSec: 1.355, isDown: false, keyCode: 3)
        ]
        let fiveBReport = SyncEstimator.analyze(
            arrivals: fiveBArrivals,
            keyEvents: fiveBKeys,
            mode: .autoCenter,
            currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: 0.0,
            expectedLaneCount: 5
        )
        #expect(fiveBReport.matchedNotes == 3)
        #expect(fiveBReport.chatterCount == 1)

        // 2. Dual-monitor CG (top-left origin) -> AppKit (bottom-left origin) screen matching
        // Primary MacBook (0, 0, 1512, 982), External BenQ positioned above-right at AppKit (1512, 200, 1920, 1080)
        // -> In CG coords: primaryH = 982, BenQ CG rect is x=1512, y = 982 - 200 - 1080 = -298, w=1920, h=1080
        let screens = [
            CGRect(x: 0, y: 0, width: 1512, height: 982),
            CGRect(x: 1512, y: 200, width: 1920, height: 1080)
        ]
        let winOnPrimary = CGRect(x: 100, y: 100, width: 1280, height: 720)
        let winOnExternal = CGRect(x: 1650, y: -150, width: 1600, height: 900)
        #expect(HardwareDetector.matchDisplayIndex(windowFrameCG: winOnPrimary, screenFramesAppKit: screens, primaryHeight: 982) == 0)
        #expect(HardwareDetector.matchDisplayIndex(windowFrameCG: winOnExternal, screenFramesAppKit: screens, primaryHeight: 982) == 1)

        // 3. Watchdog recovery cleanly retires unplugged/disconnected audio device entries instead of keeping journal forever
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("djmax-wd-unplug-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let journalURL = tmpDir.appendingPathComponent("unplugged-audio.json")
        let disconnectedEntry = AudioDeviceRestoreEntry(
            deviceID: 999_999,
            deviceUID: "com.djmaxmac.test.disconnected-earphones",
            previousSampleRateHz: 44_100.0,
            previousBufferFrames: 512
        )
        let wdJournal = SystemRestoreJournal(
            audioDevices: [disconnectedEntry],
            hadExplicitPressAndHoldValue: false,
            modifiedPressAndHold: false
        )
        try WatchdogGuard.saveJournal(wdJournal, to: journalURL)
        // Simulate an authoritative "not connected" even when CoreAudio is
        // unavailable to the test runner. A failed query has its own tests.
        let wdLogs = WatchdogGuard.recoverSession(journalURL: journalURL) { id, uid in
            #expect(id == disconnectedEntry.deviceID && uid == disconnectedEntry.deviceUID)
            return nil
        }.logs
        #expect(wdLogs.contains(where: { $0.contains("분리된 CoreAudio 장치") }))
        #expect(!FileManager.default.fileExists(atPath: journalURL.path))

        // 4. Exact DJMAX MAX 1% (`0.01`) vs BREAK (`0.00`) scoring weight
        let win = SyncJudgmentWindow.normal.halfWindowMs // 41.6667ms, step = 16.6667ms
        // Level 10 (MAX 1%): 41.67 + 9.5 * 16.67 = 200ms -> 1.00%
        let rateMax1 = SyncEstimator.djmaxRatePct(errorsMs: [win + 9.5 * (win * 0.4)], halfWindowMs: win)
        #expect(abs(rateMax1 - 1.0) < 0.001)
        // Level 11 (BREAK): 41.67 + 11.0 * 16.67 = 225ms -> 0.00%
        let rateBreak = SyncEstimator.djmaxRatePct(errorsMs: [win + 11.0 * (win * 0.4)], halfWindowMs: win)
        #expect(abs(rateBreak - 0.0) < 0.001)
    }

    @Test("Gameplay gate blocks menu/result screens, rejects SIDE TRACK boxes, prevents greedy press stealing, and guards RATE outliers")
    func testSyncCalibratorRegressionGuards() {
        let w = 640
        let h = 480
        let bpr = w * 4
        let layout = GearLayoutConfig(
            buttonMode: .fourB,
            gearLeft: 0.25,
            gearRight: 0.75,
            gearTop: 0.05,
            judgmentLineY: 0.80
        )

        // 1. Non-gameplay screen (bright gray result/song-select background with moving bright bar) -> 0 arrivals!
        let menuTracker = LaneNoteTracker(layout: layout)
        var buffer = [UInt8](repeating: 0, count: h * bpr)
        var menuEmitted: [NoteArrivalEvent] = []
        for f in 0..<30 {
            let t = Double(f) / 60.0
            for i in stride(from: 0, to: buffer.count, by: 4) {
                buffer[i] = 60; buffer[i + 1] = 58; buffer[i + 2] = 55; buffer[i + 3] = 255
            }
            // Moving bright UI banner inside lane 0
            let barY = 120 + f * 8
            for y in max(0, barY - 8)...min(h - 1, barY + 8) {
                for x in 170..<230 {
                    let off = y * bpr + x * 4
                    buffer[off] = 240; buffer[off + 1] = 240; buffer[off + 2] = 240; buffer[off + 3] = 255
                }
            }
            buffer.withUnsafeBufferPointer { ptr in
                menuEmitted.append(contentsOf: menuTracker.processBGRAFrame(
                    baseAddress: ptr.baseAddress!,
                    width: w,
                    height: h,
                    bytesPerRow: bpr,
                    timestampSec: t
                ))
            }
        }
        #expect(menuEmitted.isEmpty)
        #expect(!menuTracker.isLastFrameGameplay)

        // 2. Mint-green SIDE TRACK box descending across Lanes 0+1 -> 0 false tap arrivals!
        let sideTracker = LaneNoteTracker(layout: layout)
        var sideEmitted: [NoteArrivalEvent] = []
        for f in 0..<40 {
            let t = Double(f) / 60.0
            _ = buffer.withUnsafeMutableBytes { memset($0.baseAddress!, 0, $0.count) }
            let boxTop = 60 + f * 10
            let boxBot = boxTop + 56
            let x0 = Int(Double(w) * 0.25)
            let x1 = Int(Double(w) * 0.50)
            for y in max(0, boxTop - 16)...min(h - 1, boxBot + 16) {
                for x in x0..<x1 {
                    let off = y * bpr + x * 4
                    if y >= boxBot - 12 && y <= boxBot {
                        // Bright mint-cyan bottom bar of SIDE TRACK
                        buffer[off] = 225; buffer[off + 1] = 250; buffer[off + 2] = 80; buffer[off + 3] = 255
                    } else if y >= boxTop && y < boxBot - 12 {
                        // Mint-green SIDE TRACK interior
                        buffer[off] = 100; buffer[off + 1] = 140; buffer[off + 2] = 50; buffer[off + 3] = 255
                    } else {
                        // Surrounding green glow
                        buffer[off] = 24; buffer[off + 1] = 36; buffer[off + 2] = 5; buffer[off + 3] = 255
                    }
                }
            }
            buffer.withUnsafeBufferPointer { ptr in
                sideEmitted.append(contentsOf: sideTracker.processBGRAFrame(
                    baseAddress: ptr.baseAddress!,
                    width: w,
                    height: h,
                    bytesPerRow: bpr,
                    timestampSec: t
                ))
            }
        }
        #expect(sideEmitted.isEmpty)

        // 3. Closest-distance-first matching prevents an earlier ghost arrival (55ms early) from stealing the real key press!
        var arrivals: [NoteArrivalEvent] = []
        var keys: [LaneKeyPressEvent] = []
        for i in 0..<120 {
            let lane = i % 4
            let tReal = 2.0 + Double(i) * 0.30
            arrivals.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: tReal - 0.055, scrollSpeedPxPerSec: 1050, observations: 5, fitResidualPx: 1.5))
            arrivals.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: tReal, scrollSpeedPxPerSec: 1050, observations: 8, fitResidualPx: 0.5))
            let tPress = tReal - 0.0325
            keys.append(LaneKeyPressEvent(lane: lane, timestampSec: tPress, isDown: true))
            keys.append(LaneKeyPressEvent(lane: lane, timestampSec: tPress + 0.04, isDown: false))
        }
        let report = SyncEstimator.analyze(
            arrivals: arrivals,
            keyEvents: keys,
            mode: .autoCenter,
            currentInGameTiming: 22,
            fallbackZeroBiasAtTimingZeroMs: 10.5,
            expectedLaneCount: 4
        )
        #expect(report.matchedNotes == 120)
        #expect(abs(report.effectiveMeanErrorMs) < 0.5)
        #expect(report.recommendedInGameTiming == 22)
        #expect(report.timingDelta == 0)

        // 4. Outlier-resistant recommendTiming: 5% extreme +70..+95ms ghost outliers must NOT drag +18 down to +6!
        var contaminated: [Double] = []
        for i in 0..<900 {
            contaminated.append(4.0 + Double((i % 9) - 4) * 3.0) // centered at +4.0ms, ±12ms spread
        }
        for i in 0..<50 {
            contaminated.append(70.0 + Double(i % 25)) // extreme late ghost mismatches
        }
        let rec = SyncEstimator.recommendTiming(
            alignedErrorsMs: contaminated,
            playedTiming: 22,
            halfWindowMs: SyncJudgmentWindow.normal.halfWindowMs
        )
        #expect(rec.recommendedTiming == 18)
        #expect(rec.delta == -4)
        #expect(rec.currentRatePct >= 99.5)

        // 5. Auto-detect gear geometry survives a tall blue long note covering 70% of Lane 3!
        let gw = 640
        let gh = 376
        var imgBytes = [UInt8](repeating: 0, count: gw * gh * 4)
        for i in stride(from: 0, to: imgBytes.count, by: 4) {
            imgBytes[i] = 35; imgBytes[i + 1] = 35; imgBytes[i + 2] = 35; imgBytes[i + 3] = 255
        }
        let gL = Int(Double(gw) * 0.365)
        let gR = Int(Double(gw) * 0.635)
        let jY = Int(Double(gh) * 0.713)
        for y in 20..<jY {
            for x in gL..<gR {
                let off = (y * gw + x) * 4
                imgBytes[off] = 0; imgBytes[off + 1] = 0; imgBytes[off + 2] = 0; imgBytes[off + 3] = 255
            }
            for x in (gL - 5)..<gL {
                let off = (y * gw + x) * 4
                imgBytes[off] = 90; imgBytes[off + 1] = 70; imgBytes[off + 2] = 230; imgBytes[off + 3] = 255
            }
            for x in gR..<(gR + 5) {
                let off = (y * gw + x) * 4
                imgBytes[off] = 50; imgBytes[off + 1] = 220; imgBytes[off + 2] = 240; imgBytes[off + 3] = 255
            }
        }
        let lane3X0 = gL + (gR - gL) / 2 + 2
        let lane3X1 = gL + (gR - gL) * 3 / 4 - 2
        for y in 20..<220 {
            for x in lane3X0..<lane3X1 {
                let off = (y * gw + x) * 4
                imgBytes[off] = 240; imgBytes[off + 1] = 160; imgBytes[off + 2] = 60; imgBytes[off + 3] = 255
            }
        }
        for y in (jY - 3)...(jY + 3) {
            for x in gL..<gR {
                let off = (y * gw + x) * 4
                imgBytes[off] = 80; imgBytes[off + 1] = 210; imgBytes[off + 2] = 240; imgBytes[off + 3] = 255
            }
        }
        let imgData = Data(imgBytes) as CFData
        let provider = CGDataProvider(data: imgData)!
        let cgImg = CGImage(
            width: gw,
            height: gh,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: gw * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
        let geom = LiveSyncCalibrator.autoDetectGearGeometry(from: cgImg)
        #expect(geom != nil)
        if let geom {
            #expect(abs(geom.left - 0.365) < 0.015)
            #expect(abs(geom.right - 0.635) < 0.015)
            #expect(geom.judgmentLineY != nil)
            if let jy = geom.judgmentLineY {
                #expect(abs(jy - 0.713) < 0.015)
            }
        }
    }

    @Test("Held long-note body drops, blind low-detection warning, per-lane chatter, RATE non-regression, and env signature mismatch")
    func testPragmaticDmJudgeInspiredGuards() {
        // 1. `held_since` drops fake long-note body arrivals while key is physically held down (>120ms & outside match window),
        //    yet preserves an early-pressed tap note that the player keeps holding!
        var arrivals: [NoteArrivalEvent] = []
        var keys: [LaneKeyPressEvent] = []
        for i in 0..<80 {
            let lane = i % 4
            let tHead = 2.0 + Double(i) * 0.60
            arrivals.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: tHead, scrollSpeedPxPerSec: 1050, observations: 8, fitResidualPx: 0.5))
            arrivals.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: tHead + 0.220, scrollSpeedPxPerSec: 1050, observations: 5, fitResidualPx: 1.0))
            let tDown = tHead - 0.030
            keys.append(LaneKeyPressEvent(lane: lane, timestampSec: tDown, isDown: true))
            keys.append(LaneKeyPressEvent(lane: lane, timestampSec: tHead + 0.350, isDown: false))
            if lane == 1 && i < 16 {
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: tHead + 0.362, isDown: true))
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: tHead + 0.380, isDown: false))
            }
        }
        let holdReport = SyncEstimator.analyze(
            arrivals: arrivals,
            keyEvents: keys,
            mode: .autoCenter,
            currentInGameTiming: 20,
            fallbackZeroBiasAtTimingZeroMs: 10.0,
            expectedLaneCount: 4
        )
        #expect(holdReport.heldBodyDrops == 80)
        #expect(holdReport.detectedArrivals == 80)
        #expect(holdReport.matchedNotes == 80)
        #expect(holdReport.chatterByLane[1] == 4)
        #expect(holdReport.isLowDetectionWarning == false)
        #expect(abs(holdReport.effectiveMeanErrorMs) < 0.5)

        // 2. Blind / low-detection warning triggers when >65% of notes are missed (e.g. FADE IN effector)
        var blindArrivals: [NoteArrivalEvent] = []
        var blindKeys: [LaneKeyPressEvent] = []
        for i in 0..<240 {
            let lane = i % 4
            let t = 2.0 + Double(i) * 0.15
            blindKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: t, isDown: true))
            blindKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: t + 0.04, isDown: false))
            if i % 4 == 0 {
                blindArrivals.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: t, scrollSpeedPxPerSec: 1050, observations: 7, fitResidualPx: 0.6))
            }
        }
        let blindReport = SyncEstimator.analyze(
            arrivals: blindArrivals,
            keyEvents: blindKeys,
            mode: .autoCenter,
            currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: 0.0,
            expectedLaneCount: 4
        )
        #expect(blindReport.isLowDetectionWarning == true)
        #expect(blindReport.isSevereDetectionFailure == true)
        #expect(blindReport.confidence == .low)

        // 3. RATE non-regression guard: recommendTiming never recommends a setting with significantly lower expected RATE
        let asymmetric = Array(repeating: 0.0, count: 100) + Array(repeating: -41.5, count: 20) + Array(repeating: 38.0, count: 5)
        let rec = SyncEstimator.recommendTiming(
            alignedErrorsMs: asymmetric,
            playedTiming: 20,
            halfWindowMs: SyncJudgmentWindow.normal.halfWindowMs
        )
        #expect(rec.bestRatePct >= rec.currentRatePct - 1e-9)

        // 4. Calibration environment mismatch detection (display / Hz / FPS cap / window size)
        let savedSig = GearLayoutConfig.makeCalibrationEnvSignature(
            displayName: "BenQ EX2710S",
            displayRefreshHz: 165,
            targetRefreshRate: 0,
            windowSize: (1280, 752)
        )
        #expect(GearLayoutConfig.calibrationEnvMismatchReason(
            savedSignature: savedSig,
            displayName: "BenQ EX2710S",
            displayRefreshHz: 165,
            targetRefreshRate: 0,
            windowSize: nil
        ) == nil)
        let monDiff = GearLayoutConfig.calibrationEnvMismatchReason(
            savedSignature: savedSig,
            displayName: "내장 Retina 디스플레이",
            displayRefreshHz: 120,
            targetRefreshRate: 0,
            windowSize: nil
        )
        #expect(monDiff != nil && monDiff!.contains("모니터/주사율"))
        let resDiff = GearLayoutConfig.calibrationEnvMismatchReason(
            savedSignature: savedSig,
            displayName: "BenQ EX2710S",
            displayRefreshHz: 165,
            targetRefreshRate: 120,
            windowSize: (1600, 932)
        )
        #expect(resDiff != nil && resDiff!.contains("프레임 제한") && resDiff!.contains("창 해상도"))
    }

    @Test("Multi-round pooled timing summary combines rounds across different played timings onto one zero-axis")
    func testMultiRoundPooledTimingSummary() {
        let single = [PooledRoundSample(playedTiming: 22, errorMs: 0.8, matchedNotes: 902)]
        #expect(SyncEstimator.summarizePooledRounds(single) == nil)

        let r1Zero = (0..<902).map { -21.2 + Double(($0 % 9) - 4) * 2.5 }
        let r2Zero = (0..<1261).map { -18.2 + Double(($0 % 9) - 4) * 2.5 }
        let r3Zero = (0..<1265).map { -17.8 + Double(($0 % 9) - 4) * 2.5 }
        let allThree = [
            PooledRoundSample(playedTiming: 22, errorMs: 0.8, matchedNotes: 902, normalizedZeroErrorsMs: r1Zero),
            PooledRoundSample(playedTiming: 22, errorMs: 3.8, matchedNotes: 1261, normalizedZeroErrorsMs: r2Zero),
            PooledRoundSample(playedTiming: 18, errorMs: 0.2, matchedNotes: 1265, normalizedZeroErrorsMs: r3Zero)
        ]
        let pooled3 = SyncEstimator.summarizePooledRounds(allThree)
        #expect(pooled3 != nil)
        if let p = pooled3 {
            #expect(p.roundCount == 3)
            #expect(p.totalMatchedNotes == 3428)
            #expect(abs(p.weightedOptimalTiming - 18.84) < 0.05)
            #expect(p.recommendedTiming == 19)
            #expect(abs(p.minImpliedTiming - 17.8) < 0.01)
            #expect(abs(p.maxImpliedTiming - 21.2) < 0.01)
            #expect(abs(p.spreadMs - 3.4) < 0.05)
        }

        let distinctTwo = [allThree[0], allThree[2]]
        let pooled2 = SyncEstimator.summarizePooledRounds(distinctTwo)
        #expect(pooled2 != nil)
        if let p2 = pooled2 {
            #expect(p2.roundCount == 2)
            #expect(p2.totalMatchedNotes == 2167)
            #expect(abs(p2.weightedOptimalTiming - 19.22) < 0.05)
            #expect(p2.recommendedTiming == 19)
        }
    }

    @Test("Edge-case guards: dropped keyUp does not wipe lane, 5B dual-center overlap preserved, moderate low-detection is non-blocking, and 1-note 0.01% RATE noise does not hijack +4ms recommendation")
    func testCrossReviewedEdgeCaseGuards() {
        // 1. A single dropped keyUp on Lane 0 before 60 normal notes must NEVER wipe out subsequent notes!
        var arrivals: [NoteArrivalEvent] = []
        var keys: [LaneKeyPressEvent] = []
        keys.append(LaneKeyPressEvent(lane: 0, timestampSec: 1.0, isDown: true))
        for i in 0..<60 {
            let lane = i % 4
            let tArr = 5.0 + Double(i) * 0.25
            arrivals.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: tArr, scrollSpeedPxPerSec: 1050, observations: 8, fitResidualPx: 0.4))
            keys.append(LaneKeyPressEvent(lane: lane, timestampSec: tArr - 0.020, isDown: true))
            keys.append(LaneKeyPressEvent(lane: lane, timestampSec: tArr + 0.030, isDown: false))
        }
        let dropReport = SyncEstimator.analyze(
            arrivals: arrivals,
            keyEvents: keys,
            mode: .autoCenter,
            currentInGameTiming: 20,
            fallbackZeroBiasAtTimingZeroMs: 0.0,
            expectedLaneCount: 4
        )
        #expect(dropReport.heldBodyDrops == 0)
        #expect(dropReport.matchedNotes == 60)

        // 1b. 5B dual center key (F=3 held while J=38 freshly tapped on Lane 2): fresh J hit must NOT be dropped by held_since!
        let fiveBArr = [
            NoteArrivalEvent(lane: 2, arrivalTimeSec: 1.000, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3),
            NoteArrivalEvent(lane: 2, arrivalTimeSec: 1.250, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3)
        ]
        let fiveBKeys = [
            LaneKeyPressEvent(lane: 2, timestampSec: 1.000, isDown: true, keyCode: 3),   // F pressed and held across 1.250s
            LaneKeyPressEvent(lane: 2, timestampSec: 1.250, isDown: true, keyCode: 38),  // J freshly pressed for second note!
            LaneKeyPressEvent(lane: 2, timestampSec: 1.300, isDown: false, keyCode: 38),
            LaneKeyPressEvent(lane: 2, timestampSec: 1.400, isDown: false, keyCode: 3)
        ]
        let fiveBOverlapReport = SyncEstimator.analyze(
            arrivals: fiveBArr,
            keyEvents: fiveBKeys,
            mode: .autoCenter,
            currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: 0.0,
            expectedLaneCount: 5
        )
        #expect(fiveBOverlapReport.heldBodyDrops == 0)
        #expect(fiveBOverlapReport.matchedNotes == 2)

        // 2. Moderate low detection (~50%, e.g. long-note-heavy chart) -> advisory warning ONLY, NOT severe hard-block!
        var modArrivals: [NoteArrivalEvent] = []
        var modKeys: [LaneKeyPressEvent] = []
        for i in 0..<200 {
            let lane = i % 4
            let t = 2.0 + Double(i) * 0.20
            modKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: t, isDown: true))
            modKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: t + 0.04, isDown: false))
            if i % 10 < 5 {
                modArrivals.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: t, scrollSpeedPxPerSec: 1050, observations: 7, fitResidualPx: 0.5))
            }
        }
        let modReport = SyncEstimator.analyze(
            arrivals: modArrivals,
            keyEvents: modKeys,
            mode: .autoCenter,
            currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: 0.0,
            expectedLaneCount: 4
        )
        #expect(modReport.isLowDetectionWarning == true)
        #expect(modReport.isSevereDetectionFailure == false)
        #expect(modReport.confidence != .low)

        // 3. 2-SE RATE non-regression guard: a single lucky edge note (-40ms) making current +22 0.01% higher than +18
        //    on a genuine +4.0ms SLOW 1000-note play must STILL recommend +18 (delta = -4), never falsely lock to +22!
        var errors = Array(repeating: 4.0, count: 998)
        errors.append(-40.0)
        errors.append(4.0)
        let rec = SyncEstimator.recommendTiming(
            alignedErrorsMs: errors,
            playedTiming: 22,
            halfWindowMs: SyncJudgmentWindow.normal.halfWindowMs
        )
        #expect(rec.recommendedTiming == 18)
        #expect(rec.delta == -4)
    }

    @Test("Judgment audit guards: MAX 90% skew preserved, 70% long-note chart not blocked, ML parabolic interpolation on integer peak, and gray-gear gameplay gate")
    func testJudgmentAuditRegressionGuards() {
        // 1. Steady player (SD ~ 10ms) with 30 real late MAX 90% hits at +54ms (above old 52ms cap, below 58.33ms MAX 90% edge):
        //    recommendTiming MUST preserve those +54ms hits and shift timing negative to rescue them!
        var skewErrors = (0..<270).map { Double(($0 % 11) - 5) * 3.0 } // -15 .. +15ms (SD ~ 10ms)
        skewErrors.append(contentsOf: Array(repeating: 54.0, count: 30)) // real MAX 90% late tail!
        let skewRec = SyncEstimator.recommendTiming(
            alignedErrorsMs: skewErrors,
            playedTiming: 20,
            halfWindowMs: SyncJudgmentWindow.normal.halfWindowMs
        )
        // Current RATE must reflect those 30 MAX 90% notes (~99.00%, NOT 100.00%!) and shift negative to rescue them
        #expect(skewRec.currentRatePct < 99.5)
        #expect(skewRec.bestRatePct > 99.9)
        #expect(skewRec.recommendedTiming < 20)

        // 2. 70% Long-Note chart (700 physical holds of 400ms + 300 tap presses of 50ms, 280 tap arrivals detected):
        //    Overall arrivals/keys = 28% (< 35%), yet tap detection = 93% -> MUST NOT trigger FADE IN failure or low-detection warning!
        var lnArrivals: [NoteArrivalEvent] = []
        var lnKeys: [LaneKeyPressEvent] = []
        var tCursor = 2.0
        for i in 0..<1000 {
            let lane = i % 4
            let isLongNote = (i % 10) < 7 // 70% long notes
            if isLongNote {
                lnKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: tCursor, isDown: true))
                lnKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: tCursor + 0.400, isDown: false))
                tCursor += 0.450
            } else {
                lnKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: tCursor, isDown: true))
                lnKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: tCursor + 0.050, isDown: false))
                if (i / 10) % 15 != 0 { // 280/300 (~93%) tap notes detected visually
                    lnArrivals.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: tCursor, scrollSpeedPxPerSec: 1050, observations: 8, fitResidualPx: 0.5))
                }
                tCursor += 0.180
            }
        }
        let lnReport = SyncEstimator.analyze(
            arrivals: lnArrivals,
            keyEvents: lnKeys,
            mode: .autoCenter,
            currentInGameTiming: 18,
            fallbackZeroBiasAtTimingZeroMs: -18.0,
            expectedLaneCount: 4,
            baselineCIHalfWidthMs: 1.5
        )
        #expect(lnReport.isSevereDetectionFailure == false)
        #expect(lnReport.isLowDetectionWarning == false)
        #expect(lnReport.confidence == .high)
        #expect(lnReport.matchedNotes >= 270)

        // 3. Step 1 ML 3-point parabolic vertex interpolation runs even when coarse integer (15.0ms) is the exact 0.25ms grid peak!
        let trueSubGridBias = 15.07
        var mlHits: [MatchedNoteHit] = []
        for idx in 0..<240 {
            let isFastHalf = idx < 120
            let spread = Double((idx % 25) - 12) * 1.8
            let gameErr = (isFastHalf ? -SyncEstimator.normalMax100HalfWindowMs : SyncEstimator.normalMax100HalfWindowMs) + spread
            let raw = gameErr - trueSubGridBias
            let lbl: Int = gameErr < -SyncEstimator.normalMax100HalfWindowMs ? -1 : (gameErr > SyncEstimator.normalMax100HalfWindowMs ? 1 : 0)
            mlHits.append(MatchedNoteHit(lane: idx % 4, arrivalTimeSec: Double(idx) * 0.2, pressTimeSec: Double(idx) * 0.2 + raw / 1000.0, rawErrorMs: raw, gameLabel: lbl))
        }
        let mlRes = SyncEstimator.solveCaptureZeroBiasMLResult(hits: mlHits)
        #expect(mlRes != nil)
        if let mlRes {
            #expect(abs(mlRes.biasMs - trueSubGridBias) < 0.35)
            // Verify sub-0.25ms parabolic interpolation actually shifted off the exact 0.25ms lattice
            let gridRemainder = abs(mlRes.biasMs * 4.0 - (mlRes.biasMs * 4.0).rounded())
            #expect(gridRemainder > 1e-4)
        }

        // 4. Gameplay gate accepts slightly brighter dark-gray translucent gear (lum = 26) while still blocking result screens (lum = 44)
        let w = 640
        let h = 480
        let bpr = w * 4
        let layout = GearLayoutConfig(buttonMode: .fourB, gearLeft: 0.25, gearRight: 0.75, gearTop: 0.05, judgmentLineY: 0.80)
        let grayTracker = LaneNoteTracker(layout: layout)
        var grayBuf = [UInt8](repeating: 0, count: h * bpr)
        for i in stride(from: 0, to: grayBuf.count, by: 4) {
            grayBuf[i] = 26; grayBuf[i + 1] = 26; grayBuf[i + 2] = 26; grayBuf[i + 3] = 255
        }
        grayBuf.withUnsafeBufferPointer { ptr in
            _ = grayTracker.processBGRAFrame(baseAddress: ptr.baseAddress!, width: w, height: h, bytesPerRow: bpr, timestampSec: 1.0)
        }
        #expect(grayTracker.isLastFrameGameplay == true)

        for i in stride(from: 0, to: grayBuf.count, by: 4) {
            grayBuf[i] = 44; grayBuf[i + 1] = 44; grayBuf[i + 2] = 44; grayBuf[i + 3] = 255
        }
        grayBuf.withUnsafeBufferPointer { ptr in
            _ = grayTracker.processBGRAFrame(baseAddress: ptr.baseAddress!, width: w, height: h, bytesPerRow: bpr, timestampSec: 1.02)
        }
        #expect(grayTracker.isLastFrameGameplay == false)

        // 5. `held_since` aligns hold checks to expected physical press clock (`arrivalTimeSec + pass1CenterMs`):
        //    5A) High positive timing (T=+85, B0=+25 -> -110ms) still catches fake mid-hold bodies!
        var highArr: [NoteArrivalEvent] = []
        var highKeys: [LaneKeyPressEvent] = []
        for i in 0..<40 {
            let lane = i % 4
            let tHead = 2.0 + Double(i) * 0.60
            highArr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: tHead, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.4))
            highArr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: tHead + 0.200, scrollSpeedPxPerSec: 1100, observations: 5, fitResidualPx: 0.8))
            highKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: tHead - 0.110, isDown: true))
            highKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: tHead - 0.110 + 0.260, isDown: false))
        }
        let highHoldRep = SyncEstimator.analyze(
            arrivals: highArr,
            keyEvents: highKeys,
            mode: .autoCenter,
            currentInGameTiming: 85,
            fallbackZeroBiasAtTimingZeroMs: 25.0,
            expectedLaneCount: 4
        )
        #expect(highHoldRep.heldBodyDrops == 40)
        #expect(highHoldRep.matchedNotes == 40)

        //    5B) Negative timing (T=-50, B0=+10 -> +40ms) NEVER drops real tap notes right after a long-note release!
        var negArr: [NoteArrivalEvent] = []
        var negKeys: [LaneKeyPressEvent] = []
        for i in 0..<40 {
            let lane = i % 4
            let tHead = 2.0 + Double(i) * 0.80
            negArr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: tHead, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.4))
            negKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: tHead + 0.040, isDown: true))
            negKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: tHead + 0.310, isDown: false))
            // Next real tap arrives visually at tHead+0.305 (BEFORE keyUp 0.310!) and is cleanly pressed 35ms after keyUp at tHead+0.345 (+40ms)
            negArr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: tHead + 0.305, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.4))
            negKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: tHead + 0.345, isDown: true))
            negKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: tHead + 0.385, isDown: false))
        }
        let negHoldRep = SyncEstimator.analyze(
            arrivals: negArr,
            keyEvents: negKeys,
            mode: .autoCenter,
            currentInGameTiming: -50,
            fallbackZeroBiasAtTimingZeroMs: 10.0,
            expectedLaneCount: 4
        )
        #expect(negHoldRep.heldBodyDrops == 0)
        #expect(negHoldRep.matchedNotes == 80)

        // 6. Long-note head/tail slice suppression: a 0.6s long note on Lane 0 MUST emit 0 fake head/tail slices,
        //    while a real 16px tap note on a bright lum=85 vertical key beam on Lane 1 MUST still emit 1 exact arrival!
        let lnTracker = LaneNoteTracker(layout: layout)
        let judgeY = Double(h) * layout.judgmentLineY
        var lnBuf = [UInt8](repeating: 0, count: h * bpr)
        var lnEmitted: [NoteArrivalEvent] = []
        let lane0X0 = Int(Double(w) * 0.25) + 4, lane0X1 = Int(Double(w) * 0.375) - 4
        let lane1X0 = Int(Double(w) * 0.375) + 4, lane1X1 = Int(Double(w) * 0.500) - 4
        for f in 0..<90 {
            let t = Double(f) / 60.0
            _ = lnBuf.withUnsafeMutableBytes { memset($0.baseAddress!, 0, $0.count) }
            // Bright key beam (lum = 85) on Lane 1
            for y in 0..<h {
                for x in lane1X0..<lane1X1 {
                    let off = y * bpr + x * 4
                    lnBuf[off] = 100; lnBuf[off + 1] = 85; lnBuf[off + 2] = 70; lnBuf[off + 3] = 255
                }
            }
            // Long note on Lane 0 (0.6s tall = 540px at 900 px/s)
            let headY = judgeY - 900.0 * (0.500 - t)
            let tailY = judgeY - 900.0 * (1.100 - t)
            let y0 = max(0, Int(tailY.rounded()))
            let y1 = min(h - 1, Int(headY.rounded()))
            if y0 <= y1 {
                for y in y0...y1 {
                    for x in lane0X0..<lane0X1 {
                        let off = y * bpr + x * 4
                        lnBuf[off] = 240; lnBuf[off + 1] = 160; lnBuf[off + 2] = 60; lnBuf[off + 3] = 255
                    }
                }
            }
            // Real 16px tap note on Lane 1 (arriving at exact t = 0.500s)
            let tapY = judgeY - 900.0 * (0.500 - t)
            let ty0 = max(0, Int((tapY - 8.0).rounded()))
            let ty1 = min(h - 1, Int((tapY + 8.0).rounded()))
            if ty0 <= ty1 && tapY > 10 && tapY < judgeY {
                for y in ty0...ty1 {
                    for x in lane1X0..<lane1X1 {
                        let off = y * bpr + x * 4
                        lnBuf[off] = 250; lnBuf[off + 1] = 250; lnBuf[off + 2] = 250; lnBuf[off + 3] = 255
                    }
                }
            }
            lnBuf.withUnsafeBufferPointer { ptr in
                lnEmitted.append(contentsOf: lnTracker.processBGRAFrame(
                    baseAddress: ptr.baseAddress!, width: w, height: h, bytesPerRow: bpr, timestampSec: t
                ))
            }
        }
        #expect(lnEmitted.filter { $0.lane == 0 }.isEmpty)
        let lane1Tap = lnEmitted.filter { $0.lane == 1 }
        #expect(lane1Tap.count == 1)
        if let tap = lane1Tap.first {
            #expect(abs(tap.arrivalTimeSec - 0.500) * 1000.0 < 1.0)
        }

        // 7. Step 1 ML independent (qFast, qSlow) profiling eliminates bias when FAST vs SLOW OCR recall differs sharply (55% vs 18%)!
        let trueAsymK = 34.3
        let winN = SyncEstimator.normalMax100HalfWindowMs
        var asymHits: [MatchedNoteHit] = []
        for i in 0..<240 {
            let isFast = i < 120
            let spread = Double((i % 25) - 12) * 2.0
            let g = (isFast ? -48.0 : 48.0) + spread
            let raw = g - trueAsymK
            // Deterministic 55% capture on FAST vs 18% capture on SLOW
            let caught = isFast ? ((i % 20) < 11) : ((i % 20) < 4)
            let lbl = (g < -winN && caught) ? -1 : ((g > winN && caught) ? 1 : 0)
            asymHits.append(MatchedNoteHit(lane: i % 4, arrivalTimeSec: Double(i) * 0.25, pressTimeSec: Double(i) * 0.25 + raw / 1000.0, rawErrorMs: raw, gameLabel: lbl))
        }
        let asymML = SyncEstimator.solveCaptureZeroBiasMLResult(hits: asymHits)
        #expect(asymML != nil)
        if let asymML {
            #expect(abs(asymML.biasMs - trueAsymK) < 1.0)
        }

        // 8. PooledTimingSummary computes pooled robustJitterMs from normalized zero errors
        let poolSamples = [
            PooledRoundSample(playedTiming: 20, errorMs: 0.5, matchedNotes: 100, normalizedZeroErrorsMs: (0..<100).map { -19.5 + Double(($0 % 11) - 5) * 3.0 }),
            PooledRoundSample(playedTiming: 18, errorMs: -0.5, matchedNotes: 100, normalizedZeroErrorsMs: (0..<100).map { -18.5 + Double(($0 % 11) - 5) * 3.0 })
        ]
        let poolRes = SyncEstimator.summarizePooledRounds(poolSamples)
        #expect(poolRes?.robustJitterMs != nil)
        if let j = poolRes?.robustJitterMs {
            #expect(j > 5.0 && j < 20.0)
        }

        // 9. Pre-song/post-song menu warmup keys MUST NOT trigger false low-detection warnings on a clean song
        var warmArrivals: [NoteArrivalEvent] = []
        var warmKeys: [LaneKeyPressEvent] = []
        for i in 0..<150 {
            let t = 1.0 + Double(i) * 0.08
            warmKeys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: t, isDown: true, keyCode: UInt16(i % 4)))
            warmKeys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: t + 0.04, isDown: false, keyCode: UInt16(i % 4)))
        }
        for i in 0..<200 {
            let t = 25.0 + Double(i) * 0.20
            if i % 20 != 0 {
                warmArrivals.append(NoteArrivalEvent(lane: i % 4, arrivalTimeSec: t, scrollSpeedPxPerSec: 1050, observations: 8, fitResidualPx: 0.4))
            }
            warmKeys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: t - 0.025, isDown: true, keyCode: UInt16(i % 4)))
            warmKeys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: t + 0.025, isDown: false, keyCode: UInt16(i % 4)))
        }
        let warmRep = SyncEstimator.analyze(
            arrivals: warmArrivals,
            keyEvents: warmKeys,
            mode: .autoCenter,
            currentInGameTiming: 18,
            fallbackZeroBiasAtTimingZeroMs: 7.0,
            expectedLaneCount: 4
        )
        #expect(warmRep.isLowDetectionWarning == false)
        #expect(warmRep.isSevereDetectionFailure == false)
        #expect(warmRep.matchedNotes == 190)

        // 10. 60fps 2-second long note immediately followed 60ms later by a dark-blue tap note (lum ~ 106):
        //     dt-normalized staticHudFloor must recover fast enough to detect the tap note with 0 fake LN slices!
        let recTracker = LaneNoteTracker(layout: layout)
        var recBuf = [UInt8](repeating: 0, count: h * bpr)
        var recEmitted: [NoteArrivalEvent] = []
        for f in 0..<210 {
            let t = Double(f) / 60.0
            _ = recBuf.withUnsafeMutableBytes { memset($0.baseAddress!, 0, $0.count) }
            let headY = judgeY - 1060.0 * (0.50 - t)
            let tailY = judgeY - 1060.0 * (2.50 - t)
            let y0 = max(0, Int(tailY.rounded()))
            let y1 = min(h - 1, Int(headY.rounded()))
            if y0 <= y1 {
                for y in y0...y1 {
                    for x in lane0X0..<lane0X1 {
                        let off = y * bpr + x * 4
                        recBuf[off] = 220; recBuf[off + 1] = 180; recBuf[off + 2] = 60; recBuf[off + 3] = 255
                    }
                }
            }
            let tapY = judgeY - 1060.0 * (2.56 - t)
            let ty0 = max(0, Int((tapY - 10.0).rounded()))
            let ty1 = min(h - 1, Int((tapY + 10.0).rounded()))
            if ty0 <= ty1 && tapY > 10 && tapY < judgeY {
                for y in ty0...ty1 {
                    for x in lane0X0..<lane0X1 {
                        let off = y * bpr + x * 4
                        recBuf[off] = 120; recBuf[off + 1] = 70; recBuf[off + 2] = 50; recBuf[off + 3] = 255
                    }
                }
            }
            recBuf.withUnsafeBufferPointer { ptr in
                recEmitted.append(contentsOf: recTracker.processBGRAFrame(
                    baseAddress: ptr.baseAddress!, width: w, height: h, bytesPerRow: bpr, timestampSec: t
                ))
            }
        }
        let recTapHits = recEmitted.filter { abs($0.arrivalTimeSec - 2.56) < 0.02 }
        let recLNFakes = recEmitted.filter { abs($0.arrivalTimeSec - 2.56) >= 0.02 }
        #expect(recTapHits.count == 1)
        #expect(recLNFakes.isEmpty)

        // 11. autoDetectGearGeometry resists single-lane hit flares on the yellow judgment bar,
        //     subtle key-beam glow (lum=14) on Lane 4, and bright outer side rails adjacent to dark BGA-OFF!
        let gw = 640, gh = 360
        let gCtx = CGContext(
            data: nil, width: gw, height: gh, bitsPerComponent: 8, bytesPerRow: gw * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        )!
        let gp = gCtx.data!.assumingMemoryBound(to: UInt8.self)
        let gL = Int(Double(gw) * 0.365)
        let gR = Int(Double(gw) * 0.635)
        let gJudge = Int(Double(gh) * 0.71)
        for y in 0..<gh {
            for x in 0..<gw {
                let off = (y * gw + x) * 4
                var lum: UInt8 = 23 // dark BGA-OFF background
                if (x >= gL - 6 && x < gL) || (x >= gR && x < gR + 6) {
                    lum = 155 // bright vertical side rails
                } else if x >= gL && x < gR {
                    if y < gJudge - 3 {
                        // Subtle key-beam glow (lum=14) on Lane 4
                        lum = (x >= gL + (gR - gL) * 3 / 4) ? 14 : 0
                        // Single-lane white hit flare above judgment bar on Lane 1
                        if y >= gJudge - 16 && x < gL + (gR - gL) / 4 { lum = 250 }
                    } else if y <= gJudge + 3 {
                        // Uniform judgment bar (lum=140) with single-lane white hit flare (lum=250) on Lane 1
                        lum = (x < gL + (gR - gL) / 4) ? 250 : 140
                    } else if y >= Int(Double(gh) * 0.74) && y <= Int(Double(gh) * 0.80) {
                        // Dull gray key-deck panel below the bar (must NOT beat real judgment bar!)
                        lum = 52
                    } else {
                        lum = 20
                    }
                }
                gp[off] = lum; gp[off + 1] = lum; gp[off + 2] = lum; gp[off + 3] = 255
            }
        }
        let gImg = gCtx.makeImage()!
        let det = LiveSyncCalibrator.autoDetectGearGeometry(from: gImg)
        #expect(det != nil)
        if let det {
            #expect(abs(det.left - 0.365) < 0.015)
            #expect(abs(det.right - 0.635) < 0.015)
            #expect(det.judgmentLineY != nil)
            if let jy = det.judgmentLineY {
                #expect(abs(jy - 0.71) < 0.015)
            }
        }
    }

    @Test("Full sync hardening: wide-CI B0 block, causal OCR pairing, rapid-jack chatter & phase-slip, match-rate confidence, ASIO latency v2, and non-empty storage guard")
    func testFullSyncHardeningAndExternalAuditRepros() throws {
        // 1. Wide-CI Step 1 B0 (far outside ±41.7ms walls: -80±5ms & +55±5ms, no interior straddling):
        //    MUST set isBaselineCalibrationReliable == false and NEVER report high confidence!
        let trueB0 = 15.0
        let playedT = 20
        let trueK = trueB0 + Double(playedT)
        var wideArr: [NoteArrivalEvent] = []
        var wideKeys: [LaneKeyPressEvent] = []
        var wideLabels: [GameJudgmentLabelEvent] = []
        for i in 0..<200 {
            let tArr = 1.0 + Double(i) * 0.35
            let isFast = i < 100
            let spread = Double((i % 11) - 5) // -5..+5ms
            let g = (isFast ? -80.0 : 55.0) + spread
            let tPress = tArr + (g - trueK) / 1000.0
            wideArr.append(NoteArrivalEvent(lane: i % 4, arrivalTimeSec: tArr, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.4))
            wideKeys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: tPress, isDown: true, keyCode: UInt16(i % 4)))
            wideKeys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: tPress + 0.04, isDown: false, keyCode: UInt16(i % 4)))
            if i % 2 == 0 {
                wideLabels.append(GameJudgmentLabelEvent(timestampSec: tPress + 0.030, isFast: isFast))
            }
        }
        let wideRep = SyncEstimator.analyze(
            arrivals: wideArr,
            keyEvents: wideKeys,
            gameLabels: wideLabels,
            mode: .calibrateBaseline,
            currentInGameTiming: playedT,
            expectedLaneCount: 4
        )
        #expect(wideRep.isBaselineCalibrationReliable == false)
        #expect(wideRep.confidence != .high)
        #expect((wideRep.zeroBiasCIHalfWidthMs ?? 99.0) > 3.0)

        // 2. Causal OCR pairing on tightly paired notes (150ms apart, label 30ms after 2nd note):
        //    Must recover B0 = +15.0ms within ±1.5ms (eliminating +7.8ms extreme-tail selection bias!).
        var pairArr: [NoteArrivalEvent] = []
        var pairKeys: [LaneKeyPressEvent] = []
        var pairLabels: [GameJudgmentLabelEvent] = []
        let winN = SyncEstimator.normalMax100HalfWindowMs
        for p in 0..<120 {
            let isFastSide = p < 60
            let baseT = 1.0 + Double(p) * 0.60
            let spread1 = Double((p % 15) - 7) * 3.0
            let spread2 = Double(((p + 4) % 15) - 7) * 3.0
            let g1 = (isFastSide ? -44.0 : 44.0) + spread1
            let g2 = (isFastSide ? -44.0 : 44.0) + spread2
            let tArr1 = baseT
            let tArr2 = baseT + 0.150
            let tP1 = tArr1 + (g1 - trueK) / 1000.0
            let tP2 = tArr2 + (g2 - trueK) / 1000.0
            pairArr.append(NoteArrivalEvent(lane: 0, arrivalTimeSec: tArr1, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.4))
            pairArr.append(NoteArrivalEvent(lane: 1, arrivalTimeSec: tArr2, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.4))
            pairKeys.append(LaneKeyPressEvent(lane: 0, timestampSec: tP1, isDown: true, keyCode: 2))
            pairKeys.append(LaneKeyPressEvent(lane: 0, timestampSec: tP1 + 0.04, isDown: false, keyCode: 2))
            pairKeys.append(LaneKeyPressEvent(lane: 1, timestampSec: tP2, isDown: true, keyCode: 3))
            pairKeys.append(LaneKeyPressEvent(lane: 1, timestampSec: tP2 + 0.04, isDown: false, keyCode: 3))
            if isFastSide && g2 < -winN {
                pairLabels.append(GameJudgmentLabelEvent(timestampSec: tP2 + 0.030, isFast: true))
            } else if !isFastSide && g2 > winN {
                pairLabels.append(GameJudgmentLabelEvent(timestampSec: tP2 + 0.030, isFast: false))
            }
        }
        let pairRep = SyncEstimator.analyze(
            arrivals: pairArr,
            keyEvents: pairKeys,
            gameLabels: pairLabels,
            mode: .calibrateBaseline,
            currentInGameTiming: playedT,
            expectedLaneCount: 4
        )
        #expect(pairRep.zeroBiasLockedFromLabels == true)
        #expect(abs(pairRep.captureZeroBiasAtTimingZeroMs - trueB0) < 2.0)

        // 3. Periodic 100ms 6-note jack bursts with -55±2ms error (T=0, B0=+15 -> raw=-70ms):
        //    Cross-correlation Pass 1 MUST match all 720/720 notes and recommend +55 (NOT -45!).
        var jackArr: [NoteArrivalEvent] = []
        var jackKeys: [LaneKeyPressEvent] = []
        for b in 0..<120 {
            let burstStart = 1.0 + Double(b) * 1.0
            let lane = b % 4
            for k in 0..<6 {
                let tArr = burstStart + Double(k) * 0.100
                let jitter = Double(((b + k) % 5) - 2) // -2..+2ms
                let rawMs = (-55.0 + jitter) - 15.0    // -70±2ms
                let tPress = tArr + rawMs / 1000.0
                jackArr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: tArr, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3))
                jackKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: tPress, isDown: true, keyCode: UInt16(lane)))
                jackKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: tPress + 0.040, isDown: false, keyCode: UInt16(lane)))
            }
        }
        let jackRep = SyncEstimator.analyze(
            arrivals: jackArr,
            keyEvents: jackKeys,
            mode: .autoCenter,
            currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: 15.0,
            expectedLaneCount: 4
        )
        #expect(jackRep.matchedNotes == 720)
        #expect(abs(jackRep.recommendedInGameTiming - 55) <= 1)

        // 4. Rapid 100ms jack with 70ms key hold (10ms release-to-press gap, +10ms / -10ms hits):
        //    Must NOT falsely drop the 2nd press as chatter! Must match 320/320 and recommend 0 (NOT -10!).
        var holdJackArr: [NoteArrivalEvent] = []
        var holdJackKeys: [LaneKeyPressEvent] = []
        for p in 0..<160 {
            let base = 1.0 + Double(p) * 0.40
            let lane = p % 4
            let a1 = base
            let a2 = base + 0.100
            let p1 = a1 + 0.010 // +10ms SLOW
            let p2 = a2 - 0.010 // -10ms FAST (80ms after p1, 10ms after p1+70ms release!)
            holdJackArr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: a1, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3))
            holdJackArr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: a2, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3))
            holdJackKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: p1, isDown: true, keyCode: UInt16(lane)))
            holdJackKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: p1 + 0.070, isDown: false, keyCode: UInt16(lane)))
            holdJackKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: p2, isDown: true, keyCode: UInt16(lane)))
            holdJackKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: p2 + 0.040, isDown: false, keyCode: UInt16(lane)))
        }
        let holdJackRep = SyncEstimator.analyze(
            arrivals: holdJackArr,
            keyEvents: holdJackKeys,
            mode: .autoCenter,
            currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: 0.0,
            expectedLaneCount: 4
        )
        #expect(holdJackRep.chatterCount == 0)
        #expect(holdJackRep.matchedNotes == 320)
        #expect(holdJackRep.recommendedInGameTiming == 0)

        // 5. Low actual match rate (1000 arrivals + 1000 presses, only ~143 matched = 14.3%):
        //    MUST flag isLowMatchRateWarning == true and cap confidence at .low (NEVER .high!).
        var lowMatchArr: [NoteArrivalEvent] = []
        var lowMatchKeys: [LaneKeyPressEvent] = []
        for i in 0..<1000 {
            let t = 1.0 + Double(i) * 0.15
            let arrLane = i % 4
            let keyLane = (i < 143) ? arrLane : ((arrLane + 1) % 4)
            lowMatchArr.append(NoteArrivalEvent(lane: arrLane, arrivalTimeSec: t, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3))
            lowMatchKeys.append(LaneKeyPressEvent(lane: keyLane, timestampSec: t, isDown: true, keyCode: UInt16(keyLane)))
            lowMatchKeys.append(LaneKeyPressEvent(lane: keyLane, timestampSec: t + 0.04, isDown: false, keyCode: UInt16(keyLane)))
        }
        let lowMatchRep = SyncEstimator.analyze(
            arrivals: lowMatchArr,
            keyEvents: lowMatchKeys,
            mode: .autoCenter,
            currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: 0.0,
            expectedLaneCount: 4
        )
        #expect(lowMatchRep.isLowMatchRateWarning == true)
        #expect(lowMatchRep.confidence == .low)

        // 6. MacCoreASIO v2 latency model matches unix_coreaudio.c (fixed + clampedHW + queue)
        //    while preserving 100% backward compatibility with legacy v1 saved profiles!
        let tel = AudioDeviceTelemetry(
            deviceID: 1,
            deviceUID: "BuiltInSpeakerUID",
            deviceName: "MacBook Pro 스피커",
            transportType: "내장",
            isBluetooth: false,
            sampleRateHz: 48_000.0,
            bufferFrameSize: 512,
            minBufferFrameSize: 32,
            maxBufferFrameSize: 4096,
            deviceLatencyFrames: 60,
            streamLatencyFrames: 690,
            safetyOffsetFrames: 48
        )
        let lat64 = SyncProfileStore.effectiveAudioLatencyMs(telemetry: tel, targetBufferFrames: 64, audioBackend: .macCoreASIO)
        let lat128 = SyncProfileStore.effectiveAudioLatencyMs(telemetry: tel, targetBufferFrames: 128, audioBackend: .macCoreASIO)
        let lat256 = SyncProfileStore.effectiveAudioLatencyMs(telemetry: tel, targetBufferFrames: 256, audioBackend: .macCoreASIO)
        #expect(abs(lat64 - 19.2917) < 0.02)
        #expect(abs(lat128 - 21.9583) < 0.02)
        #expect(abs(lat256 - 27.2917) < 0.02)
        #expect(abs((lat256 - lat64) - 8.0) < 0.02)

        // Legacy v1 profile (latencyModelVersion == nil, measuredAudioLatencyMs = 17.96ms @ 64 samples)
        // MUST stay `.exactSaved` at 64 samples with zero drift!
        let legacyV1 = DeviceSyncProfile(
            audioDeviceName: "MacBook Pro 스피커",
            displayName: "BenQ EX2710S",
            displayRefreshHz: 165,
            measuredAudioLatencyMs: SyncProfileStore.legacyAudioLatencyMs(telemetry: tel, targetBufferFrames: 64),
            judgmentTiming: 18
        )
        let recLegacy = SyncProfileStore.resolveRecommendation(
            profiles: [legacyV1],
            audioDeviceName: "MacBook Pro 스피커",
            audioDeviceUID: "BuiltInSpeakerUID",
            audioBackend: .macCoreASIO,
            currentAudioLatencyMs: lat64,
            currentLegacyAudioLatencyMs: SyncProfileStore.legacyAudioLatencyMs(telemetry: tel, targetBufferFrames: 64),
            displayName: "BenQ EX2710S",
            displayRefreshHz: 165
        )
        if case .exactSaved(let p) = recLegacy {
            #expect(p.judgmentTiming == 18)
        } else {
            Issue.record("Legacy v1 profile should resolve as exactSaved without drift, got \(recLegacy)")
        }

        // 7. DJMAX_AUDIO_LOCK_48K env flag & non-empty steamapps throw guard
        var cfgNo48 = LauncherConfig()
        cfgNo48.lockSampleRate48k = false
        #expect(cfgNo48.buildLaunchEnvironment(winePrefix: "/tmp/p")["DJMAX_AUDIO_LOCK_48K"] == "0")

        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("djmax-nonempty-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpRoot) }
        let existingSteamApps = tmpRoot.appendingPathComponent("drive_c/Program Files (x86)/Steam/steamapps")
        try FileManager.default.createDirectory(at: existingSteamApps, withIntermediateDirectories: true)
        try Data("game".utf8).write(to: existingSteamApps.appendingPathComponent("appmanifest_960170.acf"))
        let extTarget = tmpRoot.appendingPathComponent("ExtSSD")
        var threwNonEmpty = false
        do {
            _ = try BottleManager.configureSteamLibraryStorage(bottleURL: tmpRoot, targetSteamLibraryPath: extTarget.path)
        } catch BottleManagerError.steamAppsNotEmpty {
            threwNonEmpty = true
        }
        #expect(threwNonEmpty == true)
    }

    @Test("Recheck regression suite: T=-80/-90 jack phase-slip, unmatched isolated decoys, delayed 95/110ms OCR, legacy B0 cap, 160/800 arrival failure, 1000-press blind window, 60fps 3800px/s, 62.5ms jack, observed HAL buffer, UID rename dedup, and 48kHz SteamEnvStamp")
    func testAstraRecheckRegressionSuite() throws {
        // 1.2A & 1.2B: Unbroken 600-note 100ms periodic jack at T=-80 and T=-90 (true optimal +55, B0=+15 -> raw=-70ms),
        //              plus 15 UNMATCHED isolated decoy arrivals:
        //              MUST NEVER recommend aliased -45 with .high confidence! Must find +55 AND flag periodic ambiguity (.low).
        for playedT in [-80, -90] {
            var arr: [NoteArrivalEvent] = []
            var keys: [LaneKeyPressEvent] = []
            for i in 0..<600 {
                let tArr = 5.0 + Double(i) * 0.100
                let rawMs = -70.0 + Double((i % 5) - 2) * 0.5
                arr.append(NoteArrivalEvent(lane: 0, arrivalTimeSec: tArr, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3))
                keys.append(LaneKeyPressEvent(lane: 0, timestampSec: tArr + rawMs / 1000.0, isDown: true, keyCode: 2))
                keys.append(LaneKeyPressEvent(lane: 0, timestampSec: tArr + rawMs / 1000.0 + 0.04, isDown: false, keyCode: 2))
            }
            // Add 15 unmatched isolated decoy arrivals (on Lane 1 with zero keys) — MUST NOT clear periodic ambiguity!
            for d in 0..<15 {
                arr.append(NoteArrivalEvent(lane: 1, arrivalTimeSec: 10.0 + Double(d) * 1.0, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3))
            }
            let rep = SyncEstimator.analyze(
                arrivals: arr,
                keyEvents: keys,
                mode: .autoCenter,
                currentInGameTiming: playedT,
                fallbackZeroBiasAtTimingZeroMs: 15.0,
                expectedLaneCount: 1
            )
            #expect(abs(rep.recommendedInGameTiming - 55) <= 1)
            #expect(rep.isPeriodicAmbiguityWarning == true)
            #expect(rep.confidence == .low)
        }

        // 1.3: Delayed FAST/SLOW OCR (30ms, 65ms, 95ms, 110ms) on tightly spaced note pairs (77.5ms key gap):
        //      30ms & 65ms must solve B0 ~ +15ms; 95ms & 110ms MUST drop ambiguous labels and NEVER auto-save a shifted B0 (+9ms)!
        let trueB0 = 15.0
        let trueK = trueB0 + 20.0 // +35ms at T=+20
        let winN = SyncEstimator.normalMax100HalfWindowMs
        func runDelayedOCR(delayMs: Double) -> SyncAnalysisReport {
            var arr: [NoteArrivalEvent] = []
            var keys: [LaneKeyPressEvent] = []
            var labels: [GameJudgmentLabelEvent] = []
            for p in 0..<120 {
                let isFast = p < 60
                let baseT = 2.0 + Double(p) * 0.50
                let g1 = isFast ? (-45.0 - Double(p % 8) * 2.0) : (45.0 + Double(p % 8) * 2.0) // outside wall (FAST/SLOW)
                let g2 = Double((p % 7) - 3) * 3.0                                             // normal MAX 100%
                let a1 = baseT
                let a2 = baseT + 0.0625
                let p1 = a1 + (g1 - trueK) / 1000.0
                let p2 = a2 + (g2 - trueK) / 1000.0
                arr.append(NoteArrivalEvent(lane: 0, arrivalTimeSec: a1, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3))
                arr.append(NoteArrivalEvent(lane: 1, arrivalTimeSec: a2, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3))
                keys.append(LaneKeyPressEvent(lane: 0, timestampSec: p1, isDown: true, keyCode: 2))
                keys.append(LaneKeyPressEvent(lane: 0, timestampSec: p1 + 0.03, isDown: false, keyCode: 2))
                keys.append(LaneKeyPressEvent(lane: 1, timestampSec: p2, isDown: true, keyCode: 3))
                keys.append(LaneKeyPressEvent(lane: 1, timestampSec: p2 + 0.03, isDown: false, keyCode: 3))
                if (isFast && g1 < -winN) || (!isFast && g1 > winN) {
                    labels.append(GameJudgmentLabelEvent(timestampSec: p1 + delayMs / 1000.0, isFast: isFast, isRisingEdge: true))
                }
            }
            return SyncEstimator.analyze(
                arrivals: arr,
                keyEvents: keys,
                gameLabels: labels,
                mode: .calibrateBaseline,
                currentInGameTiming: 20,
                expectedLaneCount: 2
            )
        }
        let ocr30 = runDelayedOCR(delayMs: 30.0)
        #expect(abs(ocr30.captureZeroBiasAtTimingZeroMs - trueB0) < 2.5)
        let ocr95 = runDelayedOCR(delayMs: 95.0)
        let ocr110 = runDelayedOCR(delayMs: 110.0)
        #expect(!ocr95.isBaselineCalibrationReliable || abs(ocr95.captureZeroBiasAtTimingZeroMs - trueB0) < 2.5)
        #expect(!ocr110.isBaselineCalibrationReliable || abs(ocr110.captureZeroBiasAtTimingZeroMs - trueB0) < 2.5)

        // 1.4: Legacy unverified B0 (nil CI — even WITHOUT passing extra flags!) and env-mismatched B0 MUST cap Step 2 confidence at .medium (NEVER .high)!
        var cleanArr: [NoteArrivalEvent] = []
        var cleanKeys: [LaneKeyPressEvent] = []
        for i in 0..<200 {
            let t = 2.0 + Double(i) * 0.20
            cleanArr.append(NoteArrivalEvent(lane: i % 4, arrivalTimeSec: t, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3))
            cleanKeys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: t - 0.035, isDown: true, keyCode: UInt16(i % 4)))
            cleanKeys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: t - 0.005, isDown: false, keyCode: UInt16(i % 4)))
        }
        let legacyB0Rep = SyncEstimator.analyze(
            arrivals: cleanArr,
            keyEvents: cleanKeys,
            mode: .autoCenter,
            currentInGameTiming: 20,
            fallbackZeroBiasAtTimingZeroMs: 15.0,
            expectedLaneCount: 4
        )
        #expect(legacyB0Rep.isBaselineUnverifiedWarning == true)
        #expect(legacyB0Rep.confidence == .medium)
        let verifiedB0Rep = SyncEstimator.analyze(
            arrivals: cleanArr,
            keyEvents: cleanKeys,
            mode: .autoCenter,
            currentInGameTiming: 20,
            fallbackZeroBiasAtTimingZeroMs: 15.0,
            expectedLaneCount: 4,
            baselineCIHalfWidthMs: 1.5
        )
        #expect(verifiedB0Rep.isBaselineUnverifiedWarning == false)
        #expect(verifiedB0Rep.confidence == .high)
        let envMismatchRep = SyncEstimator.analyze(
            arrivals: cleanArr,
            keyEvents: cleanKeys,
            mode: .autoCenter,
            currentInGameTiming: 20,
            fallbackZeroBiasAtTimingZeroMs: 15.0,
            expectedLaneCount: 4,
            baselineCIHalfWidthMs: 1.5,
            baselineEnvMismatch: true
        )
        #expect(envMismatchRep.isBaselineEnvMismatchWarning == true)
        #expect(envMismatchRep.confidence == .medium)

        // 1.5: Observed HAL buffer (req 64, actual 256) matches unix_coreaudio.c (+22 -> +14) & legacy v1 buffer change marks displayMatched=false
        let forced256Tel = AudioDeviceTelemetry(
            deviceID: 1,
            deviceUID: "Forced256UID",
            deviceName: "USB DAC",
            transportType: "USB",
            isBluetooth: false,
            sampleRateHz: 48_000.0,
            bufferFrameSize: 256,
            minBufferFrameSize: 32,
            maxBufferFrameSize: 4096,
            deviceLatencyFrames: 60,
            streamLatencyFrames: 690,
            safetyOffsetFrames: 48
        )
        let latObs256 = SyncProfileStore.effectiveAudioLatencyMs(
            telemetry: forced256Tel,
            targetBufferFrames: 64,
            audioBackend: .macCoreASIO,
            useObservedBuffer: true
        )
        #expect(abs(latObs256 - 27.2917) < 0.02)
        let v2At64 = DeviceSyncProfile(
            audioDeviceName: "USB DAC",
            audioDeviceUID: "Forced256UID",
            audioBackend: AudioBackendMode.macCoreASIO.rawValue,
            latencyModelVersion: 2,
            displayName: "BenQ",
            displayRefreshHz: 165,
            measuredAudioLatencyMs: 19.2917,
            judgmentTiming: 22,
            isBaselineVerified: true
        )
        let recForced = SyncProfileStore.resolveRecommendation(
            profiles: [v2At64],
            audioDeviceName: "USB DAC",
            audioDeviceUID: "Forced256UID",
            audioBackend: .macCoreASIO,
            currentAudioLatencyMs: latObs256,
            displayName: "BenQ",
            displayRefreshHz: 165
        )
        if case .convertedFromReference(let timing, _, _, _, let matched) = recForced {
            #expect(timing == 14)
            #expect(matched == true)
        } else {
            Issue.record("Expected +22 -> +14 conversion when actual HAL buffer is 256")
        }
        let legacyV1Buf = DeviceSyncProfile(
            audioDeviceName: "USB DAC",
            displayName: "BenQ",
            displayRefreshHz: 165,
            measuredAudioLatencyMs: SyncProfileStore.legacyAudioLatencyMs(telemetry: forced256Tel, targetBufferFrames: 64),
            judgmentTiming: 22
        )
        let recLegacyBuf = SyncProfileStore.resolveRecommendation(
            profiles: [legacyV1Buf],
            audioDeviceName: "USB DAC",
            audioBackend: .macCoreASIO,
            currentAudioLatencyMs: SyncProfileStore.effectiveAudioLatencyMs(telemetry: forced256Tel, targetBufferFrames: 128),
            currentLegacyAudioLatencyMs: SyncProfileStore.legacyAudioLatencyMs(telemetry: forced256Tel, targetBufferFrames: 128),
            displayName: "BenQ",
            displayRefreshHz: 165
        )
        if case .convertedFromReference(_, _, _, _, let displayMatched) = recLegacyBuf {
            #expect(displayMatched == false)
        } else {
            Issue.record("Expected temporary conversion warning for legacy v1 profile across buffer change")
        }
        let recUnknownAudio = SyncProfileStore.resolveRecommendation(
            profiles: [v2At64],
            audioDeviceName: "다른 장치",
            audioBackend: .macCoreASIO,
            currentAudioLatencyMs: 0.0,
            isAudioLatencyKnown: false,
            displayName: "BenQ",
            displayRefreshHz: 165
        )
        if case .uncalibrated = recUnknownAudio {
            // OK — never synthesizes fake conversion when audio telemetry is missing
        } else {
            Issue.record("Expected .uncalibrated when audio latency is unknown")
        }

        // 1.6: 160 matched hits out of 800 detected arrivals (arrivalMatchRatio = 20%, matchRatio = 100%):
        //      MUST expose arrivalMatchRatio ~ 0.20, isSevereMatchFailure == true, confidence == .low!
        var arr800: [NoteArrivalEvent] = []
        var keys160: [LaneKeyPressEvent] = []
        for i in 0..<800 {
            let t = 2.0 + Double(i) * 0.15
            arr800.append(NoteArrivalEvent(lane: i % 4, arrivalTimeSec: t, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3))
            if i < 160 {
                keys160.append(LaneKeyPressEvent(lane: i % 4, timestampSec: t, isDown: true, keyCode: UInt16(i % 4)))
                keys160.append(LaneKeyPressEvent(lane: i % 4, timestampSec: t + 0.04, isDown: false, keyCode: UInt16(i % 4)))
            }
        }
        let rep160of800 = SyncEstimator.analyze(
            arrivals: arr800,
            keyEvents: keys160,
            mode: .autoCenter,
            currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: 0.0,
            expectedLaneCount: 4
        )
        #expect(abs(rep160of800.arrivalMatchRatio - 0.20) < 0.02)
        #expect(rep160of800.isSevereMatchFailure == true)
        #expect(rep160of800.confidence == .low)

        // 2.2A: 1,000 continuous gameplay presses (150ms spacing) with ONLY the middle 160 detected:
        //       Continuous window expansion MUST retain all 1,000 presses -> severe failure & .low confidence!
        var midArr: [NoteArrivalEvent] = []
        var all1000Keys: [LaneKeyPressEvent] = []
        for i in 0..<1000 {
            let t = 2.0 + Double(i) * 0.15
            all1000Keys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: t, isDown: true, keyCode: UInt16(i % 4)))
            all1000Keys.append(LaneKeyPressEvent(lane: i % 4, timestampSec: t + 0.04, isDown: false, keyCode: UInt16(i % 4)))
            if i >= 420 && i < 580 {
                midArr.append(NoteArrivalEvent(lane: i % 4, arrivalTimeSec: t, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3))
            }
        }
        let partialBlindRep = SyncEstimator.analyze(
            arrivals: midArr,
            keyEvents: all1000Keys,
            mode: .autoCenter,
            currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: 0.0,
            expectedLaneCount: 4
        )
        #expect(partialBlindRep.isSevereDetectionFailure == true)
        #expect(partialBlindRep.isSevereMatchFailure == true)
        #expect(partialBlindRep.confidence == .low)

        // 2.2B: 60fps @ 3,800 px/s high-speed 21px tap notes across 20 start phases on 1280x720 -> MUST detect >= 18/20!
        let hw = 1280, hh = 720, hbpr = hw * 4
        let hsLayout = GearLayoutConfig(buttonMode: .fourB, gearLeft: 0.35, gearRight: 0.65, gearTop: 0.05, judgmentLineY: 0.72)
        let hsJudgeY = Double(hh) * hsLayout.judgmentLineY
        let hsLane0X0 = Int(Double(hw) * 0.35) + 8
        let hsLane0X1 = Int(Double(hw) * 0.425) - 8
        var hsDetected = 0
        var hsBuf = [UInt8](repeating: 0, count: hh * hbpr)
        for phase in 0..<20 {
            let tracker = LaneNoteTracker(layout: hsLayout)
            let tArrive = 0.40 + Double(phase) * (1.0 / 60.0 / 20.0)
            var found = false
            for f in 0..<35 {
                let t = Double(f) / 60.0
                _ = hsBuf.withUnsafeMutableBytes { memset($0.baseAddress!, 0, $0.count) }
                let noteY = hsJudgeY - 3800.0 * (tArrive - t)
                let y0 = max(0, Int((noteY - 10.5).rounded()))
                let y1 = min(hh - 1, Int((noteY + 10.5).rounded()))
                if y0 <= y1 && noteY > 10 && noteY < hsJudgeY {
                    for y in y0...y1 {
                        for x in hsLane0X0..<hsLane0X1 {
                            let off = y * hbpr + x * 4
                            hsBuf[off] = 245; hsBuf[off + 1] = 245; hsBuf[off + 2] = 245; hsBuf[off + 3] = 255
                        }
                    }
                }
                let out = hsBuf.withUnsafeBufferPointer { ptr in
                    tracker.processBGRAFrame(baseAddress: ptr.baseAddress!, width: hw, height: hh, bytesPerRow: hbpr, timestampSec: t)
                }
                if out.contains(where: { abs($0.arrivalTimeSec - tArrive) < 0.01 }) { found = true }
            }
            if found { hsDetected += 1 }
        }
        #expect(hsDetected >= 18)

        // 2.3: Ultra-fast 62.5ms jack (+10ms / -10ms -> 42.5ms down-to-down, 30ms hold -> 12.5ms release-to-press gap):
        //      MUST preserve all 320/320 hits (0 chatter drops) and recommend 0 (NOT -10)!
        var fastJackArr: [NoteArrivalEvent] = []
        var fastJackKeys: [LaneKeyPressEvent] = []
        for p in 0..<160 {
            let base = 2.0 + Double(p) * 0.40
            let lane = p % 4
            let a1 = base
            let a2 = base + 0.0625
            let p1 = a1 + 0.010
            let p2 = a2 - 0.010 // 42.5ms after p1, 12.5ms after p1+30ms release!
            fastJackArr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: a1, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3))
            fastJackArr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: a2, scrollSpeedPxPerSec: 1100, observations: 8, fitResidualPx: 0.3))
            fastJackKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: p1, isDown: true, keyCode: UInt16(lane)))
            fastJackKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: p1 + 0.030, isDown: false, keyCode: UInt16(lane)))
            fastJackKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: p2, isDown: true, keyCode: UInt16(lane)))
            fastJackKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: p2 + 0.030, isDown: false, keyCode: UInt16(lane)))
        }
        let fastJackRep = SyncEstimator.analyze(
            arrivals: fastJackArr,
            keyEvents: fastJackKeys,
            mode: .autoCenter,
            currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: 0.0,
            expectedLaneCount: 4
        )
        #expect(fastJackRep.chatterCount == 0)
        #expect(fastJackRep.matchedNotes == 320)
        #expect(fastJackRep.recommendedInGameTiming == 0)

        // 2.4: Same UID device renamed -> upsertProfile updates in place (0 duplicates) and resolves latest timing!
        let profDir = FileManager.default.temporaryDirectory.appendingPathComponent("djmax-uid-rename-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: profDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: profDir) }
        let profURL = profDir.appendingPathComponent("profiles.json")
        let oldNamed = DeviceSyncProfile(
            audioDeviceName: "My DAC v1",
            audioDeviceUID: "USB-DAC-UID-99",
            audioBackend: AudioBackendMode.macCoreASIO.rawValue,
            latencyModelVersion: 2,
            displayName: "BenQ",
            displayRefreshHz: 165,
            measuredAudioLatencyMs: 6.0,
            judgmentTiming: 22,
            updatedAt: Date(timeIntervalSince1970: 1000)
        )
        _ = try SyncProfileStore.upsertProfile(oldNamed, at: profURL)
        let renamed = DeviceSyncProfile(
            audioDeviceName: "My DAC Renamed",
            audioDeviceUID: "USB-DAC-UID-99",
            audioBackend: AudioBackendMode.macCoreASIO.rawValue,
            latencyModelVersion: 2,
            displayName: "BenQ",
            displayRefreshHz: 165,
            measuredAudioLatencyMs: 6.0,
            judgmentTiming: 5,
            updatedAt: Date(timeIntervalSince1970: 2000)
        )
        let afterRename = try SyncProfileStore.upsertProfile(renamed, at: profURL)
        #expect(afterRename.count == 1)
        let resolvedAfterRename = SyncProfileStore.resolveRecommendation(
            profiles: afterRename,
            audioDeviceName: "My DAC Renamed Again",
            audioDeviceUID: "USB-DAC-UID-99",
            audioBackend: .macCoreASIO,
            currentAudioLatencyMs: 6.0,
            displayName: "BenQ",
            displayRefreshHz: 165
        )
        if case .exactSaved(let p) = resolvedAfterRename {
            #expect(p.judgmentTiming == 5)
        } else {
            Issue.record("Expected renamed UID profile to resolve directly to +5")
        }

        // 3.1: SteamEnvStamp distinguishes lockSampleRate48k toggle on non-silent Steam sessions
        let stampLockOn = BottleManager.SteamEnvStamp(
            engineTrack: "djmaxPatched",
            audioPeriodFrames: 64,
            lockSampleRate48k: true,
            showMetalHUD: false,
            hardwareBGADecoding: true,
            targetRefreshRate: 0,
            forceSDR: true,
            dllOverrides: "",
            rawKeyFastpath: "1"
        )
        let stampLockOff = BottleManager.SteamEnvStamp(
            engineTrack: "djmaxPatched",
            audioPeriodFrames: 64,
            lockSampleRate48k: false,
            showMetalHUD: false,
            hardwareBGADecoding: true,
            targetRefreshRate: 0,
            forceSDR: true,
            dllOverrides: "",
            rawKeyFastpath: "1"
        )
        #expect(BottleManager.shouldRestartExistingSteam(previousStamp: stampLockOn, desiredStamp: stampLockOff, isSilentBackgroundSteam: false) == true)
        #expect(BottleManager.shouldRestartExistingSteam(previousStamp: stampLockOn, desiredStamp: stampLockOn, isSilentBackgroundSteam: false) == false)
    }

    @Test("Round 3 regression suite: missed-note & 121ms OCR ambiguity, 80-99 arrival match failure, unverified profile badge, legacy v1 forced-buffer guard, T=-90 200ms hold pre-alignment, periodic edge-cut ambiguity, and hotplug SteamEnvStamp")
    func testRound3ReviewRegressionSuite() async throws {
        // 1.1: Missed first visual notes (10 and 60 missing at 95ms lag) and 121ms / 95..140ms delayed OCR
        //      MUST drop ambiguous FAST flashes using raw physical keyDowns and NEVER auto-save a shifted B0!
        for (delayMs, missingCount) in [(65, 0), (95, 10), (95, 60), (121, 0), (0, 0)] {
            var arr: [NoteArrivalEvent] = []
            var keys: [LaneKeyPressEvent] = []
            var labels: [GameJudgmentLabelEvent] = []
            for i in 0..<120 {
                let t = 1.0 + Double(i)
                let j = Double(i % 11 - 5)
                let lane = (i % 2) * 2
                let fast = i % 4 < 2
                let e1 = fast ? (-47.0 + j) : (47.0 + j)
                let e2 = fast ? (-32.0 + j) : (32.0 + j)
                let p1 = t + (e1 - 35.0) / 1000.0
                if !(fast && ((i / 4) * 2 + i % 2) < missingCount) {
                    arr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: t, scrollSpeedPxPerSec: 1200, observations: 9, fitResidualPx: 0.2))
                }
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: p1, isDown: true, keyCode: UInt16(lane + 1)))
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: p1 + 0.04, isDown: false, keyCode: UInt16(lane + 1)))
                let lag = delayMs == 0 ? 95 + (i * 17) % 46 : (fast ? delayMs : 95)
                labels.append(GameJudgmentLabelEvent(timestampSec: p1 + Double(lag) / 1000.0, isFast: fast, isRisingEdge: true))
                let a2 = t + (fast ? 0.0625 : 0.25)
                let p2 = a2 + (e2 - 35.0) / 1000.0
                arr.append(NoteArrivalEvent(lane: lane + 1, arrivalTimeSec: a2, scrollSpeedPxPerSec: 1200, observations: 9, fitResidualPx: 0.2))
                keys.append(LaneKeyPressEvent(lane: lane + 1, timestampSec: p2, isDown: true, keyCode: UInt16(lane + 2)))
                keys.append(LaneKeyPressEvent(lane: lane + 1, timestampSec: p2 + 0.04, isDown: false, keyCode: UInt16(lane + 2)))
            }
            let r = SyncEstimator.analyze(
                arrivals: arr,
                keyEvents: keys,
                gameLabels: labels,
                mode: .calibrateBaseline,
                currentInGameTiming: 20,
                expectedLaneCount: 4
            )
            if delayMs == 65 && missingCount == 0 {
                #expect(r.isBaselineCalibrationReliable == true)
                #expect(abs(r.captureZeroBiasAtTimingZeroMs - 15.0) < 1.5)
            } else {
                #expect(r.matchedFastLabelHits == 0)
                #expect(r.isBaselineCalibrationReliable == false)
            }
        }

        // 1.3: DeviceSyncProfile.isBaselineVerified == false preserves unverified warning badge on reload
        let unverifiedProfile = DeviceSyncProfile(
            audioDeviceName: "DAC",
            audioDeviceUID: "UID-A",
            audioBackend: AudioBackendMode.macCoreASIO.rawValue,
            latencyModelVersion: 2,
            displayName: "Screen",
            displayRefreshHz: 120,
            measuredAudioLatencyMs: 19.29,
            judgmentTiming: 7,
            isBaselineVerified: false
        )
        let recUnverified = SyncProfileStore.resolveRecommendation(
            profiles: [unverifiedProfile],
            audioDeviceName: "DAC",
            audioDeviceUID: "UID-A",
            audioBackend: .macCoreASIO,
            currentAudioLatencyMs: 19.29,
            displayName: "Screen",
            displayRefreshHz: 120
        )
        #expect(recUnverified.summaryBadgeText.contains("임시"))
        #expect(recUnverified.summaryBadgeText.contains("재교정"))

        // 1.4: 80..99 inputs matched out of 400..495 arrivals (20% arrival match rate) MUST set isSevereMatchFailure == true!
        for n in [80, 95, 99] {
            var arr: [NoteArrivalEvent] = []
            var keys: [LaneKeyPressEvent] = []
            for i in 0..<n {
                let t = 1.0 + Double(i) * 0.4
                let lane = i % 4
                arr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: t, scrollSpeedPxPerSec: 1200, observations: 9, fitResidualPx: 0.2))
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: t - 0.021, isDown: true, keyCode: UInt16(lane + 1)))
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: t + 0.019, isDown: false, keyCode: UInt16(lane + 1)))
                for e in 0..<4 {
                    let off = 1 + e % 3
                    arr.append(NoteArrivalEvent(lane: (lane + off) % 4, arrivalTimeSec: t + Double(e / 3) * 0.1, scrollSpeedPxPerSec: 1200, observations: 9, fitResidualPx: 0.2))
                }
            }
            let r = SyncEstimator.analyze(
                arrivals: arr,
                keyEvents: keys,
                mode: .autoCenter,
                currentInGameTiming: 0,
                fallbackZeroBiasAtTimingZeroMs: 15.0,
                expectedLaneCount: 4,
                baselineCIHalfWidthMs: 1.0
            )
            #expect(r.isSevereMatchFailure == true)
            #expect(r.confidence == .low)
        }

        // 2.1: Legacy v1 profile (req 64, actual forced 256) with useObservedBuffer:true or observedBufferDivergesFromRequested
        //      MUST NOT return false .exactSaved(+22); must mark temporary conversion (displayMatched == false)!
        let forced256 = AudioDeviceTelemetry(
            deviceID: 1,
            deviceUID: "A",
            deviceName: "DAC",
            transportType: "USB",
            isBluetooth: false,
            sampleRateHz: 48_000.0,
            bufferFrameSize: 256,
            minBufferFrameSize: 16,
            maxBufferFrameSize: 4096,
            deviceLatencyFrames: 60,
            streamLatencyFrames: 690,
            safetyOffsetFrames: 48
        )
        let v1Profile = DeviceSyncProfile(
            audioDeviceName: "DAC",
            displayName: "Screen",
            displayRefreshHz: 120,
            measuredAudioLatencyMs: SyncProfileStore.legacyAudioLatencyMs(telemetry: forced256, targetBufferFrames: 64, useObservedBuffer: false),
            judgmentTiming: 22
        )
        let recV1Forced = SyncProfileStore.resolveRecommendation(
            profiles: [v1Profile],
            audioDeviceName: "DAC",
            audioDeviceUID: "A",
            audioBackend: .macCoreASIO,
            currentAudioLatencyMs: SyncProfileStore.effectiveAudioLatencyMs(telemetry: forced256, targetBufferFrames: 64, useObservedBuffer: true),
            currentLegacyAudioLatencyMs: SyncProfileStore.legacyAudioLatencyMs(telemetry: forced256, targetBufferFrames: 64, useObservedBuffer: true),
            observedBufferDivergesFromRequested: true,
            displayName: "Screen",
            displayRefreshHz: 120
        )
        if case .convertedFromReference(let timing, _, _, _, let displayMatched) = recV1Forced {
            #expect(timing == 18)
            #expect(displayMatched == false)
        } else {
            Issue.record("Expected legacy v1 profile under forced 256-frame buffer to return temporary conversion, not exactSaved")
        }

        // 2.2: LiveSyncCalibrator stale generation guard — stopAndAnalyze/cancel with wrong expectedGeneration must be a no-op!
        let cal = LiveSyncCalibrator()
        let curGen = cal.currentSessionGeneration
        await cal.cancel(expectedGeneration: curGen &+ 99)
        #expect(cal.currentSessionGeneration == curGen)
        let staleReport = await cal.stopAndAnalyze(currentInGameTiming: 0, expectedGeneration: curGen &+ 99)
        #expect(cal.currentSessionGeneration == curGen)
        #expect(staleReport.matchedNotes == 0)

        // 3.1A: T = -90 with 200ms/320ms tap holds (true optimal +55, raw = -70ms, 145ms away from T=-90):
        //       held_since pre-alignment MUST preserve all 200/200 clean tap heads and recover +55!
        for holdSec in [0.04, 0.20, 0.32] {
            var arr: [NoteArrivalEvent] = []
            var keys: [LaneKeyPressEvent] = []
            for i in 0..<200 {
                let t = 1.0 + Double(i) * 0.4
                let lane = i % 4
                let rawMs = -70.0 + Double(i % 5 - 2)
                let p = t + rawMs / 1000.0
                arr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: t, scrollSpeedPxPerSec: 1200, observations: 9, fitResidualPx: 0.2))
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: p, isDown: true, keyCode: UInt16(lane + 1)))
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: p + holdSec, isDown: false, keyCode: UInt16(lane + 1)))
            }
            let r = SyncEstimator.analyze(
                arrivals: arr,
                keyEvents: keys,
                mode: .autoCenter,
                currentInGameTiming: -90,
                fallbackZeroBiasAtTimingZeroMs: 15.0,
                expectedLaneCount: 4,
                baselineCIHalfWidthMs: 1.0
            )
            #expect(r.heldBodyDrops == 0)
            #expect(r.matchedNotes == 200)
            #expect(r.recommendedInGameTiming == 55)
            #expect(r.confidence == .high)
        }

        // 3.1B: Periodic 6-note 100ms jacks with 75/100 groups missing first key & last arrival MUST flag periodic ambiguity (.low)
        var cutArr: [NoteArrivalEvent] = []
        var cutKeys: [LaneKeyPressEvent] = []
        for i in 0..<100 {
            for j in 0..<6 {
                let t = 1.0 + Double(i) * 1.5 + Double(j) * 0.1
                let rawMs = -70.0 + Double(i % 5 - 2)
                let lane = i % 4
                if !(i < 75 && j == 5) {
                    cutArr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: t, scrollSpeedPxPerSec: 1200, observations: 9, fitResidualPx: 0.2))
                }
                if !(i < 75 && j == 0) {
                    cutKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: t + rawMs / 1000.0, isDown: true, keyCode: UInt16(lane + 1)))
                    cutKeys.append(LaneKeyPressEvent(lane: lane, timestampSec: t + rawMs / 1000.0 + 0.04, isDown: false, keyCode: UInt16(lane + 1)))
                }
            }
        }
        let cutRep = SyncEstimator.analyze(
            arrivals: cutArr,
            keyEvents: cutKeys,
            mode: .autoCenter,
            currentInGameTiming: 0,
            fallbackZeroBiasAtTimingZeroMs: 15.0,
            expectedLaneCount: 4,
            baselineCIHalfWidthMs: 1.0
        )
        #expect(cutRep.isPeriodicAmbiguityWarning == true)
        #expect(cutRep.confidence == .low)

        // 3.3: SteamEnvStamp distinguishes launcherManagesHotplugAudio flag (GUI vs CLI Steam reuse)
        let stampGUI = BottleManager.SteamEnvStamp(
            engineTrack: "djmaxPatched",
            audioPeriodFrames: 64,
            lockSampleRate48k: true,
            launcherManagesHotplugAudio: true,
            showMetalHUD: false,
            hardwareBGADecoding: true,
            targetRefreshRate: 0,
            forceSDR: true,
            dllOverrides: "",
            rawKeyFastpath: "1"
        )
        let stampCLI = BottleManager.SteamEnvStamp(
            engineTrack: "djmaxPatched",
            audioPeriodFrames: 64,
            lockSampleRate48k: true,
            launcherManagesHotplugAudio: false,
            showMetalHUD: false,
            hardwareBGADecoding: true,
            targetRefreshRate: 0,
            forceSDR: true,
            dllOverrides: "",
            rawKeyFastpath: "1"
        )
        #expect(BottleManager.shouldRestartExistingSteam(previousStamp: stampGUI, desiredStamp: stampCLI, isSilentBackgroundSteam: false) == true)
    }

    @Test("Round 4 regression suite: chord missing-note OCR guard, origin-invariant 165ms/190ms boundary & ML censoring, blind-lane detection, unverified reference conversion, and outer-lane long-note gear bridging")
    func testRound4ReviewRegressionSuite() throws {
        // 1.1: Simultaneous chord (`gap = 0.0`, 15ms key spread, 65ms OCR lag) where FAST visual note is dropped:
        //      missing 0..50 must drop ambiguous chord labels & keep balanced B0 ~ +15.0ms (+20); missing 60 must block auto-save!
        for missing in [0, 20, 50, 60] {
            var arr: [NoteArrivalEvent] = []
            var keys: [LaneKeyPressEvent] = []
            var labels: [GameJudgmentLabelEvent] = []
            for i in 0..<120 {
                let t = 1.0 + Double(i)
                let j = Double(i % 11 - 5)
                let lane = (i % 2) * 2
                let fast = i % 4 < 2
                let e1 = fast ? (-47.0 + j) : (47.0 + j)
                let e2 = fast ? (-32.0 + j) : (32.0 + j)
                let p1 = t + (e1 - 35.0) / 1000.0
                if !(fast && ((i / 4) * 2 + i % 2) < missing) {
                    arr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: t, scrollSpeedPxPerSec: 1200, observations: 9, fitResidualPx: 0.2))
                }
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: p1, isDown: true, keyCode: UInt16(lane + 1)))
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: p1 + 0.04, isDown: false, keyCode: UInt16(lane + 1)))
                labels.append(GameJudgmentLabelEvent(timestampSec: p1 + (fast ? 0.065 : 0.095), isFast: fast, isRisingEdge: true))
                let a2 = t + (fast ? 0.0 : 0.25)
                let p2 = a2 + (e2 - 35.0) / 1000.0
                arr.append(NoteArrivalEvent(lane: lane + 1, arrivalTimeSec: a2, scrollSpeedPxPerSec: 1200, observations: 9, fitResidualPx: 0.2))
                keys.append(LaneKeyPressEvent(lane: lane + 1, timestampSec: p2, isDown: true, keyCode: UInt16(lane + 2)))
                keys.append(LaneKeyPressEvent(lane: lane + 1, timestampSec: p2 + 0.04, isDown: false, keyCode: UInt16(lane + 2)))
            }
            let r = SyncEstimator.analyze(
                arrivals: arr,
                keyEvents: keys,
                gameLabels: labels,
                mode: .calibrateBaseline,
                currentInGameTiming: 20,
                expectedLaneCount: 4
            )
            if missing < 60 {
                #expect(r.matchedFastLabelHits == 60 - missing)
                #expect(r.isBaselineCalibrationReliable == true)
                #expect(abs(r.captureZeroBiasAtTimingZeroMs - 15.0) < 0.8)
            } else {
                #expect(r.matchedFastLabelHits == 0)
                #expect(r.isBaselineCalibrationReliable == false)
            }
        }

        // 1.2A: Identical relative 165ms spacing MUST produce bit-identical label counts & auto-save decision
        //       regardless of timestamp origin (0s vs 1,000,000s host uptime)!
        var originResults: [(Int, Bool)] = []
        for offset in [0.0, 600.0, 10_000.0, 100_000.0, 1_000_000.0] {
            var arr: [NoteArrivalEvent] = []
            var keys: [LaneKeyPressEvent] = []
            var labels: [GameJudgmentLabelEvent] = []
            for i in 0..<120 {
                let t = 1.0 + Double(i) + offset
                let j = Double(i % 11 - 5)
                let lane = (i % 2) * 2
                let fast = i % 4 < 2
                let e1 = fast ? (-47.0 + j) : (47.0 + j)
                let e2 = fast ? (-32.0 + j) : (32.0 + j)
                let aPrev = t - (fast ? 0.130 : 0.25)
                let pPrev = aPrev + (e2 - 35.0) / 1000.0
                let p1 = t + (e1 - 35.0) / 1000.0
                arr.append(NoteArrivalEvent(lane: lane + 1, arrivalTimeSec: aPrev, scrollSpeedPxPerSec: 1200, observations: 9, fitResidualPx: 0.2))
                keys.append(LaneKeyPressEvent(lane: lane + 1, timestampSec: pPrev, isDown: true, keyCode: UInt16(lane + 2)))
                keys.append(LaneKeyPressEvent(lane: lane + 1, timestampSec: pPrev + 0.04, isDown: false, keyCode: UInt16(lane + 2)))
                arr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: t, scrollSpeedPxPerSec: 1200, observations: 9, fitResidualPx: 0.2))
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: p1, isDown: true, keyCode: UInt16(lane + 1)))
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: p1 + 0.04, isDown: false, keyCode: UInt16(lane + 1)))
                labels.append(GameJudgmentLabelEvent(timestampSec: p1 + 0.050, isFast: fast, isRisingEdge: true))
            }
            let r = SyncEstimator.analyze(
                arrivals: arr,
                keyEvents: keys,
                gameLabels: labels,
                mode: .calibrateBaseline,
                currentInGameTiming: 20,
                expectedLaneCount: 4
            )
            originResults.append((r.matchedFastLabelHits, r.isBaselineCalibrationReliable))
        }
        #expect(originResults.allSatisfy { $0 == originResults[0] })

        // 1.2B: 166ms & 180ms delayed OCR on 62.5ms pairs MUST be blocked (`auto == false`)
        for lagMs in [166.0, 180.0] {
            var arr: [NoteArrivalEvent] = []
            var keys: [LaneKeyPressEvent] = []
            var labels: [GameJudgmentLabelEvent] = []
            for i in 0..<120 {
                let t = 1.0 + Double(i)
                let j = Double(i % 11 - 5)
                let lane = (i % 2) * 2
                let fast = i % 4 < 2
                let e1 = fast ? (-47.0 + j) : (47.0 + j)
                let e2 = fast ? (-32.0 + j) : (32.0 + j)
                let p1 = t + (e1 - 35.0) / 1000.0
                let a2 = t + (fast ? 0.0625 : 0.25)
                let p2 = a2 + (e2 - 35.0) / 1000.0
                arr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: t, scrollSpeedPxPerSec: 1200, observations: 9, fitResidualPx: 0.2))
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: p1, isDown: true, keyCode: UInt16(lane + 1)))
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: p1 + 0.04, isDown: false, keyCode: UInt16(lane + 1)))
                labels.append(GameJudgmentLabelEvent(timestampSec: p1 + (fast ? lagMs : 95.0) / 1000.0, isFast: fast, isRisingEdge: true))
                arr.append(NoteArrivalEvent(lane: lane + 1, arrivalTimeSec: a2, scrollSpeedPxPerSec: 1200, observations: 9, fitResidualPx: 0.2))
                keys.append(LaneKeyPressEvent(lane: lane + 1, timestampSec: p2, isDown: true, keyCode: UInt16(lane + 2)))
                keys.append(LaneKeyPressEvent(lane: lane + 1, timestampSec: p2 + 0.04, isDown: false, keyCode: UInt16(lane + 2)))
            }
            let r = SyncEstimator.analyze(
                arrivals: arr,
                keyEvents: keys,
                gameLabels: labels,
                mode: .calibrateBaseline,
                currentInGameTiming: 20,
                expectedLaneCount: 4
            )
            #expect(r.matchedFastLabelHits == 0)
            #expect(r.isBaselineCalibrationReliable == false)
        }

        // 1.3: Per-lane visual blindness (Lane 0 completely hidden or 50% missing with 200 physical keys):
        //      0/200 MUST flag blindLaneIndices == [0] & .low confidence; 100/200 MUST cap confidence at .medium!
        for missedLane0 in [100, 200] {
            var arr: [NoteArrivalEvent] = []
            var keys: [LaneKeyPressEvent] = []
            for i in 0..<800 {
                let lane = i % 4
                let t = 1.0 + Double(i) * 0.2
                let raw = (lane == 0 ? -5.0 : -35.0) + Double((i % 5) - 2)
                if !(lane == 0 && (i / 4) < missedLane0) {
                    arr.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: t, scrollSpeedPxPerSec: 1200, observations: 9, fitResidualPx: 0.2))
                }
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: t + raw / 1000.0, isDown: true, keyCode: UInt16(lane + 1)))
                keys.append(LaneKeyPressEvent(lane: lane, timestampSec: t + raw / 1000.0 + 0.20, isDown: false, keyCode: UInt16(lane + 1)))
            }
            let r = SyncEstimator.analyze(
                arrivals: arr,
                keyEvents: keys,
                mode: .autoCenter,
                currentInGameTiming: 20,
                fallbackZeroBiasAtTimingZeroMs: 15.0,
                expectedLaneCount: 4,
                baselineCIHalfWidthMs: 1.0
            )
            #expect(r.isLowDetectionWarning == true)
            if missedLane0 == 200 {
                #expect(r.blindLaneIndices == [0])
                #expect(r.confidence == .low)
            } else {
                #expect(r.confidence == .medium)
            }
        }

        // 7: Unverified profile (`isBaselineVerified == false`) MUST stay marked temporary across buffer/device conversion
        let unverified = DeviceSyncProfile(
            audioDeviceName: "DAC A",
            audioDeviceUID: "UID-A",
            audioBackend: AudioBackendMode.macCoreASIO.rawValue,
            latencyModelVersion: 2,
            displayName: "Screen",
            displayRefreshHz: 120,
            measuredAudioLatencyMs: 19.29,
            judgmentTiming: 7,
            isBaselineVerified: false
        )
        let convBuf = SyncProfileStore.resolveRecommendation(
            profiles: [unverified],
            audioDeviceName: "DAC A",
            audioDeviceUID: "UID-A",
            audioBackend: .macCoreASIO,
            currentAudioLatencyMs: 27.29,
            displayName: "Screen",
            displayRefreshHz: 120
        )
        if case .convertedFromReference(_, _, _, _, let displayMatched) = convBuf {
            #expect(displayMatched == false)
            #expect(convBuf.summaryBadgeText.contains("임시 환산"))
            #expect(convBuf.summaryBadgeText.contains("미검증 B₀"))
        } else {
            Issue.record("Expected temporary conversion warning when converting an unverified profile across buffer change")
        }
        let convOther = SyncProfileStore.resolveRecommendation(
            profiles: [unverified],
            audioDeviceName: "DAC B",
            audioDeviceUID: "UID-B",
            audioBackend: .macCoreASIO,
            currentAudioLatencyMs: 19.29,
            displayName: "Screen",
            displayRefreshHz: 120
        )
        if case .convertedFromReference(_, _, _, _, let displayMatched) = convOther {
            #expect(displayMatched == false)
            #expect(convOther.summaryBadgeText.contains("미검증 B₀"))
        } else {
            Issue.record("Expected temporary conversion warning when converting from an unverified reference profile")
        }

        // Outer-lane full-height bright long note MUST NOT truncate 4-lane gear to 3 lanes on first-time auto-detect!
        let gw = 640, gh = 414
        var pixels = [UInt8](repeating: 45, count: gw * gh * 4)
        for y in 0..<gh {
            for x in 0..<gw {
                let off = (y * gw + x) * 4
                pixels[off + 3] = 255
                // Bright side rails at x = 195..205 (lum 144) and x = 437..447 (lum 190)
                if (x >= 195 && x <= 205) || (x >= 437 && x <= 447) {
                    let v: UInt8 = x < 300 ? 144 : 190
                    pixels[off] = v; pixels[off + 1] = v; pixels[off + 2] = v
                } else if x >= 207 && x <= 435 {
                    // Pitch-black 4-lane gear interior
                    pixels[off] = 0; pixels[off + 1] = 0; pixels[off + 2] = 0
                    // Full-height glowing 250-luminance long note covering Lane 1 (x = 215..268), leaving 8px dark sliver (207..214)
                    if x >= 215 && x <= 268 && y < 296 {
                        pixels[off] = 250; pixels[off + 1] = 240; pixels[off + 2] = 220
                    }
                    // Bright yellow judgment bar at y = 297..303
                    if y >= 297 && y <= 303 {
                        pixels[off] = 40; pixels[off + 1] = 220; pixels[off + 2] = 245
                    }
                }
            }
        }
        let cgImg: CGImage = pixels.withUnsafeMutableBytes { rawBuf in
            let ctx = CGContext(
                data: rawBuf.baseAddress,
                width: gw,
                height: gh,
                bitsPerComponent: 8,
                bytesPerRow: gw * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            )!
            return ctx.makeImage()!
        }
        let detectedGear = LiveSyncCalibrator.autoDetectGearGeometry(from: cgImg)
        #expect(detectedGear != nil)
        if let g = detectedGear {
            let leftPx = g.left * Double(gw)
            let rightPx = g.right * Double(gw)
            #expect(abs(leftPx - 207.0) <= 6.0)
            #expect(abs(rightPx - 436.0) <= 6.0)
        }
    }

    @Test("Round 5 hardening: judgment-line confirmation state, profile trust true>nil>false, X/Y consensus & key-guide guard, active-play FPS/gap B0 protection, and single-flight OCR warmup")
    func testRound5HardeningSuite() async {
        // 1. GearLayoutConfig.hasConfirmedJudgmentLine compatibility & DFKL bypass prevention
        let freshDefault = GearLayoutConfig()
        #expect(freshDefault.hasConfirmedJudgmentLine == false)
        #expect(freshDefault.hasBeenConfigured == false)

        // Legacy file with ONLY DFKL key preset (`isConfigured = true`, no B₀ / no calibratedJudgmentLineY) must require Y confirmation!
        let legacyKeyPresetOnly = GearLayoutConfig(
            gearLeft: 0.366,
            gearRight: 0.634,
            judgmentLineY: 0.725,
            isConfigured: true,
            isJudgmentLineConfirmed: nil
        )
        #expect(legacyKeyPresetOnly.hasConfirmedJudgmentLine == false)
        #expect(legacyKeyPresetOnly.hasBeenConfigured == false)

        // Existing calibrated user file (`B₀` + `calibratedJudgmentLineY` present, `isJudgmentLineConfirmed == nil`) stays confirmed!
        let existingUserLayout = GearLayoutConfig(
            gearLeft: 0.366,
            gearRight: 0.634,
            judgmentLineY: 0.702,
            calibratedCaptureZeroBiasMs: 2.037,
            calibratedJudgmentLineY: 0.702,
            isConfigured: true,
            isJudgmentLineConfirmed: nil
        )
        #expect(existingUserLayout.hasConfirmedJudgmentLine == true)
        #expect(existingUserLayout.hasBeenConfigured == true)

        // Explicit `isJudgmentLineConfirmed == false` blocks even if gear X edges moved
        let unconfirmedAfterAutoDetect = GearLayoutConfig(
            gearLeft: 0.366,
            gearRight: 0.634,
            judgmentLineY: 0.725,
            isConfigured: nil,
            isJudgmentLineConfirmed: false
        )
        #expect(unconfirmedAfterAutoDetect.hasConfirmedJudgmentLine == false)
        #expect(unconfirmedAfterAutoDetect.hasBeenConfigured == false)

        // Explicit `isJudgmentLineConfirmed == true` confirms
        let confirmedExplicit = GearLayoutConfig(
            gearLeft: 0.366,
            gearRight: 0.634,
            judgmentLineY: 0.702,
            isConfigured: true,
            isJudgmentLineConfirmed: true
        )
        #expect(confirmedExplicit.hasConfirmedJudgmentLine == true)
        #expect(confirmedExplicit.hasBeenConfigured == true)

        // 2. Profile trust priority (`true > nil > false`) on BOTH same-device buffer change and cross-device conversion
        let manualNilProfile = DeviceSyncProfile(
            audioDeviceName: "외장 헤드폰",
            audioDeviceUID: "HP-UID-1",
            audioBackend: AudioBackendMode.macCoreASIO.rawValue,
            latencyModelVersion: 2,
            displayName: "BenQ EX2710S",
            displayRefreshHz: 165,
            measuredAudioLatencyMs: 5.4,
            judgmentTiming: 18,
            isBaselineVerified: nil
        )
        // Same device + same buffer: preserves user's saved +18 directly (`.exactSaved`)
        let sameBufRec = SyncProfileStore.resolveRecommendation(
            profiles: [manualNilProfile],
            audioDeviceName: "외장 헤드폰",
            audioDeviceUID: "HP-UID-1",
            audioBackend: .macCoreASIO,
            currentAudioLatencyMs: 5.4,
            displayName: "BenQ EX2710S",
            displayRefreshHz: 165
        )
        if case .exactSaved(let saved) = sameBufRec {
            #expect(saved.judgmentTiming == 18)
        } else {
            Issue.record("Expected exactSaved for same device & same buffer")
        }

        // Same device + buffer change (5.4ms -> 8.4ms) from `nil` profile: converts to +15 AND marks temporary (`displayMatched == false`)!
        let sameDevNilBufChange = SyncProfileStore.resolveRecommendation(
            profiles: [manualNilProfile],
            audioDeviceName: "외장 헤드폰",
            audioDeviceUID: "HP-UID-1",
            audioBackend: .macCoreASIO,
            currentAudioLatencyMs: 8.4,
            displayName: "BenQ EX2710S",
            displayRefreshHz: 165
        )
        if case .convertedFromReference(let timing, _, _, _, let matched) = sameDevNilBufChange {
            #expect(timing == 15)
            #expect(matched == false)
        } else {
            Issue.record("Expected convertedFromReference(displayMatched: false) for nil-profile buffer change")
        }

        // Cross-device conversion strictly prefers `true` > `nil` > `false` on the same display/Hz/backend
        let olderVerified = DeviceSyncProfile(
            audioDeviceName: "Verified DAC",
            audioDeviceUID: "DAC-VER",
            audioBackend: AudioBackendMode.macCoreASIO.rawValue,
            latencyModelVersion: 2,
            displayName: "BenQ EX2710S",
            displayRefreshHz: 165,
            measuredAudioLatencyMs: 5.4,
            judgmentTiming: 20,
            isBaselineVerified: true,
            updatedAt: Date(timeIntervalSince1970: 1_000)
        )
        let newerNil = DeviceSyncProfile(
            audioDeviceName: "Manual HP",
            audioDeviceUID: "HP-NIL",
            audioBackend: AudioBackendMode.macCoreASIO.rawValue,
            latencyModelVersion: 2,
            displayName: "BenQ EX2710S",
            displayRefreshHz: 165,
            measuredAudioLatencyMs: 5.4,
            judgmentTiming: 12,
            isBaselineVerified: nil,
            updatedAt: Date(timeIntervalSince1970: 2_000)
        )
        let newestFalse = DeviceSyncProfile(
            audioDeviceName: "Unverified HP",
            audioDeviceUID: "HP-FALSE",
            audioBackend: AudioBackendMode.macCoreASIO.rawValue,
            latencyModelVersion: 2,
            displayName: "BenQ EX2710S",
            displayRefreshHz: 165,
            measuredAudioLatencyMs: 5.4,
            judgmentTiming: 5,
            isBaselineVerified: false,
            updatedAt: Date(timeIntervalSince1970: 3_000)
        )
        let crossWithVerified = SyncProfileStore.resolveRecommendation(
            profiles: [newestFalse, newerNil, olderVerified],
            audioDeviceName: "New IEM",
            audioDeviceUID: "IEM-NEW",
            audioBackend: .macCoreASIO,
            currentAudioLatencyMs: 8.4,
            displayName: "BenQ EX2710S",
            displayRefreshHz: 165
        )
        if case .convertedFromReference(let timing, let ref, _, _, let matched) = crossWithVerified {
            #expect(ref.audioDeviceUID == "DAC-VER")
            #expect(timing == 17)
            #expect(matched == true)
        } else {
            Issue.record("Expected explicit verified (`true`) reference to beat newer `nil` and `false`")
        }

        // Without `true`, `nil` beats `false` AND marks temporary (`displayMatched == false`)
        let crossNilVsFalse = SyncProfileStore.resolveRecommendation(
            profiles: [newestFalse, newerNil],
            audioDeviceName: "New IEM",
            audioDeviceUID: "IEM-NEW",
            audioBackend: .macCoreASIO,
            currentAudioLatencyMs: 8.4,
            displayName: "BenQ EX2710S",
            displayRefreshHz: 165
        )
        if case .convertedFromReference(let timing, let ref, _, _, let matched) = crossNilVsFalse {
            #expect(ref.audioDeviceUID == "HP-NIL")
            #expect(timing == 9)
            #expect(matched == false)
        } else {
            Issue.record("Expected `nil` reference to beat `false` while marking temporary")
        }

        // 3. Judgment-line competing-band guard & 5-frame X/Y consensus separation (1280x752 gear)
        func makeSyntheticGearFrame(hasGuideAt621: Bool, hasBarAt702: Bool) -> CGImage {
            let gw = 1280
            let gh = 752
            var px = [UInt8](repeating: 45, count: gw * gh * 4)
            let xL = 468 // ~36.6%
            let xR = 812 // ~63.4%
            let barY = 528 // ~70.2%
            let guideY = 467 // ~62.1%
            for y in 0..<gh {
                for x in 0..<gw {
                    let off = (y * gw + x) * 4
                    px[off + 3] = 255
                    if (x >= xL - 10 && x <= xL - 2) || (x >= xR + 2 && x <= xR + 10) {
                        px[off] = 150; px[off + 1] = 150; px[off + 2] = 150
                    } else if x >= xL && x <= xR {
                        if y < barY + 4 {
                            // Dark play track
                            px[off] = 4; px[off + 1] = 4; px[off + 2] = 4
                        } else {
                            // Key deck below judgment bar
                            px[off] = 36; px[off + 1] = 36; px[off + 2] = 38
                        }
                        if hasBarAt702 && abs(y - barY) <= 4 {
                            px[off] = 40; px[off + 1] = 215; px[off + 2] = 240
                        }
                        if hasGuideAt621 && abs(y - guideY) <= 6 {
                            px[off] = 205; px[off + 1] = 205; px[off + 2] = 210
                        }
                    }
                }
            }
            return px.withUnsafeMutableBytes { raw in
                let ctx = CGContext(
                    data: raw.baseAddress,
                    width: gw,
                    height: gh,
                    bitsPerComponent: 8,
                    bytesPerRow: gw * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
                )!
                return ctx.makeImage()!
            }
        }

        let normalFrame = makeSyntheticGearFrame(hasGuideAt621: false, hasBarAt702: true)
        let guideAndBarFrame = makeSyntheticGearFrame(hasGuideAt621: true, hasBarAt702: true)
        let guideOnlyFrame = makeSyntheticGearFrame(hasGuideAt621: true, hasBarAt702: false)
        let blankBarFrame = makeSyntheticGearFrame(hasGuideAt621: false, hasBarAt702: false)

        // 3a. 5 normal frames -> detects 70.2% with 5/5 X and 5/5 Y consensus
        let cNormal5 = LiveSyncCalibrator.autoDetectConsensusGearGeometry(from: Array(repeating: normalFrame, count: 5))
        #expect(cNormal5 != nil)
        #expect(cNormal5?.agreedFrames == 5)
        #expect(cNormal5?.judgmentLineAgreedFrames == 5)
        if let jy = cNormal5?.judgmentLineY {
            #expect(abs(jy - 0.702) <= 0.01)
        } else {
            Issue.record("Expected 70.2% judgment line on 5 clean frames")
        }

        // 3b. 5 frames where BOTH 62.1% key guide and 70.2% bar are visible -> rejects 62.1% (returns nil Y)
        let cGuideBar5 = LiveSyncCalibrator.autoDetectConsensusGearGeometry(from: Array(repeating: guideAndBarFrame, count: 5))
        #expect(cGuideBar5 != nil)
        #expect(cGuideBar5?.agreedFrames == 5)
        #expect(cGuideBar5?.judgmentLineY == nil)

        // 3c. 1 guide-only + 4 blank -> Y agreement 1 < 3 -> nil (never locks 62.1%)
        let cGuide1 = LiveSyncCalibrator.autoDetectConsensusGearGeometry(from: [guideOnlyFrame, blankBarFrame, blankBarFrame, blankBarFrame, blankBarFrame])
        #expect(cGuide1 != nil)
        #expect(cGuide1?.judgmentLineY == nil)

        // 3d. 2 guide-only + 2 normal + 1 blank -> 2:2 tie and < 3 -> nil (never tie-breaks to 62.1%)
        let cTie = LiveSyncCalibrator.autoDetectConsensusGearGeometry(from: [guideOnlyFrame, guideOnlyFrame, normalFrame, normalFrame, blankBarFrame])
        #expect(cTie != nil)
        #expect(cTie?.judgmentLineY == nil)

        // 3e. 2 guide-only + 3 normal -> 3/5 beats 2 -> picks 70.2%
        let cMajority3 = LiveSyncCalibrator.autoDetectConsensusGearGeometry(from: [guideOnlyFrame, guideOnlyFrame, normalFrame, normalFrame, normalFrame])
        #expect(cMajority3 != nil)
        #expect(cMajority3?.judgmentLineAgreedFrames == 3)
        if let jy = cMajority3?.judgmentLineY {
            #expect(abs(jy - 0.702) <= 0.01)
        } else {
            Issue.record("Expected 70.2% when 3 of 5 frames cleanly agree")
        }

        // 4. Active-play FPS & Capture Gap Stats protection for Step 1 B₀ auto-save
        var b0Arrivals: [NoteArrivalEvent] = []
        var b0Keys: [LaneKeyPressEvent] = []
        var b0Labels: [GameJudgmentLabelEvent] = []
        let trueB0 = 15.0
        for i in 0..<200 {
            let lane = i % 4
            let tArr = 2.0 + Double(i) * 0.25
            // Alternate near-boundary FAST (-48..-38ms) and SLOW (+38..+48ms) hits
            let trueErrMs: Double = (i % 2 == 0)
                ? (-48.0 + Double(i % 11))
                : (38.0 + Double(i % 11))
            let rawErrMs = trueErrMs - trueB0
            let tPress = tArr + rawErrMs / 1000.0
            b0Arrivals.append(NoteArrivalEvent(lane: lane, arrivalTimeSec: tArr, scrollSpeedPxPerSec: 4800.0, observations: 6, fitResidualPx: 0.4))
            b0Keys.append(LaneKeyPressEvent(lane: lane, timestampSec: tPress, isDown: true, keyCode: UInt16(lane)))
            b0Keys.append(LaneKeyPressEvent(lane: lane, timestampSec: tPress + 0.04, isDown: false, keyCode: UInt16(lane)))
            if trueErrMs < -41.7 && i % 4 == 0 {
                b0Labels.append(GameJudgmentLabelEvent(timestampSec: tPress + 0.035, isFast: true, isRisingEdge: true))
            } else if trueErrMs > 41.7 && i % 4 == 1 {
                b0Labels.append(GameJudgmentLabelEvent(timestampSec: tPress + 0.035, isFast: false, isRisingEdge: true))
            }
        }

        // 4a. High-speed 4800px/s at 60fps -> isHighSpeedLowFPSWarning == true AND blocks B₀ auto-save!
        let rLowFPS = SyncEstimator.analyze(
            arrivals: b0Arrivals,
            keyEvents: b0Keys,
            gameLabels: b0Labels,
            mode: .calibrateBaseline,
            currentInGameTiming: 0,
            expectedLaneCount: 4,
            captureAverageFPS: 60.0
        )
        #expect(rLowFPS.isHighSpeedLowFPSWarning == true)
        #expect(rLowFPS.isBaselineCalibrationReliable == false)

        // 4b. Whole-session idle avgFPS = 38fps (song-select pause) BUT active-play FPS = 119.5fps with 1 isolated 40ms hiccup -> stays reliable!
        let cleanActiveGaps = SyncCaptureGapStats(
            activePlayFrameIntervals: 2400,
            activePlayAverageFPS: 119.5,
            activePlayMaxFrameGapMs: 40.0,
            activePlayP99FrameGapMs: 9.5,
            activePlayLongGapCount: 1,
            activePlaySevereStallCount: 0,
            activePlayMaxSevereStallMs: 0
        )
        let rCleanActive = SyncEstimator.analyze(
            arrivals: b0Arrivals,
            keyEvents: b0Keys,
            gameLabels: b0Labels,
            mode: .calibrateBaseline,
            currentInGameTiming: 0,
            expectedLaneCount: 4,
            captureAverageFPS: 38.0,
            captureGapStats: cleanActiveGaps
        )
        #expect(rCleanActive.isHighSpeedLowFPSWarning == false)
        #expect(rCleanActive.isSustainedCaptureDropWarning == false)
        #expect(rCleanActive.isBaselineCalibrationReliable == true)

        // 4c. Sustained active-play drops (p99 42ms over 300 intervals) -> blocks B₀ auto-save!
        let badActiveGaps = SyncCaptureGapStats(
            activePlayFrameIntervals: 300,
            activePlayAverageFPS: 115.0,
            activePlayMaxFrameGapMs: 85.0,
            activePlayP99FrameGapMs: 42.0,
            activePlayLongGapCount: 18,
            activePlaySevereStallCount: 2,
            activePlayMaxSevereStallMs: 780.0
        )
        let rSustainedDrop = SyncEstimator.analyze(
            arrivals: b0Arrivals,
            keyEvents: b0Keys,
            gameLabels: b0Labels,
            mode: .calibrateBaseline,
            currentInGameTiming: 0,
            expectedLaneCount: 4,
            captureAverageFPS: 115.0,
            captureGapStats: badActiveGaps
        )
        #expect(rSustainedDrop.isSustainedCaptureDropWarning == true)
        #expect(rSustainedDrop.captureGapStats?.activePlaySevereStallCount == 2)
        #expect(rSustainedDrop.isBaselineCalibrationReliable == false)

        // 4d. Below minimum sample count (50 < 120) -> does NOT trigger sustained drop block
        let shortActiveGaps = SyncCaptureGapStats(
            activePlayFrameIntervals: 50,
            activePlayAverageFPS: 118.0,
            activePlayMaxFrameGapMs: 45.0,
            activePlayP99FrameGapMs: 42.0,
            activePlayLongGapCount: 5
        )
        #expect(shortActiveGaps.hasSufficientGapSamples == false)
        #expect(shortActiveGaps.isSustainedFrameDropWarning == false)

        // 5. Single-flight Vision OCR warmup: timeout + retry dedup, user cancel, hard-cancel non-overlap, process-wide sharing
        final class CounterBox: @unchecked Sendable {
            private let lock = NSLock()
            var count = 0
            func inc() -> Int { lock.withLock { count += 1; return count } }
            func value() -> Int { lock.withLock { count } }
        }

        let coord = VisionOCRWarmupCoordinator()
        let runs1 = CounterBox()
        let gate1 = DispatchSemaphore(value: 0)
        coord.resetForTesting(runner: { _ in
            _ = runs1.inc()
            _ = gate1.wait(timeout: .now() + 2.0)
            return .success(())
        }, hardCancelSeconds: 5.0)

        // 5a. First caller hits 60ms UI timeout -> returns `.timedOut`, does NOT mark warmed up, keeps single-flight inFlight
        let t1 = await coord.warmupIfNeeded(timeoutSeconds: 0.06)
        #expect(t1 == .timedOut)
        #expect(coord.isWarmedUp == false)
        #expect(coord.isInFlight == true)
        #expect(runs1.value() == 1)

        // 5b. Retry joins the EXACT same in-flight single-flight (no duplicate runner!) and completes when gate opens
        let retryTask = Task { await coord.warmupIfNeeded(timeoutSeconds: 2.0) }
        try? await Task.sleep(nanoseconds: 40_000_000)
        gate1.signal()
        let t2 = await retryTask.value
        #expect(t2 == .ready)
        #expect(coord.isWarmedUp == true)
        #expect(coord.isInFlight == false)
        #expect(runs1.value() == 1)

        // 5c. Subsequent call returns `.ready` immediately without re-invoking runner
        let t3 = await coord.warmupIfNeeded(timeoutSeconds: 0.05)
        #expect(t3 == .ready)
        #expect(runs1.value() == 1)

        // 5d. User cancellation during warmup detaches immediately with `.cancelled`
        let runsCancel = CounterBox()
        let gateCancel = DispatchSemaphore(value: 0)
        coord.resetForTesting(runner: { _ in
            _ = runsCancel.inc()
            _ = gateCancel.wait(timeout: .now() + 2.0)
            return .success(())
        }, hardCancelSeconds: 5.0)
        final class HookBox: @unchecked Sendable {
            private let lock = NSLock()
            var fn: (@Sendable () -> Void)?
            func set(_ f: @escaping @Sendable () -> Void) { lock.withLock { fn = f } }
            func fire() { let f = lock.withLock { fn }; f?() }
        }
        let cancelHook = HookBox()
        let cancelTask = Task {
            await coord.warmupIfNeeded(timeoutSeconds: 2.0, registerCancelHook: { cancelHook.set($0) })
        }
        try? await Task.sleep(nanoseconds: 40_000_000)
        cancelHook.fire()
        let cancelOut = await cancelTask.value
        #expect(cancelOut == .cancelled)
        gateCancel.signal()
        try? await Task.sleep(nanoseconds: 40_000_000)

        // 5e. Hard-cancel (80ms) fires `wasHardCancelled`, prevents overlapping duplicate until runner exits, and never marks warmed up
        let runsHard = CounterBox()
        let gateHard = DispatchSemaphore(value: 0)
        coord.resetForTesting(runner: { _ in
            _ = runsHard.inc()
            _ = gateHard.wait(timeout: .now() + 2.0)
            return .success(())
        }, hardCancelSeconds: 0.08)
        let hardTask = Task { await coord.warmupIfNeeded(timeoutSeconds: 2.0) }
        try? await Task.sleep(nanoseconds: 140_000_000)
        // Even AFTER hard-cancel fired, runner hasn't exited yet so `isInFlight` MUST still be true (zero duplicate!)
        #expect(coord.isInFlight == true)
        let overlapAttempt = await coord.warmupIfNeeded(timeoutSeconds: 0.04)
        #expect(overlapAttempt == .timedOut)
        #expect(runsHard.value() == 1)
        gateHard.signal()
        let hardOut = await hardTask.value
        if case .failed = hardOut {
            // Expected failure because hard cancel fired before completion
        } else {
            Issue.record("Expected hard-cancelled warmup to report `.failed`, got \(hardOut)")
        }
        #expect(coord.isWarmedUp == false)
        #expect(coord.isInFlight == false)

        // 6. Lightweight `BottleManager.matchingProcessIDs` returns empty cleanly for non-existent Wine target
        #expect(BottleManager.matchingProcessIDs(matching: "nonexistent-djmax-r5-test.exe").isEmpty)
    }

    @Test("Resetting B₀ preserves the confirmed line, including legacy layouts, without promoting key-only presets")
    func testBaselineResetKeepsLine() throws {
        for confirmed in [true, false, nil] as [Bool?] {
            for previous in [2.037, nil] as [Double?] {
                var layout = GearLayoutConfig(
                    judgmentLineY: 0.702, calibratedCaptureZeroBiasMs: previous,
                    isConfigured: true, isJudgmentLineConfirmed: confirmed
                )
                let expected = confirmed ?? (previous != nil)
                layout.clearCalibrationPreservingJudgmentLine()
                let persisted = try JSONDecoder().decode(GearLayoutConfig.self, from: JSONEncoder().encode(layout))
                #expect(persisted.hasConfirmedJudgmentLine == expected)
                #expect(persisted.judgmentLineY == 0.702)
                #expect(persisted.calibratedCaptureZeroBiasMs == nil)
            }
        }
    }

    @Test("A partial capture needs three real votes, and a bright guide must not win above a dim bar")
    func testPartialCaptureAndBrightGuide() throws {
        func frame(guide: UInt32?, bar: UInt32?, track: UInt32 = 8) -> CGImage {
            let width = 1280, height = 752
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            )!
            let pixels = context.data!.assumingMemoryBound(to: UInt32.self)
            for y in 0..<height {
                var shade: UInt32 = y < 528 ? track : 32
                if let guide, abs(y - 467) <= 3 { shade = guide }
                if let bar, abs(y - 528) <= 3 { shade = bar }
                for x in 0..<width {
                    let value: UInt32 = (467..<813).contains(x) ? shade : 90
                    pixels[y * width + x] = 0xff000000 + value * 0x010101
                }
            }
            return context.makeImage()!
        }
        let clean = frame(guide: nil, bar: 110)
        let blank = frame(guide: nil, bar: nil)
        for frames in [[clean], [clean, clean], [clean, clean, blank]] {
            let result = try #require(LiveSyncCalibrator.autoDetectConsensusGearGeometry(from: frames))
            #expect(result.judgmentLineY == nil)
            #expect(result.judgmentLineAgreedFrames < 3)
        }
        let three = try #require(LiveSyncCalibrator.autoDetectConsensusGearGeometry(from: [clean, clean, clean]))
        let height = try #require(three.judgmentLineY)
        #expect(abs(height - 0.702) < 0.005)
        let cases: [(UInt32, UInt32?, UInt32)] = [
            (156, nil, 8), (156, 80, 8), (200, 110, 8), (156, 110, 28), (156, 110, 32)
        ]
        for (guide, bar, track) in cases {
            let image = frame(guide: guide, bar: bar, track: track)
            let result = try #require(LiveSyncCalibrator.autoDetectConsensusGearGeometry(from: Array(repeating: image, count: 5)))
            #expect(result.agreedFrames == 5)
            #expect(result.judgmentLineY == nil)
        }
    }

    @Test("A long capture gap requires ongoing input, not a first key after a pause")
    func testActiveInputAcrossCaptureStall() {
        var keys = LiveSyncCalibrator.ActiveKeyRun()
        keys.record(1.0)
        #expect(!keys.spansStall(from: 1, to: 4.5))
        keys.record(4.4)
        #expect(!keys.spansStall(from: 1, to: 4.5))
        keys.record(4.6)
        #expect(!keys.spansStall(from: 4.5, to: 4.9))
        #expect(keys.spansStall(from: 4.5, to: 5.0))
        for i in 1...14 { keys.record(4.6 + Double(i) * 0.25) }
        #expect(keys.spansStall(from: 4.5, to: 8.0))
        #expect(!keys.spansStall(from: 4.5, to: 9.0))
    }

    @Test("Capture issues gate both baseline writes and auto-center samples, but isolated stalls remain eligible")
    func testCaptureQualityGatesBothSteps() throws {
        var notes: [NoteArrivalEvent] = [], keys: [LaneKeyPressEvent] = [], centered: [LaneKeyPressEvent] = []
        var labels: [GameJudgmentLabelEvent] = []
        for i in 0..<200 {
            let lane = i % 4, time = 1 + Double(i) * 0.4
            let error = (i < 100 ? -42.0 : 42.0) + Double(i % 11 - 5)
            let press = time + (error - 35.0) / 1000
            let normal = time + (Double(i % 9 - 4) - 35.0) / 1000
            notes.append(.init(lane: lane, arrivalTimeSec: time, scrollSpeedPxPerSec: 4800, observations: 9, fitResidualPx: 0.2))
            for down in [true, false] {
                let delay = down ? 0.0 : 0.04
                keys.append(.init(lane: lane, timestampSec: press + delay, isDown: down, keyCode: UInt16(lane)))
                centered.append(.init(lane: lane, timestampSec: normal + delay, isDown: down, keyCode: UInt16(lane)))
            }
            if abs(error) > 125.0 / 3.0 && i % 2 == 0 {
                labels.append(.init(timestampSec: press + 0.03, isFast: i < 100))
            }
        }
        let cases: [(Double?, Double, Int, SyncCaptureQualityIssue?)] = [
            (120, 9, 0, nil), (120, 9, 1, nil), (120, 9, 2, .repeatedStalls),
            (105, 40, 0, .sustainedGaps), (40, 25, 0, .lowFPS), (60, 17, 0, .highSpeed),
            (nil, 9, 0, .insufficientSamples)
        ]
        for (fps, p99, stalls, expected) in cases {
            let stats = SyncCaptureGapStats(
                activePlayFrameIntervals: fps == nil ? 12 : 6000, activePlayAverageFPS: fps,
                activePlayMaxFrameGapMs: max(10, p99), activePlayP99FrameGapMs: p99,
                activePlayLongGapCount: p99 >= 25 ? 220 : 0,
                activePlaySevereStallCount: stalls, activePlayMaxSevereStallMs: stalls == 0 ? 0 : 3500
            )
            let baseline = SyncEstimator.analyze(
                arrivals: notes, keyEvents: keys, gameLabels: labels, mode: .calibrateBaseline,
                currentInGameTiming: 20, expectedLaneCount: 4, captureAverageFPS: 32, captureGapStats: stats
            )
            let round = SyncEstimator.analyze(
                arrivals: notes, keyEvents: centered, mode: .autoCenter, currentInGameTiming: 20,
                fallbackZeroBiasAtTimingZeroMs: 15, expectedLaneCount: 4, captureAverageFPS: 32,
                captureGapStats: stats, baselineCIHalfWidthMs: 2.125
            )
            #expect(baseline.captureAverageFPS == fps)
            #expect(baseline.sessionAverageFPS == 32)
            #expect(baseline.captureQualityIssue == expected)
            #expect(round.captureQualityIssue == expected)
            #expect(baseline.isBaselineCalibrationReliable == (expected == nil))
            #expect(round.isEligibleForAutoCenter == (expected == nil))
            #expect(!baseline.isEligibleForAutoCenter)
            if let expected {
                #expect(baseline.diagnosisText.contains(expected.explanation))
                #expect(round.diagnosisText.contains(expected.explanation))
                #expect(!round.diagnosisText.contains("확정 저장"))
            }
        }
    }

    @Test("Wine executables must lie under the engine root, not a sibling with the same prefix")
    func testWinePathBoundary() {
        func matches(_ path: String) -> Bool {
            path.withCString { buffer in
                BottleManager.pathBufferHasPrefixAndWine(buffer, length: path.utf8.count, prefixBytes: Array("/tmp/engines".utf8))
            }
        }
        #expect(matches("/tmp/Engines/bin/Wine64"))
        #expect(matches("/tmp/Engines/wine"))
        #expect(!matches("/tmp/Engines-backup/bin/wine64"))
        #expect(!matches("/tmp/EnginesWine"))
        #expect(!matches("/tmp/Engines/"))
    }

    @Test("Helper scans retry incomplete reads, refresh negative results, and detect reused isolated PIDs")
    func testHelperCacheRefresh() {
        var cache = BottleManager.SteamHelperInspectionCache()
        let live: [pid_t] = [101, 102, 103]
        cache.recordNonWine(103)
        cache.recordIsolation(102, startedAt: 42)
        let first = cache.inspectionCandidates(live: live) { _ in 42 }
        #expect(first == [101]) // 101 had an incomplete lookup.
        let reused = cache.inspectionCandidates(live: live) { _ in 43 }
        #expect(reused == [101, 102])
        for _ in 0..<4 { _ = cache.inspectionCandidates(live: live) { _ in 43 } }
        #expect(cache.inspectionCandidates(live: live) { _ in 43 } == live)
        cache.recordIsolation(102, startedAt: 43)
        #expect(cache.inspectionCandidates(live: live) { _ in nil } == live)
        #expect(BottleManager.processStartTime(for: getpid()) != nil)
    }

    @Test("Steam scans preserve PID order, refresh all four groups, and forget departed processes")
    func testSteamScanCandidates() {
        var cache = BottleManager.SteamHelperInspectionCache()
        let known: [pid_t] = [204, 201, 202, 203]
        for pid in known { cache.recordNonWine(pid) }
        cache.recordIsolation(205, startedAt: 42)
        for index in 0..<8 {
            let live = [206] + known + [205, 207]
            var checked: [pid_t] = []
            let candidates = cache.inspectionCandidates(live: live) { pid in
                checked.append(pid)
                return 42
            }
            #expect(checked == [205])
            #expect(candidates == [206, known[index % 4], 207])
            cache.recordNonWine(known[index % 4])
        }
        _ = cache.inspectionCandidates(live: []) { _ in nil }
        let returned = cache.inspectionCandidates(live: known + [205]) { _ in 42 }
        #expect(returned == known + [205])
    }

    @Test("Wine scans read only argv[0] while Steam silent-mode checks keep all launch arguments")
    func testWineProcessArguments() throws {
        let executable = "/Users/test/Engines/bin/wine64"
        let argv0 = "C:\\Program Files\\Steam\\steam.exe"
        let data = executable + "\0\0\0" + argv0 + "\0-silent\0steamwebhelper.exe\0IGNORED=1\0"
        let bytes = withUnsafeBytes(of: Int32(3)) { Array($0) } + Array(data.utf8)
        let short = try #require(BottleManager.parseProcessInfo(bytes, size: bytes.count, executableOnly: true))
        let full = try #require(BottleManager.parseProcessInfo(bytes, size: bytes.count, executableOnly: false))
        #expect(short.execPath == executable && full.execPath == executable)
        #expect(short.argv0 == argv0 && full.argv0 == argv0)
        #expect(short.fullCommandLine.isEmpty)
        #expect(full.fullCommandLine == argv0 + " -silent steamwebhelper.exe")
        // A shorter read reuses the same allocation. Ignore the preceding process's tail.
        let shortSize = 4 + executable.utf8.count + 3 + argv0.utf8.count + 1
        let shortened = try #require(BottleManager.parseProcessInfo(bytes, size: shortSize, executableOnly: false))
        #expect(shortened.fullCommandLine == argv0)
        for size in [0, 4, 4 + executable.utf8.count, bytes.count + 1] {
            #expect(BottleManager.parseProcessInfo(bytes, size: size, executableOnly: true) == nil)
        }
    }

    @Test("Process exit waits for an in-flight Steam check before allowing priority restoration")
    func testExitDrainsPeriodicTick() async throws {
        final class Trace: @unchecked Sendable {
            let input = Pipe()
            let lock = NSLock()
            var closed = false
            var events: [String] = []
            func close() {
                lock.withLock {
                    if closed { return }
                    closed = true
                    input.fileHandleForWriting.closeFile()
                }
            }
            func record(_ name: String) { lock.withLock { events.append(name) } }
        }
        let trace = Trace()
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/cat")
        child.standardInput = trace.input
        child.standardOutput = FileHandle.nullDevice
        try child.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { trace.close() }
        await BottleManager.waitForProcessExit(pid: child.processIdentifier, periodicIntervalSeconds: 0.03) {
            trace.record("start")
            trace.close()
            Thread.sleep(forTimeInterval: 0.12)
            trace.record("end")
        }
        trace.record("restore")
        let events = trace.lock.withLock { trace.events }
        #expect(events == ["start", "end", "restore"])
    }

    private func judgmentBarFrame(bar: UInt32, deck: UInt32, guide: UInt32?, gap: UInt32) -> CGImage {
        let w = 1280, h = 752
        let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        )!
        let pixels = ctx.data!.assumingMemoryBound(to: UInt32.self)
        pixels.update(repeating: 0xff5a5a5a, count: w * h)
        for y in 0..<h {
            var shade: UInt32 = y < 474 ? 8 : (y < 528 ? gap : deck)
            if abs(y - 528) <= 3 { shade = bar }
            if let guide, abs(y - 467) <= 3 { shade = guide }
            pixels.advanced(by: y * w + 467).update(repeating: 0xff000000 + shade * 0x010101, count: 813 - 467)
        }
        return ctx.makeImage()!
    }

    @Test("A dim bar stays separate from the key deck at the previous 35/36 luminance boundary")
    func testJudgmentBarDeckBoundary() throws {
        for deck: UInt32 in [35, 36] {
            let clean = judgmentBarFrame(bar: 50, deck: deck, guide: nil, gap: 26)
            let bounds = try #require(LiveSyncCalibrator.autoDetectGearHorizontalBounds(from: clean))
            let geometry = try #require(LiveSyncCalibrator.autoDetectGearGeometry(from: clean))
            #expect(geometry.left == bounds.left && geometry.right == bounds.right)
            let y = try #require(geometry.judgmentLineY)
            #expect(abs(y * 752 - 528) <= 1)
            let overlay = judgmentBarFrame(bar: 50, deck: deck, guide: 160, gap: 26)
            let result = try #require(LiveSyncCalibrator.autoDetectGearGeometry(from: overlay))
            #expect(result.judgmentLineY == nil)
        }
    }

    @Test("Dim judgment bars over varying BGA gaps and deck shades block upper key-guide false locks")
    func testDimJudgmentBarBlocksGuideFalseLock() throws {
        for bar: UInt32 in [48, 50, 53, 54, 60, 80, 110] {
            // Cover all 42 pairs meeting the detector's minimum contrast of 10.
            for deck: UInt32 in [32, 35, 36, 38, 40, 42, 45] where bar >= deck + 10 {
                var cleanFrames: [CGImage] = []
                var guideFrames: [CGImage] = []
                for i in 0..<5 {
                    let guide = UInt32(150 + i * 5)
                    let gap = UInt32(22 + i * 2)
                    cleanFrames.append(judgmentBarFrame(bar: bar, deck: deck, guide: nil, gap: gap))
                    guideFrames.append(judgmentBarFrame(bar: bar, deck: deck, guide: guide, gap: gap))
                }
                let clean = try #require(LiveSyncCalibrator.autoDetectConsensusGearGeometry(from: cleanFrames))
                #expect(clean.agreedFrames == 5)
                #expect(clean.judgmentLineAgreedFrames == 5)
                let y = try #require(clean.judgmentLineY)
                #expect(abs(y * 752 - 528) <= 1, "bar \(bar), deck \(deck)")
                let overlay = try #require(LiveSyncCalibrator.autoDetectConsensusGearGeometry(from: guideFrames))
                #expect(overlay.agreedFrames == 5)
                #expect(overlay.judgmentLineY == nil, "bar \(bar), deck \(deck)")
            }
        }
    }

    @Test("A persistent low-contrast lower stripe can veto an upper guide but cannot set the judgment line")
    func testWeakLowerStripeOnlyVetoesRepeatedConflicts() throws {
        func detect(_ frames: [CGImage]) throws -> Double? {
            let result = try #require(LiveSyncCalibrator.autoDetectConsensusGearGeometry(from: frames))
            #expect(result.agreedFrames == 5)
            return result.judgmentLineY
        }
        for (bar, deck): (UInt32, UInt32) in [(50, 41), (50, 42), (48, 39), (48, 40), (47, 32)] {
            var clean: [CGImage] = []
            var guided: [CGImage] = []
            var upperOnly: [CGImage] = []
            for i in 0..<5 {
                let gap = UInt32(22 + 2 * i)
                let guide = UInt32(150 + 5 * i)
                clean.append(judgmentBarFrame(bar: bar, deck: deck, guide: nil, gap: gap))
                guided.append(judgmentBarFrame(bar: bar, deck: deck, guide: guide, gap: gap))
                upperOnly.append(judgmentBarFrame(bar: deck, deck: deck, guide: guide, gap: gap))
            }
            #expect(try detect(clean) == nil)
            #expect(try detect(guided) == nil)
            #expect(try detect(Array(guided.prefix(3) + upperOnly.suffix(2))) == nil)
            // A legitimate upper bar must survive a short, lower flash or a flat key deck.
            for frames in [upperOnly, Array(guided.prefix(2) + upperOnly.suffix(3))] {
                let y = try #require(try detect(frames))
                #expect(abs(y * 752 - 467) <= 1)
            }
        }
    }
}
