import Foundation

public struct AudioDeviceRestoreEntry: Codable, Sendable, Equatable {
    public var deviceID: UInt32
    /// Persistent CoreAudio hardware UID (`kAudioDevicePropertyDeviceUID`) so recovery never touches
    /// a recycled numeric `AudioDeviceID` belonging to a different audio device after unplug/reboot.
    public var deviceUID: String?
    public var previousSampleRateHz: Double?
    public var previousBufferFrames: UInt32?

    public init(
        deviceID: UInt32,
        deviceUID: String? = nil,
        previousSampleRateHz: Double? = nil,
        previousBufferFrames: UInt32? = nil
    ) {
        self.deviceID = deviceID
        self.deviceUID = deviceUID
        self.previousSampleRateHz = previousSampleRateHz
        self.previousBufferFrames = previousBufferFrames
    }
}

public struct SystemRestoreJournal: Codable, Sendable {
    public var timestamp: Date
    public var previousAudioDeviceID: UInt32?
    public var previousSampleRateHz: Double?
    public var previousBufferFrames: UInt32?
    public var audioDevices: [AudioDeviceRestoreEntry]?
    public var previousInputSourceID: String?
    public var previousPressAndHold: Bool?
    public var hadExplicitPressAndHoldValue: Bool
    public var modifiedPressAndHold: Bool?
    public var enabledFocusShortcut: Bool?

    public init(
        timestamp: Date = Date(),
        previousAudioDeviceID: UInt32? = nil,
        previousSampleRateHz: Double? = nil,
        previousBufferFrames: UInt32? = nil,
        audioDevices: [AudioDeviceRestoreEntry]? = nil,
        previousInputSourceID: String? = nil,
        previousPressAndHold: Bool? = nil,
        hadExplicitPressAndHoldValue: Bool = false,
        modifiedPressAndHold: Bool? = nil,
        enabledFocusShortcut: Bool? = nil
    ) {
        self.timestamp = timestamp
        self.previousAudioDeviceID = previousAudioDeviceID
        self.previousSampleRateHz = previousSampleRateHz
        self.previousBufferFrames = previousBufferFrames
        self.audioDevices = audioDevices
        self.previousInputSourceID = previousInputSourceID
        self.previousPressAndHold = previousPressAndHold
        self.hadExplicitPressAndHoldValue = hadExplicitPressAndHoldValue
        self.modifiedPressAndHold = modifiedPressAndHold
        self.enabledFocusShortcut = enabledFocusShortcut
    }
}

/// Persists pre-game macOS settings to disk before applying rhythm-game optimizations.
/// Even if the game or launcher crashes or is force-quit, calling `recoverIfNeeded()` on next launch
/// (or on process termination) restores the user's Korean/English IME, PressAndHold, and per-device sample rates 100%.
public struct WatchdogGuard {
    private static let journalLock = NSLock()

