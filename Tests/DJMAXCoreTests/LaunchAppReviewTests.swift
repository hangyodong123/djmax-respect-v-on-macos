import AppKit
import Testing
@testable import DJMAXCore

@Suite("Pre-game application review")
@MainActor
struct LaunchAppReviewTests {
    private final class App: NSObject, LaunchApp {
        let processIdentifier: pid_t
        let localizedName: String?
        let bundleIdentifier: String?
        var activationPolicy = NSApplication.ActivationPolicy.regular
        var isTerminated = false
        var isFinishedLaunching = true
        var acceptsQuit = true
        var requests = 0

        init(_ pid: pid_t, _ name: String, _ bundle: String? = "test.app") {
            processIdentifier = pid
            localizedName = name
            bundleIdentifier = bundle
        }

        func terminate() -> Bool {
            requests += 1
            return acceptsQuit
        }
    }

    @Test("The normal launch prompts by default, even after upgrading. No Steam prompts.")
    func configuration() throws {
        var config = try JSONDecoder().decode(LauncherConfig.self, from: Data("{}".utf8))
        #expect(config.shouldReviewApps(for: .game))
        #expect(!config.shouldReviewApps(for: .steamOnly))
        #expect(!config.shouldReviewApps(for: .purchase))
        config.askBeforeGameLaunch = false
        config.applyPlayMode(.autoOptimal, hardware: HardwareDetector.detectCurrentMac())
        let saved = try JSONEncoder().encode(config)
        #expect(try !JSONDecoder().decode(LauncherConfig.self, from: saved).shouldReviewApps(for: .game))
    }

    @Test("Only eligible GUI applications can be selected, with no initial selections")
    func protectedApps() {
        var model = LaunchAppReview<App>(launcherPID: 1)
        let muse = App(8, "Muse"), editor = App(9, "Antigravity")
        let agent = App(10, "Helper"), loading = App(11, "Starting")
        agent.activationPolicy = .accessory
        loading.isFinishedLaunching = false
        let excluded = [App(1, "Self"), App(2, "Finder", "com.apple.finder"),
                        App(3, "Client", "com.valvesoftware.steam"), App(4, "Wine64"),
                        App(5, "DJMAX RESPECT V"), App(6, "Unknown", nil), App(-1, "Invalid"),
                        App(7, "Dock", "com.apple.dock"), agent, loading]
        model.refresh(excluded + [muse, editor])
        #expect(model.apps == [editor, muse])
        #expect(model.selected.isEmpty)
        model.selectAll(true)
        #expect(model.selected == [editor, muse])
        model.selectAll(false)
        model.select(excluded[0], true)
        model.requestQuit()
        #expect(model.phase == .selecting)
        model.select(editor, true)
        model.requestQuit()
        model.requestQuit()
        #expect(model.phase == .waiting && editor.requests == 1)
        #expect(muse.requests == 0 && excluded.allSatisfy { $0.requests == 0 })
        editor.isTerminated = true
        model.checkPending(stopWaiting: false)
        #expect(model.phase == .ready)
    }

    @Test("No selection carries over to a new app with the same name, PID and bundle")
    func processReplacement() {
        let old = App(8, "Editor"), replacement = App(8, "Editor"), changed = App(9, "Other")
        var model = LaunchAppReview<App>(launcherPID: 1)
        model.refresh([old, changed])
        model.selectAll(true)
        old.isTerminated = true
        model.refresh([replacement, changed])
        #expect(model.selected == [changed])
        changed.activationPolicy = .prohibited
        model.requestQuit()
        #expect(old.requests == 0 && replacement.requests == 0 && changed.requests == 0)
        #expect(model.phase == .ready)
    }

    @Test("Refusal or timeout allows a manual check without repeating a quit")
    func pending() {
        for refused in [true, false] {
            let editor = App(2, "Editor")
            editor.acceptsQuit = !refused
            var model = LaunchAppReview<App>(launcherPID: 1)
            model.refresh([editor])
            model.selectAll(true)
            model.requestQuit()
            if !refused {
                #expect(model.phase == .waiting)
                model.checkPending(stopWaiting: true)
            }
            #expect(model.phase == .unresolved)
            model.checkPending(stopWaiting: true)
            #expect(editor.requests == 1 && model.apps == [editor])
            editor.isTerminated = true
            model.checkPending(stopWaiting: true)
            #expect(model.phase == .ready)
        }
    }

    @Test("Cancelling before or during quit cannot trigger a later launch")
    func cancelled() {
        for started in [true, false] {
            let app = App(2, "Browser")
            var model = LaunchAppReview<App>(launcherPID: 1)
            model.refresh([app])
            model.selectAll(true)
            if started { model.requestQuit() }
            model.cancel()
            app.isTerminated = true
            model.checkPending(stopWaiting: true)
            model.requestQuit()
            #expect(model.phase == .cancelled)
            #expect(app.requests == (started ? 1 : 0))
        }
    }

    @Test("Equal measured timings override the cross-device audio estimate in both directions")
    func savedRecommendations() {
        let phones = DeviceSyncProfile(audioDeviceName: "Headphones", latencyModelVersion: 2,
            displayName: "Desktop", displayRefreshHz: 165, measuredAudioLatencyMs: 5.375, judgmentTiming: 18)
        let speakers = DeviceSyncProfile(audioDeviceName: "Speakers", latencyModelVersion: 2,
            displayName: "Desktop", displayRefreshHz: 165, measuredAudioLatencyMs: 19.2917,
            judgmentTiming: 18, isBaselineVerified: true)
        func resolve(_ target: DeviceSyncProfile, from profiles: [DeviceSyncProfile]) -> DeviceSyncRecommendation {
            SyncProfileStore.resolveRecommendation(profiles: profiles, audioDeviceName: target.audioDeviceName,
                currentAudioLatencyMs: target.measuredAudioLatencyMs, displayName: "Desktop", displayRefreshHz: 165)
        }
        #expect(resolve(speakers, from: [phones]).suggestedJudgmentTiming == 4)
        for device in [phones, speakers] {
            guard case .exactSaved(let match) = resolve(device, from: [speakers, phones]) else {
                Issue.record("Conversion unexpectedly replaced a saved timing")
                return
            }
            #expect(match.audioDeviceName == device.audioDeviceName && match.judgmentTiming == 18)
        }
    }
}
