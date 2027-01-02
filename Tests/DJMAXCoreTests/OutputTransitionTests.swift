import Foundation
import Testing
@testable import DJMAXCore
@testable import DJMAXLauncher

@Suite("Output changes at the end of calibration")
struct OutputTransitionTests {
    @MainActor
    @Test func resavingTimingCannotVerifyAnOlderMeasurement() {
        let hardware = HardwareProfile(chipName: "Test", memoryGB: 16, logicalCores: 8,
            isProOrHigherChip: true, displayName: "Simulated", displayMaxRefreshHz: 165,
            isLowPowerMode: false, displayUID: "screen-test")
        let output = AudioDeviceTelemetry(deviceID: 1, deviceUID: "test", deviceName: "Test", transportType: "Wired",
            isBluetooth: false, sampleRateHz: 48000, bufferFrameSize: 64, minBufferFrameSize: 16,
            maxBufferFrameSize: 512, deviceLatencyFrames: 60, streamLatencyFrames: 22, safetyOffsetFrames: 48)
        let vm = SyncCalibratorViewModel(hardware: hardware, audioTelemetry: output, activeBufferFrames: 64,
                                         onProfilesChanged: { _ in Issue.record("Unexpected profile save") })
        vm.layout = GearLayoutConfig(calibratedCaptureZeroBiasMs: -1.1, calibratedDisplayKey: vm.currentDisplayKey,
                                     calibratedCaptureZeroBiasCIHalfWidthMs: 1.875)
        let env = vm.currentEnvironmentSnapshot
        let saved = DeviceSyncProfile(audioDeviceName: "Test", audioDeviceUID: "test", latencyModelVersion: 2,
            displayName: "Simulated", displayRefreshHz: 165, displayUID: "screen-test",
            measuredAudioLatencyMs: env.effectiveAudioLatencyMs - 0.2, judgmentTiming: 18, captureZeroBiasMs: 2,
            isBaselineVerified: false, timingSource: .measured, lastSampleCount: 1851)
        vm.profiles = [saved]
        #expect(vm.isCurrentBaselineVerified)
        let same = vm.profileForSave(timing: 18, report: nil, targetEnv: env)
        #expect(same.isBaselineVerified == false)
        #expect(same.captureZeroBiasMs == 2 && same.lastSampleCount == 1851)
        #expect(same.measuredAudioLatencyMs == saved.measuredAudioLatencyMs)
        #expect(same.timingSource == .measured)
        vm.layout.clearCalibrationPreservingJudgmentLine()
        let changed = vm.profileForSave(timing: 19, report: nil, targetEnv: env)
        #expect(changed.isBaselineVerified == nil)
        #expect(changed.captureZeroBiasMs == 0 && changed.lastSampleCount == nil)
        #expect(changed.timingSource == .manual)
    }

    @MainActor
    @Test func gameExitDuringPreparationStopsMeasurementEvenOnSameDisplay() {
        let hardware = HardwareProfile(chipName: "Test", memoryGB: 16, logicalCores: 8,
            isProOrHigherChip: true, displayName: "Simulated", displayMaxRefreshHz: 165,
            isLowPowerMode: false, displayUID: "screen-test")
        let vm = SyncCalibratorViewModel(hardware: hardware, audioTelemetry: nil, activeBufferFrames: 64,
                                         isGameSessionActive: true,
                                         onProfilesChanged: { _ in Issue.record("Unexpected profile save") })
        vm.isPreparing = true
        vm.isMeasuring = true
        vm.updateEnvironment(hardware: hardware, audioTelemetry: nil, activeBufferFrames: 64,
                             activeTargetRefreshRate: 0, activeAudioBackend: .macCoreASIO,
                             isGameSessionActive: false)
        #expect(!vm.isBusyMeasuring)
        #expect(!vm.useObservedAudioBuffer)
        #expect(vm.lastReport == nil)
    }

    @MainActor
    @Test func exitWhilePanelIsOpenResetsWindowAndObservedBuffer() {
        let hardware = HardwareProfile(chipName: "Test", memoryGB: 16, logicalCores: 8,
            isProOrHigherChip: true, displayName: "Desktop", displayMaxRefreshHz: 120,
            isLowPowerMode: false, displayUID: "desktop-test")
        let output = AudioDeviceTelemetry(deviceID: 1, deviceUID: "test", deviceName: "Test", transportType: "Wired",
            isBluetooth: false, sampleRateHz: 48000, bufferFrameSize: 512, minBufferFrameSize: 16,
            maxBufferFrameSize: 512, deviceLatencyFrames: 60, streamLatencyFrames: 22, safetyOffsetFrames: 48)
        let vm = SyncCalibratorViewModel(hardware: hardware, audioTelemetry: output, activeBufferFrames: 64,
                                         isGameSessionActive: true,
                                         onProfilesChanged: { _ in Issue.record("Unexpected profile save") })
        vm.setGameWindowContext(name: "Game", hz: 165, uid: "game-test", size: (1280, 752))
        #expect(vm.observedBufferDivergesFromRequested)
        vm.isAutoDetecting = true
        vm.updateEnvironment(hardware: hardware, audioTelemetry: output, activeBufferFrames: 64,
                             activeTargetRefreshRate: 0, activeAudioBackend: .macCoreASIO,
                             isGameSessionActive: false)
        #expect(vm.currentWindowSize == nil)
        #expect(vm.activeDisplayUID == hardware.displayUID)
        #expect(vm.layout.selectedDisplayKey == vm.currentDisplayKey)
        #expect(!vm.isAutoDetecting)
        #expect(!vm.useObservedAudioBuffer)
        #expect(vm.currentEffectiveAudioLatencyMs == SyncProfileStore.effectiveAudioLatencyMs(
            telemetry: output, targetBufferFrames: 64, audioBackend: .macCoreASIO, useObservedBuffer: false))
    }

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