    public static func applySessionOptimizations(config: LauncherConfig, journalURL: URL = LauncherPaths.restoreJournalURL) -> [String] {
        journalLock.lock()
        defer { journalLock.unlock() }

        var logs: [String] = []
        // First recover any stale session left behind by an abnormal exit
        let recovered = recoverIfNeededUnlocked(journalURL: journalURL)
        logs.append(contentsOf: recovered)

        // 1. Snapshot all original macOS settings BEFORE making any mutation (write-ahead journal).
        let activeAudioDeviceID = try? AudioOptimizer.defaultOutputDeviceID()
        let activeAudioDeviceUID = activeAudioDeviceID.flatMap { AudioOptimizer.deviceUID(for: $0) }
        let preSampleRateHz: Double? = (config.lockSampleRate48k && activeAudioDeviceID != nil)
            ? (try? AudioOptimizer.nominalSampleRate(for: activeAudioDeviceID!))
            : nil
        let preBufferFrames: UInt32? = activeAudioDeviceID.flatMap { try? AudioOptimizer.ioBufferFrameSize(for: $0) }
        let prePressAndHold: Bool? = config.lockASCIIInputSource ? InputOptimizer.currentPressAndHoldEnabled() : nil
        let preInputSourceID: String? = config.lockASCIIInputSource ? InputOptimizer.currentInputSourceID() : nil
        let willAttemptFocus = config.autoFocusModeWithShortcuts && InputOptimizer.focusShortcutAvailability().hasOn

        let preDeviceEntry: AudioDeviceRestoreEntry? = activeAudioDeviceID.flatMap { devID in
            (preSampleRateHz != nil || preBufferFrames != nil)
                ? AudioDeviceRestoreEntry(deviceID: devID, deviceUID: activeAudioDeviceUID, previousSampleRateHz: preSampleRateHz, previousBufferFrames: preBufferFrames)
                : nil
        }

        let willModifySomething = preDeviceEntry != nil || config.lockASCIIInputSource || willAttemptFocus
        if willModifySomething {
            let preJournal = SystemRestoreJournal(
                previousAudioDeviceID: activeAudioDeviceID,
                previousSampleRateHz: preSampleRateHz,
                previousBufferFrames: preBufferFrames,
                audioDevices: preDeviceEntry.map { [$0] },
                previousInputSourceID: preInputSourceID,
                previousPressAndHold: prePressAndHold,
                hadExplicitPressAndHoldValue: prePressAndHold != nil,
                modifiedPressAndHold: config.lockASCIIInputSource,
                enabledFocusShortcut: willAttemptFocus ? true : nil
            )
            do {
                try saveJournal(preJournal, to: journalURL)
            } catch {
                logs.append("[Watchdog 오류] 복구 저널 선저장에 실패하여 안전을 위해 시스템 설정 변경을 중단했습니다: \(error.localizedDescription)")
                return logs
            }
        }

        var journal = SystemRestoreJournal()
        var modifiedAnything = false
        journal.previousAudioDeviceID = activeAudioDeviceID
        var deviceEntry = activeAudioDeviceID.map { AudioDeviceRestoreEntry(deviceID: $0, deviceUID: activeAudioDeviceUID) }

        if config.lockSampleRate48k {
            do {
                let prevHz = try AudioOptimizer.setNominalSampleRate(48_000.0, deviceID: activeAudioDeviceID)
                journal.previousSampleRateHz = prevHz
                deviceEntry?.previousSampleRateHz = prevHz
                modifiedAnything = true
                if abs(prevHz - 48_000.0) < 1.0 {
                    logs.append("[Audio] CoreAudio 출력 샘플레이트 이미 48,000 Hz 일치 (리샘플링 0ms)")
                } else {
                    logs.append("[Audio] CoreAudio 샘플레이트 \(Int(prevHz)) Hz -> 48,000 Hz 잠금 완료 (종료 시 자동 복원)")
                }
            } catch {
                logs.append("[Audio] 샘플레이트 48kHz 전환 건너뜀: \(error.localizedDescription)")
            }
        }

        do {
            let targetFrames = config.latencyPreset.audioPeriodFrames
            let prevFrames = try AudioOptimizer.setIOBufferFrameSize(targetFrames, deviceID: activeAudioDeviceID)
            journal.previousBufferFrames = prevFrames
            deviceEntry?.previousBufferFrames = prevFrames
            modifiedAnything = true
            logs.append("[ASIO/CoreAudio] 하드웨어 오디오 버퍼 크기 \(prevFrames) -> \(targetFrames) Samples 설정 완료")
        } catch {
            logs.append("[ASIO/CoreAudio] 오디오 버퍼 크기 설정 건너뜀: \(error.localizedDescription)")
        }

        if let entry = deviceEntry, entry.previousSampleRateHz != nil || entry.previousBufferFrames != nil {
            journal.audioDevices = [entry]
        }

        journal.modifiedPressAndHold = false
        if config.lockASCIIInputSource {
            let prevPress = InputOptimizer.disablePressAndHold()
            journal.previousPressAndHold = prevPress
            journal.hadExplicitPressAndHoldValue = (prevPress != nil)
            journal.modifiedPressAndHold = true
            modifiedAnything = true
            logs.append("[Input] macOS 키 길게 누르기 지연(ApplePressAndHold) 비활성화 완료")

            do {
                let prevSource = try InputOptimizer.lockToASCIIInputSource()
                journal.previousInputSourceID = prevSource
                logs.append("[Input] 키보드 입력기 영문(ABC) 고정 완료 (이전: \(prevSource ?? "unknown"))")
            } catch {
                logs.append("[Input] 영문 입력기 전환 경고: \(error.localizedDescription)")
            }
        }

        if config.autoFocusModeWithShortcuts {
            let result = InputOptimizer.runFocusShortcut(enable: true)
            logs.append(result.log)
            if result.ran {
                journal.enabledFocusShortcut = true
                modifiedAnything = true
            }
        }

        if modifiedAnything {
            do {
                try saveJournal(journal, to: journalURL)
            } catch {
                logs.append("[Watchdog 경고] 최종 복구 저널 갱신 실패 (선저장된 원본 저널 유지): \(error.localizedDescription)")
            }
        } else if willModifySomething {
            try? FileManager.default.removeItem(at: journalURL)
        }
        return logs
    }

