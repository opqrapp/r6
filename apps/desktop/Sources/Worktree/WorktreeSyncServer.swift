import Darwin
import Foundation

/// The helper owns the server directory lock. Losing our end of stdin also stops it on app crashes.
final class WorktreeSyncServer: Sendable {
    let address: String
    let token = UUID().uuidString
    private let process = Process()
    private let input = Pipe()
    private let finished = DispatchGroup()
    private let lock = NSLock()

    var isRunning: Bool { process.isRunning }

    init(executable: URL, directory: URL, localOnly: Bool) throws {
        let output = Pipe()
        process.executableURL = executable
        process.arguments = ["-worktree", "-data", directory.path]
        if localOnly { process.arguments?.append("-local-only") }
        let home = FileManager.default.homeDirectoryForCurrentUser
        process.environment = ["R6_SYNC_TOKEN": token, "HOME": home.path]
        process.standardInput = input
        process.standardOutput = output
        process.terminationHandler = { [finished] _ in finished.leave() }
        finished.enter()
        do {
            try process.run()
        } catch {
            finished.leave()
            throw error
        }
        guard let ready = Self.readAddress(output.fileHandleForReading), process.isRunning else {
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
            throw WorkspaceIssue("워크트리 동기화 서버를 시작하지 못했습니다. 서버 폴더와 저장된 포트의 사용 여부를 확인하세요.")
        }
        address = ready
    }

    deinit { stop() }

    func stop() {
        lock.withLock {
            guard process.isRunning else { return }
            try? input.fileHandleForWriting.close()
            if finished.wait(timeout: .now() + 1) == .timedOut, process.isRunning {
                process.terminate()
                _ = finished.wait(timeout: .now() + 1)
            }
        }
    }

    // The helper writes its entire loopback URL in one short write to the pipe.
    private static func readAddress(_ handle: FileHandle) -> String? {
        var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&descriptor, 1, 5_000) > 0, descriptor.revents & Int16(POLLIN) != 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: 32)
        let count = read(descriptor.fd, &bytes, bytes.count)
        guard count > 0, bytes[count - 1] == 10 else { return nil }
        let address = String(decoding: bytes.prefix(count - 1), as: UTF8.self)
        let prefix = "http://127.0.0.1:"
        guard let port = UInt16(address.dropFirst(prefix.count)), port > 0,
              address == prefix + String(port) else { return nil }
        return address
    }
}
