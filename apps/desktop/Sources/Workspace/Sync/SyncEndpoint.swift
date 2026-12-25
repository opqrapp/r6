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

struct SyncCredentials: Equatable, Sendable {
    static let maxTokenBytes = 4096
    static let maxVMTokenBytes = 8192
    let token: String
    let vmToken: String?

    init(token: String, vmToken: String? = nil) throws {
        self.token = try Self.checked(token, maximum: Self.maxTokenBytes)
        self.vmToken = try vmToken.map { try Self.checked($0, maximum: Self.maxVMTokenBytes) }
        guard self.vmToken != self.token else {
            throw WorkspaceIssue("r6 인증 토큰과 exe.dev VM 토큰에는 서로 다른 값을 입력하세요.")
        }
    }

    private static func checked(_ value: String, maximum: Int) throws -> String {
        let secret = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...maximum).contains(secret.utf8.count), secret.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw SyncFailure.authentication
        }
        return secret
    }
}

struct SyncEndpoint: Sendable {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 35
        configuration.timeoutIntervalForResource = 300
        return URLSession(configuration: configuration)
    }()

    let binding: SyncBinding
    private let root: URL
    let credentials: SyncCredentials

    init(server: String, workspace: String, token: String, vmToken: String? = nil,
         channel: AppChannel = .current) throws {
        let validated = try SyncBinding.validated(server: server, workspace: workspace)
        guard channel.allows(server: validated.server), let url = URL(string: validated.server) else {
            throw WorkspaceIssue("\(channel.name)에서 사용할 수 없는 동기화 서버입니다.")
        }
        if channel.requiresVMToken {
            guard validated.server == channel.server, let vmToken,
                  !vmToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WorkspaceIssue("\(channel.name)의 exe.dev VM 토큰을 입력하세요.")
            }
        } else if vmToken != nil {
            throw WorkspaceIssue("개발 서버에는 exe.dev VM 토큰을 보낼 수 없습니다.")
        }
        binding = validated
        root = url.appending(path: "v1/workspaces").appending(component: binding.workspace)
        credentials = try SyncCredentials(token: token, vmToken: vmToken)
        if let profile = WorktreeProfile.current, profile.credentials != credentials {
            throw SyncFailure.authentication
        }
    }

    func request(_ method: String, _ path: String, query: [URLQueryItem] = []) throws -> URLRequest {
        // A different process could listen on this port after the helper exits.
        if let profile = WorktreeProfile.current, profile.server?.isRunning != true {
            throw WorkspaceIssue("워크트리 동기화 서버가 종료되었습니다. 앱을 다시 실행하세요.")
        }
        let url = root.appending(path: path)
        var request = URLRequest(url: query.isEmpty ? url : url.appending(queryItems: query))
        request.httpMethod = method
        request.setValue("Bearer " + credentials.token, forHTTPHeaderField: "Authorization")
        if let vmToken = credentials.vmToken {
            request.setValue("Bearer " + vmToken, forHTTPHeaderField: "X-Exedev-Authorization")
        }
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        return request
    }

    private func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw SyncFailure.invalid }
        switch http.statusCode {
        case 200...299: return
        case 401, 403:
            if credentials.vmToken != nil,
               http.value(forHTTPHeaderField: "WWW-Authenticate")?.contains("realm=\"exe.dev\"") == true {
                throw WorkspaceIssue("exe.dev VM 토큰의 대상 서버, 허용 포트와 만료일을 확인하세요.")
            }
            throw SyncFailure.authentication
        case 409: throw WorkspaceStoreError.conflict
        case 413: throw SyncFailure.size
        case 408, 429, 500...599: throw SyncFailure.temporary
        default: throw SyncFailure.rejected(http.statusCode)
        }
    }

    private func download(_ request: URLRequest, maximum: Int64) async throws -> URL {
        let transfer = SyncTransfer(maximum: maximum)
        let (url, response) = try await Self.session.download(for: request, delegate: transfer)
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

    func changes(after cursor: Int64, wait: Bool = false) async throws -> SyncPage {
        guard cursor >= 0 else { throw SyncFailure.invalid }
        let query = [URLQueryItem(name: "after", value: String(cursor)),
                     URLQueryItem(name: "wait", value: wait ? "20" : "0")]
        let url = try await download(request("GET", "changes", query: query), maximum: (128 << 20) + 4096)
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
