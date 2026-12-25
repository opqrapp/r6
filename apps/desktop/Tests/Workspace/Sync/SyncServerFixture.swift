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
    precondition(accepted.credentials.token == "hello")
    let request = try accepted.request("GET", "changes")
    precondition(request.value(forHTTPHeaderField: "X-Exedev-Authorization") == nil)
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
    do {
        _ = try WorkkitSync.endpoint(channel: .beta, server: AppChannel.prod.server, workspace: id)
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
    try checkChannelCredentials(id)
    print("동기화 서버 주소와 인증 입력 검사 통과")
}

private func checkChannelCredentials(_ id: String) throws {
    let old = try SyncCredentials(keychainData: Data("r6-token".utf8))
    precondition(old.token == "r6-token" && old.vmToken == nil)
    for invalid in [Data(), Data([0xff]), Data("r6-token\n".utf8), Data("r6-token\nvm-token\nextra".utf8)] {
        do {
            _ = try SyncCredentials(keychainData: invalid)
            throw SyncFailure.invalid
        } catch SyncFailure.authentication {}
    }
    let pair = try SyncCredentials(token: "r6-token", vmToken: "vm-token")
    let restored = try SyncCredentials(keychainData: pair.keychainData)
    precondition(restored == pair)
    let largest = try SyncCredentials(token: String(repeating: "a", count: 4096),
                                      vmToken: String(repeating: "b", count: 8192))
    let decoded = try SyncCredentials(keychainData: largest.keychainData)
    precondition(decoded == largest)
    do {
        _ = try SyncCredentials(token: String(repeating: "a", count: 4097))
        throw SyncFailure.invalid
    } catch SyncFailure.authentication {}
    for channel in [AppChannel.beta, .prod] {
        let endpoint = try SyncEndpoint(server: channel.server, workspace: id, token: restored.token,
                                        vmToken: restored.vmToken, channel: channel)
        for (method, path) in [("HEAD", "changes"), ("GET", "changes"), ("POST", "changes"), ("PUT", "assets/hash")] {
            let request = try endpoint.request(method, path)
            precondition(request.url?.absoluteString == channel.server + "/v1/workspaces/" + id + "/" + path)
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer r6-token")
            precondition(request.value(forHTTPHeaderField: "X-Exedev-Authorization") == "Bearer vm-token")
        }
        for vmToken in [nil, "", "r6-token", "bad\r\nHeader", String(repeating: "a", count: 8193)] {
            do {
                _ = try SyncEndpoint(server: channel.server, workspace: id, token: "r6-token",
                                     vmToken: vmToken, channel: channel)
                throw SyncFailure.invalid
            } catch is WorkspaceIssue, SyncFailure.authentication {}
        }
        let other = channel == .beta ? AppChannel.prod : .beta
        for server in [other.server, AppChannel.dev.server, channel.server + "/api",
                       channel.server + ":9999", channel.server + ".example.org"] {
            do {
                _ = try SyncEndpoint(server: server, workspace: id, token: "r6-token",
                                     vmToken: "vm-token", channel: channel)
                throw SyncFailure.invalid
            } catch is WorkspaceIssue {}
        }
    }
    do {
        _ = try SyncEndpoint(server: AppChannel.dev.server, workspace: id, token: "r6-token",
                             vmToken: "vm-token", channel: .dev)
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
}
