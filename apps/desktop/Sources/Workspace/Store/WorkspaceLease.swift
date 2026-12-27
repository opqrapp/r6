import Darwin
import Foundation

/// Lock the package, not its SQLite file. The kernel releases the lock on exit.
final class WorkspaceLease {
    private let descriptor: Int32

    init(url: URL) throws {
        try WorktreeProfile.checkWorkspace(url)
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            close(fd)
            if code == EWOULDBLOCK {
                throw WorkspaceIssue("다른 \(AppChannel.productName) 앱에서 이 워크스페이스를 열고 있습니다. 해당 창을 닫고 다시 열어 주세요.")
            }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        descriptor = fd
    }

    deinit { close(descriptor) }
}
