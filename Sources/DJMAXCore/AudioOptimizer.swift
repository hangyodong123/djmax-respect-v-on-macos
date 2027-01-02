import Foundation
import CoreAudio
import AudioToolbox

public struct AudioDeviceTelemetry: Codable, Sendable, Equatable {
    public let deviceID: UInt32
    /// Persistent CoreAudio hardware UID (`kAudioDevicePropertyDeviceUID`) to distinguish identically named devices.
    public let deviceUID: String?
    public let deviceName: String
    public let transportType: String
    public let isBluetooth: Bool
    public let sampleRateHz: Double
    public let bufferFrameSize: UInt32
    public let minBufferFrameSize: UInt32
    public let maxBufferFrameSize: UInt32
    public let deviceLatencyFrames: UInt32
    public let streamLatencyFrames: UInt32
    public let safetyOffsetFrames: UInt32

    public init(
        deviceID: UInt32,
        deviceUID: String? = nil,
        deviceName: String,
        transportType: String,
        isBluetooth: Bool,
        sampleRateHz: Double,
        bufferFrameSize: UInt32,
        minBufferFrameSize: UInt32,
        maxBufferFrameSize: UInt32,
        deviceLatencyFrames: UInt32,
        streamLatencyFrames: UInt32,
        safetyOffsetFrames: UInt32
    ) {
        self.deviceID = deviceID
        self.deviceUID = deviceUID
        self.deviceName = deviceName
        self.transportType = transportType
        self.isBluetooth = isBluetooth
        self.sampleRateHz = sampleRateHz
        self.bufferFrameSize = bufferFrameSize
        self.minBufferFrameSize = minBufferFrameSize
        self.maxBufferFrameSize = maxBufferFrameSize
        self.deviceLatencyFrames = deviceLatencyFrames
        self.streamLatencyFrames = streamLatencyFrames
        self.safetyOffsetFrames = safetyOffsetFrames
    }

    var fixedLatencyFrames: Double {
        Double(deviceLatencyFrames) + Double(streamLatencyFrames) + Double(safetyOffsetFrames)
    }

    /// Total estimated hardware + CoreAudio output buffer latency in milliseconds.
    public var totalEstimatedLatencyMs: Double {
        guard sampleRateHz > 0 else { return 0 }
        let totalFrames = fixedLatencyFrames + Double(bufferFrameSize)
        return (totalFrames / sampleRateHz) * 1000.0
    }

    /// Portion of latency caused purely by I/O buffer size in milliseconds.
    public var ioBufferLatencyMs: Double {
        guard sampleRateHz > 0 else { return 0 }
        return (Double(bufferFrameSize) / sampleRateHz) * 1000.0
    }

    /// Whether sample rate matches DJMAX RESPECT V native 48kHz audio engine without resampling.
    public var isNative48kHz: Bool {
        abs(sampleRateHz - 48_000.0) < 1.0
    }
}

public enum AudioOptimizerError: LocalizedError {
    case noDefaultOutputDevice
    case deviceUnavailable
    case coreAudioStatus(OSStatus, String)

    public var errorDescription: String? {
        switch self {
        case .noDefaultOutputDevice:
            return "기본 macOS 오디오 출력 장치를 찾을 수 없습니다."
        case .deviceUnavailable:
            return "CoreAudio 장치 정보를 확인할 수 없습니다. 연결이 안정되면 다시 시도해 주세요."
        case .coreAudioStatus(let status, let context):
            return "CoreAudio 오류 (\(context)): OSStatus \(status)"
        }
    }
}

public struct AudioOptimizer {
    public static func probeDefaultOutputDevice() throws -> AudioDeviceTelemetry {
        let deviceID = try defaultOutputDeviceID()
        let uid = deviceUID(for: deviceID)
        let name = deviceName(for: deviceID) ?? "Unknown Output Device"
        let (transportLabel, isBT) = transportInfo(for: deviceID)
        let sampleRate = try nominalSampleRate(for: deviceID)
        let bufferFrames = try ioBufferFrameSize(for: deviceID)
        let (minBuf, maxBuf) = bufferFrameSizeRange(for: deviceID)
        let devLat = u32Property(
            deviceID: deviceID,
            selector: kAudioDevicePropertyLatency,
            scope: kAudioDevicePropertyScopeOutput
        ) ?? 0
        let safety = u32Property(
            deviceID: deviceID,
            selector: kAudioDevicePropertySafetyOffset,
            scope: kAudioDevicePropertyScopeOutput
        ) ?? 0
        let streamLat = firstOutputStreamLatency(for: deviceID) ?? 0
        // A device switch can occur between HAL reads. Never persist an
        // estimate for the old device with the new output's settings.
        guard try defaultOutputDeviceID() == deviceID else { throw AudioOptimizerError.deviceUnavailable }

        return AudioDeviceTelemetry(
            deviceID: deviceID,
            deviceUID: uid,
            deviceName: name,
            transportType: transportLabel,
            isBluetooth: isBT,
            sampleRateHz: sampleRate,
            bufferFrameSize: bufferFrames,
            minBufferFrameSize: minBuf,
            maxBufferFrameSize: maxBuf,
            deviceLatencyFrames: devLat,
            streamLatencyFrames: streamLat,
            safetyOffsetFrames: safety
        )
    }

