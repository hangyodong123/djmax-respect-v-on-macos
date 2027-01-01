import AppKit

@MainActor
package protocol LaunchApp: AnyObject, Hashable {
    var processIdentifier: pid_t { get }
    var localizedName: String? { get }
    var bundleIdentifier: String? { get }
    var activationPolicy: NSApplication.ActivationPolicy { get }
    var isTerminated: Bool { get }
    var isFinishedLaunching: Bool { get }
    func terminate() -> Bool
}

extension NSRunningApplication: LaunchApp {}

extension LauncherConfig {
    package func shouldReviewApps(for mode: SteamLaunchMode) -> Bool {
        askBeforeGameLaunch && mode == .game
    }
}

/// Lives for a single sheet. NSRunningApplication equality tracks the original
/// application instance even if its PID is later reused.
@MainActor
package struct LaunchAppReview<App: LaunchApp> {
    package enum Phase: Equatable {
        case selecting, waiting, unresolved, ready, cancelled
    }

    private let launcherPID: pid_t
    package private(set) var apps: [App] = []
    package private(set) var selected: Set<App> = []
    package private(set) var phase: Phase = .selecting

    package init(launcherPID: pid_t) {
        self.launcherPID = launcherPID
    }

    private func eligible(_ app: App) -> Bool {
        guard app.processIdentifier > 0, app.processIdentifier != launcherPID,
              app.activationPolicy == .regular, app.isFinishedLaunching, !app.isTerminated,
              let id = app.bundleIdentifier?.lowercased(), !id.isEmpty,
              let name = app.localizedName?.lowercased(), !name.isEmpty else { return false }
        switch id {
        case "org.djmaxmac.launcher", "com.apple.finder", "com.apple.dock",
             "com.apple.systemuiserver", "com.apple.controlcenter", "com.apple.windowmanager",
             "com.apple.loginwindow", "com.apple.notificationcenterui":
            return false
        default:
            let identity = id + " " + name
            return !["steam", "wine", "crossover", "djmax respect", "djmax launcher"]
                .contains(where: identity.contains)
        }
    }

    package mutating func refresh(_ running: [App]) {
        guard phase == .selecting else { return }
        apps = running.filter(eligible).sorted {
            let order = ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "")
            return order == .orderedSame ? $0.processIdentifier < $1.processIdentifier : order == .orderedAscending
        }
        selected.formIntersection(apps)
    }

    package mutating func select(_ app: App, _ value: Bool) {
        guard phase == .selecting, apps.contains(app) else { return }
        if value { selected.insert(app) } else { selected.remove(app) }
    }

    package mutating func selectAll(_ value: Bool) {
        guard phase == .selecting else { return }
        selected = value ? Set(apps) : []
    }

    package mutating func requestQuit() {
        guard phase == .selecting, !selected.isEmpty else { return }
        // Freeze the chosen handles before sending any requests. No PID lookup,
        // force quit, repeated request or automatic dismissal of save prompts.
        apps = apps.filter { selected.contains($0) && eligible($0) }
        phase = .waiting
        var refused = false
        for app in apps where !app.isTerminated {
            if !app.terminate() { refused = true }
        }
        checkPending(stopWaiting: refused)
    }

    package mutating func checkPending(stopWaiting: Bool) {
        guard phase == .waiting || phase == .unresolved else { return }
        apps.removeAll(where: { $0.isTerminated })
        if apps.isEmpty {
            phase = .ready
        } else if stopWaiting {
            phase = .unresolved
        }
    }

    package mutating func cancel() {
        phase = .cancelled
    }
}
