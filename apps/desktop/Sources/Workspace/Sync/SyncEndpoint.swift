import Foundation

// Each transfer stays on the configured origin. Never forward a workspace or token on redirect.
private final class SyncTransfer: NSObject, URLSessionDownloadDelegate {
    let maximum: Int64

    init(maximum: Int64) {
        self.maximum = maximum
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > maximum || totalBytesExpectedToWrite > maximum {
            downloadTask.cancel()
        }
    }

    // The async URLSession.download API returns the temporary file to the caller.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}
}

extension SyncBinding {
    static func validated(server: String, workspace: String) throws -> SyncBinding {
        let address = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: address),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil, components.query == nil,
              components.fragment == nil, (1...65535).contains(components.port ?? 443),
              scheme == "https" || (scheme == "http" && ["127.0.0.1", "localhost", "[::1]", "::1"].contains(host)),
              let url = components.url else {
            throw WorkspaceIssue("서버 주소는 HTTPS를 사용하세요. 이 Mac에서만 HTTP를 사용할 수 있습니다.")
        }
        guard let id = UUID(uuidString: workspace) else { throw WorkspaceIssue("워크스페이스 ID를 확인하세요.") }
        var canonical = url.absoluteString
        while canonical.hasSuffix("/") { canonical.removeLast() }
        return SyncBinding(server: canonical, workspace: id.uuidString)
    }
}

struct SyncEndpoint: Sendable {
    // Each window holds two long polls. Keep them out of the pool used to submit edits and replies.
    private static let session = makeSession(forPolling: false)
    private static let pollSession = makeSession(forPolling: true)

