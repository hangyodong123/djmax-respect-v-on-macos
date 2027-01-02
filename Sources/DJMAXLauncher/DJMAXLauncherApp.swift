import SwiftUI
import AppKit
import DJMAXCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var startupRecovery: Task<Void, Never>?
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
        guard let model, let lease = try? LauncherLease.beginSession() else { return }
        model.isBusy = true
        startupRecovery = Task {
            defer {
                withExtendedLifetime(lease) {}
                model.isBusy = false
                startupRecovery = nil
            }
            await model.restoreSystemSettings()
            BottleManager.restoreSteamWebHelperPriority()
            BottleManager.cleanupOrphanedWineDevices()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let startupRecovery {
            Task {
                await startupRecovery.value
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        guard case .success = ownership, let model, model.ownsSession else { return .terminateNow }
        if model.isGameRunning {
            let alert = NSAlert()
            alert.messageText = "런처를 종료할까요?"
            alert.informativeText = "게임과 Steam은 계속 실행됩니다. 오디오와 입력기 설정이 원래대로 돌아가고 게임 관리가 중단됩니다."
            alert.addButton(withTitle: "계속 실행")
            alert.addButton(withTitle: "런처 종료")
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }
        Task {
            await model.endForQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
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
