import Foundation

enum AccountError: LocalizedError, Equatable {
    case authentication, notFound, invalid, size, configuration, browser, timeout, differentUser
    case workspaceLimit, storageLimit
    case transfer(String)
    case rejected(Int)

    var errorDescription: String? {
        switch self {
        case .authentication: "로그인 정보를 확인할 수 없습니다. Google로 다시 로그인하세요."
        case .notFound: "워크스페이스를 찾을 수 없거나 접근 권한이 없습니다."
        case .invalid: "서버의 응답을 확인할 수 없습니다."
        case .size: "계정 정보가 너무 큽니다."
        case .configuration: "서버의 Google 로그인이 설정되지 않았습니다. OAuth 설정을 확인하세요."
        case .browser: "로그인 브라우저를 열 수 없습니다. 기본 브라우저와 네트워크 설정을 확인하세요."
        case .timeout: "로그인 시간이 지났습니다. 다시 시도하세요."
        case .differentUser: "이전에 열어 둔 문서가 있습니다. 같은 Google 계정으로 다시 로그인하세요."
        case .rejected(409): "요청한 워크스페이스의 등록 정보가 일치하지 않습니다."
        case .rejected(429): "요청이 너무 많습니다. 잠시 후 다시 시도하세요."
        case .workspaceLimit: "조직에서 만들 수 있는 워크스페이스 수가 한도에 도달했습니다."
        case .storageLimit: "서버의 저장 공간이 부족합니다."
        case .transfer("transfer-guest"): "공간 전체를 외부인과 공유 중이라 옮길 수 없어요."
        case .transfer("transfer-shared"): "개별 공유 중인 문서가 있어요. 공유를 해제한 뒤 다시 시도하세요."
        case .transfer("transfer-published"): "웹에 게시 중인 문서가 있어요. 게시를 중단한 뒤 다시 시도하세요."
        case .transfer("transfer-comments"): "댓글이 있는 문서는 옮길 수 없어요."
        case .transfer("transfer-unpublished"): "첫 동기화를 마친 뒤 다시 시도하세요."
        case .transfer("transfer-referenced"): "다른 문서에서 연결한 항목이에요. 함께 선택하거나 복사하세요."
        case .transfer: "파일이나 접근 권한이 바뀌었어요. 다시 선택하세요."
        case .rejected(let status): "서버에서 요청을 처리하지 못했습니다 (\(status))."
        }
    }
}

private final class AccountTransfer: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum AccountHTTP {
    static let limit = 2 << 20
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 35
        return URLSession(configuration: config, delegate: AccountTransfer(), delegateQueue: nil)
    }()

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { value in
            let text = try value.singleValueContainer().decode(String.self)
            let format = Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains("."))
            return try format.parse(text)
        }
        do { return try decoder.decode(type, from: data) }
        catch { throw AccountError.invalid }
    }

    static func serverError(status: Int, data: Data) -> AccountError {
        let code = (try? decode([String: String].self, from: data))?["error"]
        switch (status, code) {
        case (503, "google-not-configured"): return .configuration
        case (507, "workspace-limit"): return .workspaceLimit
        case (507, "storage-limit"): return .storageLimit
        case (409, let code?) where code.hasPrefix("transfer-"): return .transfer(code)
        default: return .rejected(status)
        }
    }

    static func send(_ method: String, server: String, path: String, token: String? = nil,
                     query: [URLQueryItem] = [], body: Data? = nil,
                     view: DocumentViewRequest? = nil) async throws -> Data {
        try Task.checkCancellation()
        guard AppChannel.current.allows(server: server), let base = URL(string: server) else {
            throw AccountError.invalid
        }
        let url = base.appending(path: "v1/" + path)
        var request = URLRequest(url: query.isEmpty ? url : url.appending(queryItems: query))
        request.httpMethod = method
        if let view { request.setValue(view.rawValue, forHTTPHeaderField: "X-R6-View") }
        // Older clients only understand admin and guest in the profile.
        if path == "me" { request.setValue("1", forHTTPHeaderField: "X-R6-Organization-Roles") }
        if let profile = WorktreeProfile.current {
            guard let helper = profile.server, helper.isRunning else { throw AccountError.configuration }
            request.setValue(helper.token, forHTTPHeaderField: "X-R6-Worktree")
        }
        if let token {
            guard (1...4096).contains(token.utf8.count), token.utf8.allSatisfy({ (33...126).contains($0) })
            else { throw AccountError.authentication }
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        if let body {
            guard body.count <= 64 << 10 else { throw AccountError.size }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw AccountError.invalid }
        switch http.statusCode {
        case 401: throw AccountError.authentication
        case 404: throw AccountError.notFound
        case 200...299, 503, 507: break
        case 409 where path.hasSuffix("/transfers"): break
        default: throw AccountError.rejected(http.statusCode)
        }
        let data = try await read(bytes, response: response)
        if http.statusCode >= 400 { throw serverError(status: http.statusCode, data: data) }
        return data
    }

    // The image host never receives the app session or worktree headers.
    static func photo(_ picture: GoogleProfilePicture) async throws -> Data {
        let request = URLRequest(url: picture.url, timeoutInterval: 8)
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("image/") == true
        else { throw AccountError.invalid }
        return try await read(bytes, response: response)
    }

    private static func read(_ bytes: URLSession.AsyncBytes, response: URLResponse) async throws -> Data {
        guard response.expectedContentLength <= limit else { throw AccountError.size }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw AccountError.size }
            data.append(byte)
        }
        try Task.checkCancellation()
        return data
    }
}
