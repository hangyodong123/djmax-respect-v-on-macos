import Foundation

/// One instance per game. Only applications the user activated while away from
/// the game are candidates on return. The launcher retains their AppKit handles
/// in the actions, never looking up an unrelated process by a recycled PID.
@MainActor
package final class GameplayWindows {
    package let gamePID: Int32
    package let rehideOnReturn: Bool
    private let launcherPID: Int32
    private var pending: [Int32: () -> Bool] = [:]

    package init(gamePID: Int32, launcherPID: Int32, config: LauncherConfig, mode: SteamLaunchMode) {
        self.gamePID = gamePID
        self.launcherPID = launcherPID
        rehideOnReturn = config.hideOtherAppsOnLaunch && config.rehideAppsOnGameReturn && mode != .purchase
    }

    package func canHide(pid: Int32, name: String?, bundle: String?) -> Bool {
        guard pid > 0, pid != gamePID, pid != launcherPID else { return false }
        let identity = ((name ?? "") + " " + (bundle ?? "")).lowercased()
        return !identity.contains("wine") && !identity.contains("steam") && !identity.contains("djmax")
    }

    package func remember(pid: Int32, name: String?, bundle: String?, hide: @escaping () -> Bool) {
        guard rehideOnReturn, canHide(pid: pid, name: name, bundle: bundle) else { return }
        pending[pid] = hide
    }

    package func hideOnReturn(frontmostPID: () -> Int32?) -> Int {
        guard !pending.isEmpty, frontmostPID() == gamePID else { return 0 }
        var hidden = 0
        for (pid, hide) in pending {
            guard frontmostPID() == gamePID else { break }
            pending[pid] = nil
            if hide() { hidden += 1 }
        }
        return hidden
    }
}