    // HAL accepts writes before the device has finished switching. Wait off
    // the UI and rendering threads, with bounded readback if notifications fail.
    static func settled(check: () -> Bool, wait: () -> Void, attempts: Int = 35) -> Bool {
        var previous = false
        for _ in 0..<attempts {
            let current = check()
            if current && previous { return true }
            previous = current
            wait()
        }
        return false
    }

    private static func confirm(_ device: AudioDeviceID, address: AudioObjectPropertyAddress,
                                apply: () throws -> Void, check: () -> Bool) throws {
        var watched = address
        let signal = DispatchSemaphore(value: 0)
        let block: AudioObjectPropertyListenerBlock = { _, _ in signal.signal() }
        let queue = DispatchQueue.global(qos: .utility)
        let watching = AudioObjectAddPropertyListenerBlock(device, &watched, queue, block) == noErr
        defer {
            if watching { AudioObjectRemovePropertyListenerBlock(device, &watched, queue, block) }
        }
        try apply()
        guard settled(check: check, wait: { _ = signal.wait(timeout: .now() + .milliseconds(10)) }) else {
            throw AudioOptimizerError.deviceUnavailable
        }
    }

    /// Switches the specified (or active default) macOS output device nominal sample rate to `targetHz`
    /// and returns the previous sample rate for that device.
    @discardableResult
    public static func setNominalSampleRate(_ targetHz: Double, deviceID explicitDeviceID: AudioDeviceID? = nil) throws -> Double {
        let deviceID = try explicitDeviceID ?? defaultOutputDeviceID()
        let previousHz = try nominalSampleRate(for: deviceID)
        if abs(previousHz - targetHz) < 1.0 {
            return previousHz
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        try confirm(deviceID, address: address, apply: {
            var newRate: Float64 = targetHz
            let status = AudioObjectSetPropertyData(
                deviceID,
                &address,
                0,
                nil,
                UInt32(MemoryLayout<Float64>.size),
                &newRate
            )
            if status != noErr {
                throw AudioOptimizerError.coreAudioStatus(status, "샘플레이트 \(Int(targetHz))Hz 변경 실패")
            }
        }) {
            guard let current = try? nominalSampleRate(for: deviceID) else { return false }
            return abs(current - targetHz) < 1
        }
        return previousHz
    }

    /// Requests a specific CoreAudio hardware I/O buffer size (e.g. 32 / 64 / 128 frames, matching ASIO buffer guides)
    /// clamped safely to the output device's supported min/max frame range, and returns the previous buffer size.
    @discardableResult
    public static func setIOBufferFrameSize(_ requestedFrames: UInt32, deviceID explicitDeviceID: AudioDeviceID? = nil) throws -> UInt32 {
        let deviceID = try explicitDeviceID ?? defaultOutputDeviceID()
        let previousFrames = try ioBufferFrameSize(for: deviceID)
        let (minFrames, maxFrames) = bufferFrameSizeRange(for: deviceID)
        let clamped = min(max(requestedFrames, minFrames), maxFrames)
        if previousFrames == clamped {
            return previousFrames
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSize,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        try confirm(deviceID, address: address, apply: {
            var target: UInt32 = clamped
            let status = AudioObjectSetPropertyData(
                deviceID,
                &address,
                0,
                nil,
                UInt32(MemoryLayout<UInt32>.size),
                &target
            )
            if status != noErr {
                throw AudioOptimizerError.coreAudioStatus(status, "오디오 버퍼 크기 \(clamped) frames 변경 실패")
            }
        }) { (try? ioBufferFrameSize(for: deviceID)) == clamped }
        return previousFrames
    }

    static func restoreIOBuffer(_ frames: UInt32, deviceID: AudioDeviceID?) -> Bool {
        guard let device = try? deviceID ?? defaultOutputDeviceID(),
              (try? setIOBufferFrameSize(frames, deviceID: device)) != nil else { return false }
        return (try? ioBufferFrameSize(for: device)) == frames
    }

    // MARK: - CoreAudio Helpers

    public static func defaultOutputDeviceID() throws -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else {
            throw AudioOptimizerError.noDefaultOutputDevice
        }
        return deviceID
    }

    private static func deviceName(for deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &cfName)
        guard status == noErr, let unwrapped = cfName?.takeRetainedValue() else {
            return nil
        }
        return unwrapped as String
    }

