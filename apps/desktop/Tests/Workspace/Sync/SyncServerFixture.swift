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

    static func seed(directory: URL, token: String, workspace: String? = nil,
                     account: String = "A", executable: URL? = nil) throws -> AccountProfile {
        let process = Process()
        let pipe = Pipe()
        let root = URL(filePath: FileManager.default.currentDirectoryPath)
        process.executableURL = executable ?? root.appending(path: ".build/r6-test-fixture")
        process.arguments = ["-data", directory.path, "-token", token, "-account", account]
        if let workspace { process.arguments?.append(contentsOf: ["-workspace", workspace]) }
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw SyncFailure.invalid }
        return try JSONDecoder().decode(AccountProfile.self, from: data)
    }

    func start() throws {
        precondition(server == nil)
        let process = Process()
        let output = Pipe()
        let root = URL(filePath: FileManager.default.currentDirectoryPath, directoryHint: .isDirectory)
        process.executableURL = root.appending(path: ".build/r6-sync-server")
        process.arguments = ["-data", directory.appending(component: "server").path, "-addr", address]
        process.environment = ["HOME": directory.path]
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
    let canonical = try SyncBinding.validated(server: "https://example.org/sync/", workspace: id.lowercased())
    precondition(canonical.server == "https://example.org/sync" && canonical.workspace == id)
    let accepted = try SyncEndpoint(server: AppChannel.dev.server, workspace: id, token: " hello ")

    let request = try accepted.request("GET", "changes")
    precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer hello")
    precondition(request.value(forHTTPHeaderField: "X-Exedev-Authorization") == nil)
    for server in [canonical.server, AppChannel.beta.server, AppChannel.prod.server,
                   "http://example.org", "https://user@example.org", "file:///tmp", "http://localhost@example.org",
                   "https://example.org?token=x", "https://example.org/#x"] {
        do {
            _ = try SyncEndpoint(server: server, workspace: id, token: "token")
            throw SyncFailure.invalid
        } catch is WorkspaceIssue {}
    }
    do {
        _ = try SyncEndpoint(server: AppChannel.dev.server, workspace: id, token: "value\r\nHeader")
        throw SyncFailure.invalid
    } catch SyncFailure.authentication {}
    try checkChannelCredentials(id)
    print("동기화 서버 주소와 계정별 인증 검사 통과")
}

private func checkChannelCredentials(_ id: String) throws {
    for channel in [AppChannel.beta, .prod] {
        let endpoint = try SyncEndpoint(server: channel.server, workspace: id, token: "test-session", channel: channel)
        for (method, path) in [("HEAD", "changes"), ("GET", "changes"), ("POST", "changes"), ("PUT", "assets/hash")] {
            let request = try endpoint.request(method, path)
            precondition(request.url?.absoluteString == channel.server + "/v1/workspaces/" + id + "/" + path)
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-session")
            precondition(request.value(forHTTPHeaderField: "X-Exedev-Authorization") == nil)
        }
        for token in ["", "bad\r\nHeader", String(repeating: "a", count: 4097)] {
            do {
                _ = try SyncEndpoint(server: channel.server, workspace: id, token: token, channel: channel)
                throw SyncFailure.invalid
            } catch SyncFailure.authentication {}
        }
        let other = channel == .beta ? AppChannel.prod : .beta
        for server in [other.server, AppChannel.dev.server, channel.server + "/api",
                       channel.server + ":9999", channel.server + ".example.org"] {
            do {
                _ = try SyncEndpoint(server: server, workspace: id, token: "test-session", channel: channel)
                throw SyncFailure.invalid
            } catch is WorkspaceIssue {}
        }
    }
}
