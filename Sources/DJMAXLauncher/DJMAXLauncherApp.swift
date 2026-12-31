import SwiftUI
import AppKit
import DJMAXCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let ownership = Result { try LauncherLease(.launcher) }
    // Keep the owner alive if the window is closed and reopened during a game.
    lazy var model: LauncherViewModel? = {
        guard case .success = ownership else { return nil }
        return LauncherViewModel()
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if case .failure(let error) = ownership {
            if let id = Bundle.main.bundleIdentifier,
               let owner = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .first(where: { $0.processIdentifier != getpid() && !$0.isTerminated }) {
                NSApp.yieldActivation(to: owner)
                owner.unhide()
                owner.activate(options: [.activateAllWindows])
            } else if case LauncherLease.Failure.occupied = error {
                // Another copy may still be starting up.
            } else {
                NSAlert(error: error).runModal()
            }
            NSApp.terminate(nil)
            return
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        recoverIfIdle()
    }

    private func recoverIfIdle() {
        guard case .success = ownership, let lease = try? LauncherLease.beginSession() else { return }
        withExtendedLifetime(lease) { restoreSession() }
    }

    private func restoreSession() {
        _ = WatchdogGuard.recoverIfNeeded()
        BottleManager.restoreSteamWebHelperPriority()
        BottleManager.cleanupOrphanedWineDevices()
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard case .success = ownership else { return }
        if model?.ownsSession == true {
            restoreSession()
        } else {
            recoverIfIdle()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        model?.ownsSession != true && !BottleManager.isProcessRunning(matching: "DJMAX RESPECT V.exe")
    }
}

@main
struct DJMAXLauncherApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Window("DJMAX Mac Launcher", id: "launcher") {
            if let model = appDelegate.model {
                ContentView(vm: model)
                    .frame(minWidth: 860, minHeight: 680)
            }
        }
        .windowResizability(.contentMinSize)
    }
}
