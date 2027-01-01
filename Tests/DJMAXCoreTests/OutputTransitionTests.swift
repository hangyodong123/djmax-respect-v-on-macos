import Foundation
import Testing
@testable import DJMAXCore
@testable import DJMAXLauncher

@Suite("Output changes at the end of calibration")
struct OutputTransitionTests {
    @MainActor
    @Test func probePrecedesParentNotification() {
        let hardware = HardwareProfile(chipName: "Test", memoryGB: 16, logicalCores: 8,
            isProOrHigherChip: true, displayName: "Simulated", displayMaxRefreshHz: 165,
            isLowPowerMode: false, displayUID: "screen-test")
        func route(_ uid: String, _ latency: UInt32) -> AudioDeviceTelemetry {
            AudioDeviceTelemetry(deviceID: 1, deviceUID: uid, deviceName: uid, transportType: "Wired",
                isBluetooth: false, sampleRateHz: 48000, bufferFrameSize: 64, minBufferFrameSize: 16,
                maxBufferFrameSize: 512, deviceLatencyFrames: 60, streamLatencyFrames: latency, safetyOffsetFrames: 48)
        }
        let first = route("A", 22)
        let second = route("B", 690)
        let vm = SyncCalibratorViewModel(hardware: hardware, audioTelemetry: first, activeBufferFrames: 64,
                                         onProfilesChanged: { _ in Issue.record("Unexpected profile save") })
        vm.profiles = [("A", 18, 5.375), ("B", 4, 19.2916667)].map { uid, timing, latency in
            DeviceSyncProfile(audioDeviceName: uid, audioDeviceUID: uid, latencyModelVersion: 2,
                displayName: "Simulated", displayRefreshHz: 165, displayUID: "screen-test",
                measuredAudioLatencyMs: latency, judgmentTiming: timing)
        }
        vm.currentInGameTiming = 18
        let original = vm.currentEnvironmentSnapshot
        #expect(vm.reconcileStoppedOutput(first, frozen: original))
        #expect(!vm.reconcileStoppedOutput(second, frozen: original))
        #expect(vm.currentInGameTiming == 4)
        #expect(vm.reportPlayedTiming == 4)
        vm.updateEnvironment(hardware: hardware, audioTelemetry: second, activeBufferFrames: 64,
                             activeTargetRefreshRate: 0, activeAudioBackend: .macCoreASIO)
        #expect(vm.currentInGameTiming == 4)
        #expect(!vm.reconcileStoppedOutput(nil, frozen: vm.currentEnvironmentSnapshot))
        #expect(vm.currentInGameTiming == 0)
        #expect(vm.profiles.map(\.judgmentTiming) == [18, 4])
    }
}