    /// Records the pre-modification sample rate & buffer of an audio device hot-plugged mid-session
    /// (e.g. plugging in wired earphones or a USB DAC) and applies 48kHz lock so exit recovery restores every device touched.
    @discardableResult
    public static func recordAndOptimizeHotPluggedAudioDevice(
        config: LauncherConfig,
        journalURL: URL = LauncherPaths.restoreJournalURL
    ) -> [String] {
        journalLock.lock()
        defer { journalLock.unlock() }

        guard let deviceID = try? AudioOptimizer.defaultOutputDeviceID() else { return [] }
        let deviceUID = AudioOptimizer.deviceUID(for: deviceID)
        guard FileManager.default.fileExists(atPath: journalURL.path),
              let data = try? Data(contentsOf: journalURL),
              var journal = try? JSONDecoder().decode(SystemRestoreJournal.self, from: data) else {
            return []
        }

        var devices = journal.audioDevices ?? []
        if devices.isEmpty, let initialID = journal.previousAudioDeviceID {
            devices.append(AudioDeviceRestoreEntry(
                deviceID: initialID,
                deviceUID: nil,
                previousSampleRateHz: journal.previousSampleRateHz,
                previousBufferFrames: journal.previousBufferFrames
            ))
        }
        // If this device was already recorded earlier in the same session (e.g. unplugged and re-plugged USB DAC),
        // preserve any existing ORIGINAL pre-session restore values untouched, while backfilling any `nil` field
        // whose initial setter failed (write-ahead!) before re-applying 48kHz & low-latency buffer!
        if let existingIdx = devices.firstIndex(where: {
            if let uid = deviceUID, let existingUID = $0.deviceUID {
                return existingUID == uid
            }
            return $0.deviceID == deviceID
        }) {
            var reLogs: [String] = []
            var existingEntry = devices[existingIdx]
            let needsHzRecord = config.lockSampleRate48k && existingEntry.previousSampleRateHz == nil
            let needsFramesRecord = existingEntry.previousBufferFrames == nil
            let preHz: Double? = needsHzRecord ? (try? AudioOptimizer.nominalSampleRate(for: deviceID)) : nil
            let preFrames: UInt32? = needsFramesRecord ? (try? AudioOptimizer.ioBufferFrameSize(for: deviceID)) : nil

            // Write-ahead backfill BEFORE mutating any previously-failed field so crash/exit recovery restores it!
            if (needsHzRecord && preHz != nil) || (needsFramesRecord && preFrames != nil) || existingEntry.deviceID != deviceID {
                var preEntry = existingEntry
                preEntry.deviceID = deviceID
                if needsHzRecord, let preHz { preEntry.previousSampleRateHz = preHz }
                if needsFramesRecord, let preFrames { preEntry.previousBufferFrames = preFrames }
                var preDevices = devices
                preDevices[existingIdx] = preEntry
                journal.audioDevices = preDevices
                do {
                    try saveJournal(journal, to: journalURL)
                } catch {
                    reLogs.append("[Watchdog 오류] 재연결 장치 복구 저널 저장 실패로 오디오 변경 중단: \(error.localizedDescription)")
                    return reLogs
                }
            }

            existingEntry.deviceID = deviceID
            if config.lockSampleRate48k {
                if let prevHz = try? AudioOptimizer.setNominalSampleRate(48_000.0, deviceID: deviceID) {
                    if existingEntry.previousSampleRateHz == nil {
                        existingEntry.previousSampleRateHz = prevHz
                    }
                    if abs(prevHz - 48_000.0) >= 1.0 {
                        reLogs.append("[Audio 재연결] 기존 장치 샘플레이트 \(Int(prevHz)) Hz -> 48,000 Hz 재적용 (원복 기준 유지)")
                    }
                }
            }
            let targetFrames = config.latencyPreset.audioPeriodFrames
            if let prevFrames = try? AudioOptimizer.setIOBufferFrameSize(targetFrames, deviceID: deviceID) {
                if existingEntry.previousBufferFrames == nil {
                    existingEntry.previousBufferFrames = prevFrames
                }
            }
            devices[existingIdx] = existingEntry
            journal.audioDevices = devices
            try? saveJournal(journal, to: journalURL)
            return reLogs
        }

        var logs: [String] = []
        let preHz: Double? = config.lockSampleRate48k ? (try? AudioOptimizer.nominalSampleRate(for: deviceID)) : nil
        let preFrames: UInt32? = try? AudioOptimizer.ioBufferFrameSize(for: deviceID)
        guard preHz != nil || preFrames != nil else { return logs }

        // Write-ahead journal update BEFORE touching the hot-plugged audio device
        var preDevices = devices
        preDevices.append(AudioDeviceRestoreEntry(deviceID: deviceID, deviceUID: deviceUID, previousSampleRateHz: preHz, previousBufferFrames: preFrames))
        journal.audioDevices = preDevices
        do {
            try saveJournal(journal, to: journalURL)
        } catch {
            logs.append("[Watchdog 오류] 핫플러그 장치 복구 저널 저장 실패로 오디오 변경 중단: \(error.localizedDescription)")
            return logs
        }

        var entry = AudioDeviceRestoreEntry(deviceID: deviceID, deviceUID: deviceUID)
        if config.lockSampleRate48k,
           let prevHz = try? AudioOptimizer.setNominalSampleRate(48_000.0, deviceID: deviceID) {
            entry.previousSampleRateHz = prevHz
            if abs(prevHz - 48_000.0) >= 1.0 {
                logs.append("[Audio 핫플러그] 새 출력 장치 샘플레이트 \(Int(prevHz)) Hz -> 48,000 Hz 잠금 (종료 시 개별 복원)")
            }
        }
        let targetFrames = config.latencyPreset.audioPeriodFrames
        if let prevFrames = try? AudioOptimizer.setIOBufferFrameSize(targetFrames, deviceID: deviceID) {
            entry.previousBufferFrames = prevFrames
        }
        if entry.previousSampleRateHz != nil || entry.previousBufferFrames != nil {
            devices.append(entry)
            journal.audioDevices = devices
            try? saveJournal(journal, to: journalURL)
        }
        return logs
    }

