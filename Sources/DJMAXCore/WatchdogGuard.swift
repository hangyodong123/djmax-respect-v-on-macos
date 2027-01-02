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
/// retries any pending changes without replacing their original values.
public struct WatchdogGuard {
    private static let journalLock = NSLock()

    // GUI session work is ordered, including queued device notifications and
    // recovery on quit. Keep Carbon TIS calls on the main thread.
    private static let worker = DispatchQueue(label: "DJMAX.session", qos: .userInitiated)
    package static func queued<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            worker.async { continuation.resume(returning: body()) }
        }
    }

    // Async CLI entry points can already be on the main queue even when
    // Foundation does not report the current thread as the main thread.
    private final class MainQueueMarker: @unchecked Sendable {
        let key = DispatchSpecificKey<Bool>()
        init() { DispatchQueue.main.setSpecific(key: key, value: true) }
    }
    private static let mainQueueMarker = MainQueueMarker()

    private static func input<T>(_ operation: () throws -> T) rethrows -> T {
        if Thread.isMainThread || DispatchQueue.getSpecific(key: mainQueueMarker.key) == true {
            return try operation()
        }
        return try DispatchQueue.main.sync(execute: operation)
    }

    package struct Pending: Sendable {
        package let data: Data
        package let detail: String
        package let keepAudio: Bool
    }

    package static func pending(at url: URL = LauncherPaths.restoreJournalURL) -> Pending? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let j = try? JSONDecoder().decode(SystemRestoreJournal.self, from: data) else {
            return Pending(data: data, detail: "읽을 수 없는 복구 기록 전체", keepAudio: false)
        }
        var names: [String] = []
        if j.previousInputSourceID != nil { names.append("입력기") }
        if j.enabledFocusShortcut == true { names.append("방해금지") }
        if j.modifiedPressAndHold == true { names.append("키 반복") }
        let audio = j.audioDevices?.isEmpty == false || j.previousBufferFrames != nil || j.previousSampleRateHz != nil
        let keep = audio && !names.isEmpty
        if audio && !keep { names.append("오디오") }
        return Pending(data: data, detail: names.isEmpty ? "남은 복구 기록" : names.joined(separator: ", "), keepAudio: keep)
    }

    /// Call under the session lease, after the user has reviewed the pending
    /// entries. Stale confirmations never modify a newer recovery record.
    @discardableResult
    package static func archivePending(_ item: Pending, at url: URL = LauncherPaths.restoreJournalURL) throws -> URL {
        journalLock.lock()
        defer { journalLock.unlock() }
        guard try Data(contentsOf: url) == item.data else { throw CocoaError(.fileWriteFileExists) }
        let backup = url.deletingLastPathComponent().appendingPathComponent("restore-backup-\(UUID().uuidString).json")
        try item.data.write(to: backup, options: .withoutOverwriting)
        if item.keepAudio {
            var j = try JSONDecoder().decode(SystemRestoreJournal.self, from: item.data)
            j.previousInputSourceID = nil
            j.previousPressAndHold = nil
            j.hadExplicitPressAndHoldValue = false
            j.modifiedPressAndHold = false
            j.enabledFocusShortcut = nil
            try saveJournal(j, to: url)
        } else {
            try FileManager.default.removeItem(at: url)
        }
        return backup
    }

    public static func applySessionOptimizations(config: LauncherConfig, journalURL: URL = LauncherPaths.restoreJournalURL) -> [String] {
        beginSession(config: config, journalURL: journalURL).logs
    }

    package struct SessionResult: Sendable {
        package var logs: [String]
        package var active: Bool
        package var canRelockInput: Bool = false
        package var recordedOutput: UInt32?
    }

    package struct Recovery: Sendable {
        package enum State { case clean, restored, pending, unreadable }
        package var state: State
        package var logs: [String]
        package var complete: Bool { state == .clean || state == .restored }
    }

    package static func beginSession(config: LauncherConfig, journalURL: URL = LauncherPaths.restoreJournalURL) -> SessionResult {
        journalLock.lock()
        defer { journalLock.unlock() }
        let recovery = recoverIfNeededUnlocked(journalURL: journalURL)
        var logs = recovery.logs
        guard recovery.complete else {
            logs.append("[Watchdog 경고] 이전 복구 기록을 보존하기 위해 이번 실행의 시스템 설정 변경을 건너뜁니다.")
            return SessionResult(logs: logs, active: false)
        }

        // 1. Snapshot all original macOS settings BEFORE making any mutation (write-ahead journal).
        let activeAudioDeviceID = try? AudioOptimizer.defaultOutputDeviceID()
        let activeAudioDeviceUID = activeAudioDeviceID.flatMap { AudioOptimizer.deviceUID(for: $0) }
        let preSampleRateHz: Double? = (config.lockSampleRate48k && activeAudioDeviceID != nil)
            ? (try? AudioOptimizer.nominalSampleRate(for: activeAudioDeviceID!))
            : nil
        let preBufferFrames: UInt32? = activeAudioDeviceID.flatMap { try? AudioOptimizer.ioBufferFrameSize(for: $0) }
        let prePressAndHold: Bool? = config.lockASCIIInputSource ? InputOptimizer.currentPressAndHoldEnabled() : nil
        let preInputSourceID: String? = config.lockASCIIInputSource ? input { InputOptimizer.currentInputSourceID() } : nil
        let shortcuts = config.autoFocusModeWithShortcuts ? InputOptimizer.focusShortcutAvailability() : (hasOn: false, hasOff: false)
        let willAttemptFocus = InputOptimizer.canRunFocus(enable: true, availability: shortcuts)
        if config.autoFocusModeWithShortcuts && !willAttemptFocus {
            logs.append("[Focus] 방해금지 켜기·끄기 단축어를 모두 확인할 수 없어 자동 전환을 건너뜁니다.")
        }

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
                return SessionResult(logs: logs, active: false)
            }
        }

        var journal = SystemRestoreJournal()
        var modifiedAnything = false
        journal.previousAudioDeviceID = activeAudioDeviceID
        var deviceEntry = activeAudioDeviceID.map { AudioDeviceRestoreEntry(deviceID: $0, deviceUID: activeAudioDeviceUID) }

        // Preserve the originals even when HAL accepts the request but
        // readback times out, since the device may still finish the change.
        var rateReady = true
        if let preSampleRateHz, let preBufferFrames {
            journal.previousSampleRateHz = preSampleRateHz
            deviceEntry?.previousSampleRateHz = preSampleRateHz
            journal.previousBufferFrames = preBufferFrames
            deviceEntry?.previousBufferFrames = preBufferFrames
            modifiedAnything = true
            do {
                let prevHz = try AudioOptimizer.setNominalSampleRate(48_000.0, deviceID: activeAudioDeviceID)
                if abs(prevHz - 48_000.0) < 1.0 {
                    logs.append("[Audio] CoreAudio 출력 샘플레이트 이미 48,000 Hz 일치 (리샘플링 0ms)")
                } else {
                    logs.append("[Audio] CoreAudio 샘플레이트 \(Int(prevHz)) Hz -> 48,000 Hz 잠금 완료 (종료 시 자동 복원)")
                }
            } catch {
                rateReady = false
                logs.append("[Audio] 샘플레이트 48kHz 전환 건너뜀: \(error.localizedDescription)")
            }
        }

        if let preBufferFrames, let activeAudioDeviceID, rateReady {
            journal.previousBufferFrames = preBufferFrames
            deviceEntry?.previousBufferFrames = preBufferFrames
            modifiedAnything = true
            do {
                let targetFrames = config.latencyPreset.audioPeriodFrames
                _ = try AudioOptimizer.setIOBufferFrameSize(targetFrames, deviceID: activeAudioDeviceID)
                let actual = try AudioOptimizer.ioBufferFrameSize(for: activeAudioDeviceID)
                logs.append("[ASIO/CoreAudio] 하드웨어 버퍼 \(preBufferFrames) → \(actual) Samples (요청 \(targetFrames))")
            } catch {
                logs.append("[ASIO/CoreAudio] 오디오 버퍼 크기 설정 건너뜀: \(error.localizedDescription)")
            }
        } else if preBufferFrames == nil {
            logs.append("[Audio] 원본 버퍼를 확인할 수 없어 오디오 설정을 유지합니다.")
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

            if let preInputSourceID {
                journal.previousInputSourceID = preInputSourceID
                do {
                    let prevSource = try input { try InputOptimizer.lockToASCIIInputSource() }
                    logs.append("[Input] 키보드 입력기 영문(ABC) 고정 완료 (이전: \(prevSource ?? "unknown"))")
                } catch {
                    logs.append("[Input] 영문 입력기 전환 경고: \(error.localizedDescription)")
                }
            }
        }

        if willAttemptFocus {
            let result = InputOptimizer.runFocusShortcut(enable: true, availability: shortcuts)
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
        return SessionResult(logs: logs, active: modifiedAnything, canRelockInput: journal.previousInputSourceID != nil,
                             recordedOutput: rateReady && preBufferFrames != nil ? activeAudioDeviceID : nil)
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
        // A reconnect may reuse a UID with a new numeric ID. Fill missing originals once,
        // persist them before the rate change and never replace them with post-change readings.
        let original = devices
        let index = devices.firstIndex {
            if let uid = deviceUID, let saved = $0.deviceUID { return uid == saved }
            return $0.deviceID == deviceID
        }
        var entry = index.map { devices[$0] } ?? AudioDeviceRestoreEntry(deviceID: deviceID, deviceUID: deviceUID)
        entry.deviceID = deviceID
        entry.deviceUID = entry.deviceUID ?? deviceUID
        if entry.previousBufferFrames == nil {
            entry.previousBufferFrames = try? AudioOptimizer.ioBufferFrameSize(for: deviceID)
        }
        guard entry.previousBufferFrames != nil else { return ["[Audio] 장치의 원본 버퍼를 확인할 수 없어 변경을 건너뜁니다."] }
        if config.lockSampleRate48k, entry.previousSampleRateHz == nil {
            entry.previousSampleRateHz = try? AudioOptimizer.nominalSampleRate(for: deviceID)
        }
        if let index { devices[index] = entry } else { devices.append(entry) }
        if devices != original {
            journal.audioDevices = devices
            do { try saveJournal(journal, to: journalURL) }
            catch { return ["[Watchdog 오류] 핫플러그 장치 복구 저널 저장 실패로 오디오 변경 중단: \(error.localizedDescription)"] }
        }
        var logs: [String] = []
        do {
            if config.lockSampleRate48k, entry.previousSampleRateHz != nil {
                let prior = try AudioOptimizer.setNominalSampleRate(48_000, deviceID: deviceID)
                if abs(prior - 48_000) >= 1 { logs.append("[Audio 핫플러그] 48,000 Hz 전환 확인") }
            }
            try AudioOptimizer.setIOBufferFrameSize(config.latencyPreset.audioPeriodFrames, deviceID: deviceID)
        } catch {
            logs.append("[Audio 핫플러그] 오디오 변경 확인 실패. 원복 기록을 유지합니다.")
        }
        return logs
    }

    @discardableResult
    public static func recoverIfNeeded(journalURL: URL = LauncherPaths.restoreJournalURL) -> [String] {
        recoverSession(journalURL: journalURL).logs
    }

    package static func recoverSession(journalURL: URL = LauncherPaths.restoreJournalURL) -> Recovery {
        recoverSession(journalURL: journalURL, resolveDevice: AudioOptimizer.recoveryDeviceID)
    }

    static func recoverSession(journalURL: URL, resolveDevice: (UInt32, String?) throws -> UInt32?) -> Recovery {
        journalLock.lock()
        defer { journalLock.unlock() }
        return recoverIfNeededUnlocked(journalURL: journalURL, resolveDevice: resolveDevice)
    }

    private static func recoverIfNeededUnlocked(
        journalURL: URL, resolveDevice: (UInt32, String?) throws -> UInt32? = AudioOptimizer.recoveryDeviceID
    ) -> Recovery {
        guard FileManager.default.fileExists(atPath: journalURL.path) else { return Recovery(state: .clean, logs: []) }
        guard let data = try? Data(contentsOf: journalURL),
              let journal = try? JSONDecoder().decode(SystemRestoreJournal.self, from: data) else {
            return Recovery(state: .unreadable, logs: ["[Watchdog 오류] 복구 기록을 읽을 수 없어 원본을 보존했습니다."])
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
                let resolvedDeviceID: UInt32?
                do {
                    resolvedDeviceID = try resolveDevice(entry.deviceID, entry.deviceUID)
                } catch {
                    remainingAudioDevices.append(entry)
                    logs.append("[Watchdog 경고] 오디오 장치 조회 실패로 복구 기록을 유지합니다.")
                    continue
                }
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
                if failedHz == nil, let prevFrames = entry.previousBufferFrames {
                    if AudioOptimizer.restoreIOBuffer(prevFrames, deviceID: targetDeviceID) {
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
                        previousBufferFrames: failedHz == nil ? failedFrames : entry.previousBufferFrames
                    ))
                }
            }
        } else {
            let legacyDeviceConnected: Bool?
            do {
                legacyDeviceConnected = try journal.previousAudioDeviceID.map { try resolveDevice($0, nil) != nil } ?? true
            } catch {
                legacyDeviceConnected = nil
            }
            if legacyDeviceConnected == nil {
                remainingLegacySampleRateHz = journal.previousSampleRateHz
                remainingLegacyBufferFrames = journal.previousBufferFrames
                logs.append("[Watchdog 경고] 이전 오디오 장치 조회 실패로 복구 기록을 유지합니다.")
            } else if legacyDeviceConnected == false {
                logs.append("[Watchdog] 분리된 이전 CoreAudio 장치(\(journal.previousAudioDeviceID ?? 0))는 복구 대상에서 정리했습니다.")
            } else {
                if let prevHz = journal.previousSampleRateHz {
                    if (try? AudioOptimizer.setNominalSampleRate(prevHz, deviceID: journal.previousAudioDeviceID)) != nil {
                        logs.append("[Watchdog] CoreAudio 샘플레이트 원상복구 완료 (\(Int(prevHz)) Hz)")
                    } else {
                        remainingLegacySampleRateHz = prevHz
                        remainingLegacyBufferFrames = journal.previousBufferFrames
                        logs.append("[Watchdog 경고] CoreAudio 샘플레이트 원상복구 실패 (\(Int(prevHz)) Hz)")
                    }
                }
                if remainingLegacySampleRateHz == nil, let prevFrames = journal.previousBufferFrames {
                    if AudioOptimizer.restoreIOBuffer(prevFrames, deviceID: journal.previousAudioDeviceID) {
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
                let restored = try input { try InputOptimizer.selectInputSource(byID: prevSource) }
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
            do { try saveJournal(remainingJournal, to: journalURL) }
            catch { logs.append("[Watchdog 경고] 복구 기록 갱신 실패. 이전 원본을 유지합니다.") }
            return Recovery(state: .pending, logs: logs)
        }
        do { try FileManager.default.removeItem(at: journalURL) }
        catch {
            logs.append("[Watchdog 경고] 완료한 복구 기록을 삭제할 수 없습니다.")
            return Recovery(state: .pending, logs: logs)
        }
        return Recovery(state: .restored, logs: logs)
    }

    public static func saveJournal(_ journal: SystemRestoreJournal, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(journal)
        try data.write(to: url, options: .atomic)
    }
}