    /// Returns the persistent hardware UID (`kAudioDevicePropertyDeviceUID`) for an audio device,
    /// stable across unplug/replug and macOS reboots (unlike transient numeric `AudioDeviceID`).
    public static func deviceUID(for deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfUID: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &cfUID)
        guard status == noErr, let unwrapped = cfUID?.takeRetainedValue() else {
            return nil
        }
        return unwrapped as String
    }

    /// Lists all currently connected CoreAudio device IDs.
    public static func allConnectedDeviceIDs() -> [AudioDeviceID] {
        (try? connectedDeviceIDs()) ?? []
    }

    /// A failed HAL query must not retire a device from the recovery journal.
    private static func connectedDeviceIDs() throws -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize) == noErr,
              dataSize >= MemoryLayout<AudioDeviceID>.size,
              Int(dataSize).isMultiple(of: MemoryLayout<AudioDeviceID>.size) else {
            throw AudioOptimizerError.deviceUnavailable
        }
        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize, &ids) == noErr,
              Int(dataSize) == count * MemoryLayout<AudioDeviceID>.size else {
            throw AudioOptimizerError.deviceUnavailable
        }
        return ids
    }

    static func recoveryDeviceID(_ original: AudioDeviceID, _ uid: String?) throws -> AudioDeviceID? {
        let ids = try connectedDeviceIDs()
        guard let uid else { return ids.contains(original) ? original : nil }
        var unknown = false
        for id in ids {
            guard let candidate = deviceUID(for: id), !candidate.isEmpty else {
                unknown = true
                continue
            }
            if candidate == uid { return id }
        }
        if unknown { throw AudioOptimizerError.deviceUnavailable }
        return nil
    }

    public static func isDeviceConnected(_ deviceID: AudioDeviceID) -> Bool {
        allConnectedDeviceIDs().contains(deviceID)
    }

    /// Resolves a persistent CoreAudio device UID to its currently connected `AudioDeviceID`, or `nil` if disconnected.
    public static func deviceID(forUID uid: String) -> AudioDeviceID? {
        for id in allConnectedDeviceIDs() {
            if deviceUID(for: id) == uid {
                return id
            }
        }
        return nil
    }

    private static func transportInfo(for deviceID: AudioDeviceID) -> (String, Bool) {
        let raw = u32Property(
            deviceID: deviceID,
            selector: kAudioDevicePropertyTransportType,
            scope: kAudioObjectPropertyScopeGlobal
        ) ?? 0
        switch raw {
        case kAudioDeviceTransportTypeBuiltIn:
            return ("내장 오디오 (Built-in Low Latency)", false)
        case kAudioDeviceTransportTypeUSB:
            return ("USB DAC / 오디오 인터페이스", false)
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return ("블루투스 오디오 (리듬게임 비권장 · 고지연)", true)
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            return ("외장 모니터 오디오 (HDMI / DisplayPort)", false)
        case kAudioDeviceTransportTypeThunderbolt:
            return ("Thunderbolt 오디오", false)
        default:
            return ("기타 오디오 출력", false)
        }
    }

    public static func nominalSampleRate(for deviceID: AudioDeviceID) throws -> Double {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate)
        guard status == noErr else {
            throw AudioOptimizerError.coreAudioStatus(status, "NominalSampleRate 조회")
        }
        guard rate.isFinite, rate > 0, rate < Double(Int.max) else { throw AudioOptimizerError.deviceUnavailable }
        return rate
    }

    public static func ioBufferFrameSize(for deviceID: AudioDeviceID) throws -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSize,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var frames: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &frames)
        guard status == noErr else {
            throw AudioOptimizerError.coreAudioStatus(status, "BufferFrameSize 조회")
        }
        guard frames > 0 else { throw AudioOptimizerError.deviceUnavailable }
        return frames
    }

    private static func bufferFrameSizeRange(for deviceID: AudioDeviceID) -> (UInt32, UInt32) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSizeRange,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var range = AudioValueRange(mMinimum: 32, mMaximum: 4096)
        var size = UInt32(MemoryLayout<AudioValueRange>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &range)
        guard status == noErr, range.mMinimum >= 1, range.mMaximum >= range.mMinimum,
              range.mMaximum <= Double(UInt32.max) else { return (32, 4096) }
        return (UInt32(range.mMinimum), UInt32(range.mMaximum))
    }

    private static func u32Property(
        deviceID: AudioDeviceID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope
    ) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var val: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &val)
        return status == noErr ? val : nil
    }

    private static func firstOutputStreamLatency(for deviceID: AudioDeviceID) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize) == noErr,
              dataSize >= MemoryLayout<AudioStreamID>.size else {
            return nil
        }
        let count = Int(dataSize) / MemoryLayout<AudioStreamID>.size
        var streams = [AudioStreamID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &streams) == noErr,
              let first = streams.first else {
            return nil
        }
        return u32Property(
            deviceID: first,
            selector: kAudioStreamPropertyLatency,
            scope: kAudioObjectPropertyScopeGlobal
        )
    }
}

/// Observes macOS CoreAudio default output device changes (e.g. plugging in wired earphones,
/// USB DACs, or AirPods) and notifies on the main queue so the launcher UI refreshes live.
public final class AudioOutputDeviceObserver {
    private var listenerBlock: AudioObjectPropertyListenerBlock?

    public init(onChange: @escaping @Sendable () -> Void) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            onChange()
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
        if status == noErr {
            self.listenerBlock = block
        }
    }

    deinit {
        guard let block = listenerBlock else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
    }
}
