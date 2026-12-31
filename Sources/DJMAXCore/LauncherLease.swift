import Darwin
import Foundation

/// Shared by all copies of the app and CLI for the current macOS user.
/// Never unlink a lock file. All contenders must open the same inode.
/// Closing the descriptor (including on a crash) releases the kernel lock.
package final class LauncherLease: Sendable {
    package enum Resource: String, Sendable { case launcher, session }
    package enum Failure: LocalizedError {
        case occupied, unavailable, gameRunning
        package var errorDescription: String? {
            switch self {
            case .occupied: return "다른 런처 또는 CLI가 이미 이 세션을 관리하고 있습니다."
            case .unavailable: return "세션 잠금 파일을 열 수 없습니다. 런처 설정 폴더의 쓰기 권한을 확인해 주세요."
            case .gameRunning: return "DJMAX가 이미 실행 중입니다. 게임 종료 후 다시 시도해 주세요."
            }
        }
    }

    private let fd: Int32

    package init(_ resource: Resource, root: URL = LauncherPaths.appSupportURL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let path = root.appendingPathComponent(resource.rawValue + ".lock").path
        let handle = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard handle >= 0 else { throw Failure.unavailable }
        guard flock(handle, LOCK_EX | LOCK_NB) == 0 else {
            let busy = errno == EWOULDBLOCK
            close(handle)
            throw busy ? Failure.occupied : Failure.unavailable
        }
        fd = handle
    }

    /// An old launcher or an orphaned game may not hold a lock.
    package static func beginSession() throws -> LauncherLease {
        let lease = try LauncherLease(.session)
        guard !BottleManager.isProcessRunning(matching: "DJMAX RESPECT V.exe") else { throw Failure.gameRunning }
        return lease
    }

    deinit { close(fd) }
}
