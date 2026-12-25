import Foundation

@MainActor
final class SyncServerFixture {
    let directory: URL
    let token = UUID().uuidString
    private var server: Process?
    private(set) var address = "127.0.0.1:0"

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(component: "r6-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    func start() throws {
        precondition(server == nil)
        let process = Process()
        let output = Pipe()
        let root = URL(filePath: FileManager.default.currentDirectoryPath, directoryHint: .isDirectory)
        process.executableURL = root.appending(path: ".build/r6-sync-server")
        process.arguments = ["-data", directory.appending(component: "server").path, "-addr", address]
        process.environment = ["R6_SYNC_TOKEN": token]
        process.standardOutput = output
        try process.run()
        server = process
        let line = output.fileHandleForReading.availableData
        let url = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard url.hasPrefix("http://127.0.0.1:"), let port = URL(string: url)?.port, port > 0 else {
            throw WorkspaceIssue("시험 서버를 시작하지 못했습니다.")
        }
        address = "127.0.0.1:\(port)"
    }

    func stop() {
        guard let server else { return }
        if server.isRunning { server.terminate() }
        server.waitUntilExit()
        self.server = nil
    }

    func cleanUp() {
        stop()
        try? FileManager.default.removeItem(at: directory)
    }

    func store(_ name: String, create: Bool = true) throws -> WorkspaceStore {
        try WorkspaceStore(url: directory.appending(component: name + ".r6workspace"), create: create)
    }

    func endpoint(_ workspace: String, password: String? = nil) throws -> SyncEndpoint {
        try SyncEndpoint(server: "http://" + address, workspace: workspace, token: password ?? token)
    }
}

func checkSyncEndpoint() throws {
    let id = UUID().uuidString
    let accepted = try SyncEndpoint(server: "https://example.org/sync/", workspace: id.lowercased(), token: " hello ")
    precondition(accepted.binding.server == "https://example.org/sync" && accepted.binding.workspace == id)
    precondition(accepted.token == "hello")
    for server in ["http://example.org", "https://user@example.org", "file:///tmp",
                   "http://localhost@example.org", "https://example.org?token=x", "https://example.org/#x"] {
        do {
            _ = try SyncEndpoint(server: server, workspace: id, token: "token")
            throw SyncFailure.invalid
        } catch is WorkspaceIssue {}
    }
    do {
        _ = try SyncEndpoint(server: "https://example.org", workspace: id, token: "value\r\nHeader")
        throw SyncFailure.invalid
    } catch SyncFailure.authentication {}
    print("동기화 서버 주소와 인증 입력 검사 통과")
}