    private static func makeSession(forPolling: Bool) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        if forPolling {
            // Match the server's per-user limit in limits.go.
            configuration.httpMaximumConnectionsPerHost = 16
        }
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 35
        configuration.timeoutIntervalForResource = 300
        return URLSession(configuration: configuration)
    }

    let binding: SyncBinding
    private(set) var accessChecks: WorkspaceAccessChecks?
    private let root: URL
    private let token: String

    init(server: String, workspace: String, token: String, account: WorkspaceAccount? = nil,
         channel: AppChannel = .current) throws {
        let validated = try SyncBinding.validated(server: server, workspace: workspace)
        guard channel.allows(server: validated.server), let url = URL(string: validated.server) else {
            throw WorkspaceIssue("\(channel.name)에서 사용할 수 없는 동기화 서버입니다.")
        }
        let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...4096).contains(secret.utf8.count), secret.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw SyncFailure.authentication
        }
        self.token = secret
        binding = SyncBinding(server: validated.server, workspace: validated.workspace, account: account)
        root = url.appending(path: "v1/workspaces").appending(component: binding.workspace)
    }

    init(api: AccountAPI, binding: SyncBinding, accessChecks: WorkspaceAccessChecks? = nil) throws {
        guard api.server == binding.server, api.userID == binding.account?.userID,
              binding.account?.localOnly == false else { throw SyncFailure.authentication }
        try self.init(server: api.server, workspace: binding.workspace,
                      token: api.sessionToken, account: binding.account)
        self.accessChecks = accessChecks
    }

    func request(_ method: String, _ path: String, query: [URLQueryItem] = []) throws -> URLRequest {
        // A different process could listen on this port after the helper exits.
        if let profile = WorktreeProfile.current, profile.server?.isRunning != true {
            throw WorkspaceIssue("워크트리 동기화 서버가 종료되었습니다. 앱을 다시 실행하세요.")
        }
        let url = root.appending(path: path)
        var request = URLRequest(url: query.isEmpty ? url : url.appending(queryItems: query))
        request.httpMethod = method
        try Task.checkCancellation()
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let helper = WorktreeProfile.current?.server {
            request.setValue(helper.token, forHTTPHeaderField: "X-R6-Worktree")
        }
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        return request
    }

    private func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw SyncFailure.invalid }
        switch http.statusCode {
        case 200...299: return
        case 401: throw SyncFailure.authentication
        case 409: throw WorkspaceStoreError.conflict
        case 413: throw SyncFailure.size
        case 507: throw SyncFailure.storage
        case 408, 429, 500...599: throw SyncFailure.temporary
        default: throw SyncFailure.rejected(http.statusCode)
        }
    }

    func download(_ request: URLRequest, maximum: Int64, wait: Bool = false) async throws -> URL {
        let transfer = SyncTransfer(maximum: maximum)
        let session = wait ? Self.pollSession : Self.session
        let (url, response) = try await session.download(for: request, delegate: transfer)
        do {
            try check(response)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let size = attributes[.size] as? NSNumber, size.int64Value <= maximum else {
                throw SyncFailure.invalid
            }
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    func exists() async throws -> Bool {
        let (_, response) = try await Self.session.data(for: request("HEAD", "changes"),
                                                      delegate: SyncTransfer(maximum: 0))
        if (response as? HTTPURLResponse)?.statusCode == 404 { return false }
        try check(response)
        guard (response as? HTTPURLResponse)?.statusCode == 204 else { throw SyncFailure.invalid }
        return true
    }

    func previewEntries() async throws -> [WorkspaceEntry] {
        struct Snapshot: Decodable {
            struct Entry: Decodable {
                let id: String
                let kind: String
                let parent: String?
                let name: String
            }
            let workspace: String
            let entries: [Entry]
        }
        // At most 100,000 records plus 8 MiB of names with JSON escaping.
        let url = try await download(request("GET", "entries"), maximum: 32 << 20)
        defer { try? FileManager.default.removeItem(at: url) }
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: url, options: .mappedIfSafe))
        guard snapshot.workspace == binding.workspace else { throw SyncFailure.invalid }
        guard snapshot.entries.count <= SyncOperation.maxEntries else { throw SyncFailure.size }
        let entries = try snapshot.entries.map { entry in
            guard let kind = WorkspaceEntry.Kind(rawValue: entry.kind) else { throw SyncFailure.invalid }
            return WorkspaceEntry(id: entry.id, parent: entry.parent, name: entry.name, kind: kind)
        }
        try WorkspaceStore.validateTree(entries)
        return entries
    }

    // A poll can return a denial from before the user rejoined. Only in that case
    // repeat the read once without waiting, preserving the original cursor.
    @MainActor
    func currentChanges(after cursor: Int64, wait: Bool) async throws -> SyncPage {
        guard let accessChecks else { return try await changes(after: cursor, wait: wait) }
        let check = accessChecks.begin(binding.workspace)
        defer { accessChecks.finish(check) }
        do {
            return try await changes(after: cursor, wait: wait)
        } catch SyncFailure.rejected(404) where !accessChecks.isCurrent(check) {
            try Task.checkCancellation()
            return try await changes(after: cursor)
        }
    }

    func changes(after cursor: Int64, wait: Bool = false) async throws -> SyncPage {
        guard cursor >= 0 else { throw SyncFailure.invalid }
        let query = [URLQueryItem(name: "after", value: String(cursor)),
                     URLQueryItem(name: "wait", value: wait ? "20" : "0")]
        let url = try await download(request("GET", "changes", query: query),
                                     maximum: (128 << 20) + 4096, wait: wait)
        defer { try? FileManager.default.removeItem(at: url) }
        let page = try JSONDecoder().decode(SyncPage.self, from: Data(contentsOf: url, options: .mappedIfSafe))
        guard !page.hasMore || !page.events.isEmpty else { throw SyncFailure.invalid }
        var last = cursor
        for event in page.events {
            let (next, overflow) = last.addingReportingOverflow(1)
            guard !overflow, event.seq == next else { throw SyncFailure.invalid }
            try event.operation.validate(for: binding)
            last = next
        }
        return page
    }

    func submit(_ payload: String) async throws -> Int64 {
        struct Receipt: Decodable { let seq: Int64 }
        guard payload.utf8.count <= SyncOperation.maxBytes else { throw SyncFailure.size }
        var post = try request("POST", "changes")
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        post.httpBody = Data(payload.utf8)
        let url = try await download(post, maximum: 4096)
        defer { try? FileManager.default.removeItem(at: url) }
        let receipt = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: url))
        guard receipt.seq > 0 else { throw SyncFailure.invalid }
        return receipt.seq
    }

    func upload(_ asset: SyncAsset, from file: URL) async throws {
        try asset.validate()
        try asset.verify(file)
        let path = "assets/" + asset.hash
        let (_, response) = try await Self.session.data(for: request("HEAD", path),
                                                      delegate: SyncTransfer(maximum: 0))
        if (response as? HTTPURLResponse)?.statusCode != 404 {
            try check(response)
            return
        }
        var put = try request("PUT", path)
        put.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (_, result) = try await Self.session.upload(for: put, fromFile: file,
                                                       delegate: SyncTransfer(maximum: 4096))
        try check(result)
    }

    func fetch(_ asset: SyncAsset) async throws -> URL {
        try asset.validate()
        // Keep small HTTP error bodies readable even when the expected asset is empty.
        let url = try await download(request("GET", "assets/" + asset.hash), maximum: max(4096, asset.size))
        do {
            try asset.verify(url)
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}