    @discardableResult
    public static func recoverIfNeeded(journalURL: URL = LauncherPaths.restoreJournalURL) -> [String] {
        journalLock.lock()
        defer { journalLock.unlock() }
        return recoverIfNeededUnlocked(journalURL: journalURL)
    }

    private static func recoverIfNeededUnlocked(journalURL: URL) -> [String] {
        guard FileManager.default.fileExists(atPath: journalURL.path),
              let data = try? Data(contentsOf: journalURL),
              let journal = try? JSONDecoder().decode(SystemRestoreJournal.self, from: data) else {
            return []
        }

        var logs: [String] = []
        var remainingAudioDevices: [AudioDeviceRestoreEntry] = []
        var remainingLegacySampleRateHz: Double?
        var remainingLegacyBufferFrames: UInt32?
        var remainingInputSourceID: String?
        var remainingFocusShortcut: Bool?

        if let devices = journal.audioDevices, !devices.isEmpty {
            for entry in devices {
                // Resolve by persistent hardware UID when available so we never touch a recycled AudioDeviceID
                // belonging to another device, and cleanly retire entries for disconnected/unplugged hardware.
                let resolvedDeviceID: UInt32? = {
                    if let uid = entry.deviceUID {
                        return AudioOptimizer.deviceID(forUID: uid)
                    }
                    return AudioOptimizer.isDeviceConnected(entry.deviceID) ? entry.deviceID : nil
                }()
                guard let targetDeviceID = resolvedDeviceID else {
                    let label = entry.deviceUID ?? String(entry.deviceID)
                    logs.append("[Watchdog] 분리된 CoreAudio 장치(\(label))는 복구 대상에서 정리했습니다.")
                    continue
                }
                var failedHz: Double?
                var failedFrames: UInt32?
                if let prevHz = entry.previousSampleRateHz {
                    if (try? AudioOptimizer.setNominalSampleRate(prevHz, deviceID: targetDeviceID)) != nil {
                        logs.append("[Watchdog] CoreAudio 장치(\(targetDeviceID)) 샘플레이트 원상복구 완료 (\(Int(prevHz)) Hz)")
                    } else {
                        failedHz = prevHz
                        logs.append("[Watchdog 경고] CoreAudio 장치(\(targetDeviceID)) 샘플레이트 원상복구 실패 (\(Int(prevHz)) Hz)")
                    }
                }
                if let prevFrames = entry.previousBufferFrames {
                    if (try? AudioOptimizer.setIOBufferFrameSize(prevFrames, deviceID: targetDeviceID)) != nil {
                        logs.append("[Watchdog] CoreAudio 장치(\(targetDeviceID)) 버퍼 크기 원상복구 완료 (\(prevFrames) Samples)")
                    } else {
                        failedFrames = prevFrames
                        logs.append("[Watchdog 경고] CoreAudio 장치(\(targetDeviceID)) 버퍼 크기 원상복구 실패 (\(prevFrames) Samples)")
                    }
                }
                if failedHz != nil || failedFrames != nil {
                    remainingAudioDevices.append(AudioDeviceRestoreEntry(
                        deviceID: targetDeviceID,
                        deviceUID: entry.deviceUID,
                        previousSampleRateHz: failedHz,
                        previousBufferFrames: failedFrames
                    ))
                }
            }
        } else {
            let legacyDeviceConnected: Bool = {
                guard let devID = journal.previousAudioDeviceID else { return true }
                return AudioOptimizer.isDeviceConnected(devID)
            }()
            if !legacyDeviceConnected {
                logs.append("[Watchdog] 분리된 이전 CoreAudio 장치(\(journal.previousAudioDeviceID ?? 0))는 복구 대상에서 정리했습니다.")
            } else {
                if let prevHz = journal.previousSampleRateHz {
                    if (try? AudioOptimizer.setNominalSampleRate(prevHz, deviceID: journal.previousAudioDeviceID)) != nil {
                        logs.append("[Watchdog] CoreAudio 샘플레이트 원상복구 완료 (\(Int(prevHz)) Hz)")
                    } else {
                        remainingLegacySampleRateHz = prevHz
                        logs.append("[Watchdog 경고] CoreAudio 샘플레이트 원상복구 실패 (\(Int(prevHz)) Hz)")
                    }
                }
                if let prevFrames = journal.previousBufferFrames {
                    if (try? AudioOptimizer.setIOBufferFrameSize(prevFrames, deviceID: journal.previousAudioDeviceID)) != nil {
                        logs.append("[Watchdog] CoreAudio 버퍼 크기 원상복구 완료 (\(prevFrames) Samples)")
                    } else {
                        remainingLegacyBufferFrames = prevFrames
                        logs.append("[Watchdog 경고] CoreAudio 버퍼 크기 원상복구 실패 (\(prevFrames) Samples)")
                    }
                }
            }
        }

        let shouldRestorePressAndHold = journal.modifiedPressAndHold
            ?? (journal.hadExplicitPressAndHoldValue || journal.previousInputSourceID != nil)
        if shouldRestorePressAndHold {
            if journal.hadExplicitPressAndHoldValue {
                InputOptimizer.restorePressAndHold(journal.previousPressAndHold)
            } else {
                InputOptimizer.restorePressAndHold(nil)
            }
            logs.append("[Watchdog] macOS 키 반복/PressAndHold 설정 원상복구 완료")
        }

        if let prevSource = journal.previousInputSourceID {
            do {
                let restored = try InputOptimizer.selectInputSource(byID: prevSource)
                if restored {
                    logs.append("[Watchdog] 키보드 입력 소스 원상복구 완료 (\(prevSource))")
                } else {
                    remainingInputSourceID = prevSource
                    logs.append("[Watchdog 경고] 키보드 입력 소스 원상복구 실패: 대상을 찾을 수 없음 (\(prevSource))")
                }
            } catch {
                remainingInputSourceID = prevSource
                logs.append("[Watchdog 경고] 키보드 입력 소스 원상복구 실패 (\(prevSource)): \(error.localizedDescription)")
            }
        }

        if journal.enabledFocusShortcut == true {
            let result = InputOptimizer.runFocusShortcut(enable: false)
            logs.append(result.log)
            if !result.ran {
                remainingFocusShortcut = true
            }
        }

        let hasRemainingFailures = !remainingAudioDevices.isEmpty
            || remainingLegacySampleRateHz != nil
            || remainingLegacyBufferFrames != nil
            || remainingInputSourceID != nil
            || remainingFocusShortcut == true

        if hasRemainingFailures {
            let remainingJournal = SystemRestoreJournal(
                timestamp: journal.timestamp,
                previousAudioDeviceID: (remainingLegacySampleRateHz != nil || remainingLegacyBufferFrames != nil) ? journal.previousAudioDeviceID : nil,
                previousSampleRateHz: remainingLegacySampleRateHz,
                previousBufferFrames: remainingLegacyBufferFrames,
                audioDevices: remainingAudioDevices.isEmpty ? nil : remainingAudioDevices,
                previousInputSourceID: remainingInputSourceID,
                previousPressAndHold: nil,
                hadExplicitPressAndHoldValue: false,
                modifiedPressAndHold: false,
                enabledFocusShortcut: remainingFocusShortcut
            )
            try? saveJournal(remainingJournal, to: journalURL)
        } else {
            try? FileManager.default.removeItem(at: journalURL)
        }
        return logs
    }

    public static func saveJournal(_ journal: SystemRestoreJournal, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(journal)
        try data.write(to: url, options: .atomic)
    }
}
