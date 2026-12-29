import AppKit
import CryptoKit

@MainActor
func checkAuth(_ documents: AuthDocumentController) async throws {
    try checkSyncServerSelection()
    try checkLockedDocuments(documents)
    try checkAccountDecoding()
    try await checkBrowserReturn()
    if CommandLine.arguments.contains("--sync-keychain") {
        try await checkAccountKeychain()
    }
}

@MainActor
private func checkLockedDocuments(_ documents: AuthDocumentController) throws {
    let type = "com.opqrapp.r6.outline"
    let url = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString + ".r6")
    func blocked(_ create: () throws -> NSDocument) throws {
        do {
            _ = try create()
            preconditionFailure("로그인 전에 단독 문서를 만들 수 없음")
        } catch CocoaError.userCancelled {}
    }
    try blocked { try documents.openUntitledDocumentAndDisplay(true) }
    try blocked { try documents.makeUntitledDocument(ofType: type) }
    try blocked { try documents.makeDocument(withContentsOf: url, ofType: type) }
    try blocked { try documents.makeDocument(for: nil, withContentsOf: url, ofType: type) }
    var cancelled = 0
    let completion: AuthDocumentController.Completion = { document, existing, error in
        precondition(document == nil && !existing && (error as? CocoaError)?.code == .userCancelled)
        cancelled += 1
    }
    documents.openDocument(withContentsOf: url, display: true, completionHandler: completion)
    documents.reopenDocument(for: nil, withContentsOf: url, display: true, completionHandler: completion)
    precondition(!documents.resumePending() && cancelled == 0 && documents.documents.isEmpty)
    documents.cancelPending()
    documents.cancelPending()
    precondition(cancelled == 2 && documents.documents.isEmpty)
    print("로그인 전 단독 문서 생성 차단, Finder·자동 복원 보류 및 취소 통과")
}

private func checkAccountDecoding() throws {
    let userID = UUID().uuidString
    let org = UUID().uuidString
    let profile = AccountProfile(userID: userID, email: "test@example.org", personalOrganizationID: org,
                                 organizations: [.init(id: org, name: "개인", role: "admin")])
    try profile.validate(userID: userID)
    do {
        try profile.validate(userID: UUID().uuidString)
        preconditionFailure("다른 계정의 프로필을 수락할 수 없음")
    } catch AccountError.invalid {}
    let attempt = Data(#"{"clientID":"id","attemptID":"id","nonce":"n","expiresAt":"2026-01-01T00:00:00Z"}"#.utf8)
    let result = try AccountHTTP.decode(GoogleLogin.Attempt.self, from: attempt)
    let data = Data(#"{"userID":"u","sessionToken":"t","expiresAt":"2026-01-01T00:00:00.123456Z"}"#.utf8)
    let credentials = try AccountHTTP.decode(AccountCredentials.self, from: data)
    precondition(credentials.expiresAt > result.expiresAt && credentials.googleProfile == nil)
    try checkGoogleProfile(profile)

    let capacity = Data(#"{"error":"workspace-limit"}"#.utf8)
    let storage = Data(#"{"error":"storage-limit"}"#.utf8)
    let google = Data(#"{"error":"google-not-configured"}"#.utf8)
    precondition(AccountHTTP.serverError(status: 507, data: capacity) == .workspaceLimit)
    precondition(AccountHTTP.serverError(status: 507, data: storage) == .storageLimit)
    precondition(AccountHTTP.serverError(status: 507, data: google) == .rejected(507))
    precondition(AccountHTTP.serverError(status: 507, data: Data()) == .rejected(507))
    precondition(AccountHTTP.serverError(status: 503, data: google) == .configuration)
    precondition(AccountHTTP.serverError(status: 503, data: capacity) == .rejected(503))
}

private func checkGoogleProfile(_ account: AccountProfile) throws {
    let response = Data("""
    {"userID":"\(account.userID)","sessionToken":"test","expiresAt":"2026-01-01T00:00:00Z",
     "googleProfile":{"name":"홍길동","picture":"https://example.invalid/avatar"}}
    """.utf8)
    let credentials = try AccountHTTP.decode(AccountCredentials.self, from: response)
    let expected = GoogleProfile(name: "홍길동", picture: "https://example.invalid/avatar")
    precondition(credentials.googleProfile == expected)
    let nameOnly = try AccountHTTP.decode(GoogleProfile.self, from: Data(#"{"name":"홍길동"}"#.utf8))
    precondition(nameOnly.name == expected.name && nameOnly.picture == nil)

    // Old Keychain records were encoded without a googleProfile key.
    for googleProfile in [expected, nil] {
        let saved = AccountCredentials(userID: account.userID, sessionToken: credentials.sessionToken,
                                       expiresAt: credentials.expiresAt, googleProfile: googleProfile)
        let data = try JSONEncoder().encode(SavedAccount(credentials: saved, profile: account))
        let restored = try JSONDecoder().decode(SavedAccount.self, from: data)
        try restored.validate(for: account.userID)
        precondition(restored.credentials.googleProfile == googleProfile)
    }
}

@MainActor
private func checkBrowserReturn() async throws {
    let login = try GoogleLogin()
    let next = try GoogleLogin()
    precondition(login.state != next.state && login.verifier != next.verifier && login.state != login.verifier)
    precondition(login.verifier.utf8.count == 43 && login.challenge.utf8.count == 43)
    let attempt = GoogleLogin.Attempt(attemptID: "id", clientID: "id", nonce: "n",
                                      expiresAt: Date().addingTimeInterval(10))
    let listener = try OAuthCallback(state: login.state)
    defer { listener.close() }
    let uri = try await listener.start()
    precondition(uri.hasPrefix("http://127.0.0.1:") && uri.hasSuffix("/callback"))
    let browser = try login.browserURL(attempt, redirectURI: uri)
    let items = URLComponents(url: browser, resolvingAgainstBaseURL: false)?.queryItems ?? []
    precondition(browser.scheme == "https" && browser.host == "accounts.google.com")
    precondition(items.contains(URLQueryItem(name: "code_challenge_method", value: "S256")))
    precondition(items.contains(URLQueryItem(name: "scope", value: "openid email profile")))
    precondition(!browser.absoluteString.contains(login.verifier))
    precondition(AuthSession.connectionLost(URLError(.notConnectedToInternet)))
    precondition(!AuthSession.connectionLost(URLError(.serverCertificateUntrusted)))
    let request = "GET /callback?state=s&code=one&code=two HTTP/1.1\r\nHost: 127.0.0.1:1234"
    precondition(OAuthCallback.parse(request, port: 1234, state: "s") == nil)
    let denied = "GET /callback?state=s&error=access_denied HTTP/1.1\r\nHost: 127.0.0.1:1234"
    precondition(OAuthCallback.parse(denied, port: 4321, state: "s") == nil)
    guard case .failure(let error) = OAuthCallback.parse(denied, port: 1234, state: "s"),
          error is CancellationError else { throw AccountError.invalid }

    let simulatedBrowser = Task {
        let client = URLSession(configuration: .ephemeral)
        defer { client.invalidateAndCancel() }
        for (state, status) in [(next.state, 400), (login.state, 200)] {
            guard let url = URL(string: uri + "?state=" + state + "&code=4%2Ftest") else { throw AccountError.invalid }
            let (_, response) = try await client.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == status else { throw AccountError.invalid }
        }
    }
    let code = try await listener.receive(until: attempt.expiresAt)
    try await simulatedBrowser.value
    precondition(code == "4/test")
    let cancelled = try OAuthCallback(state: next.state)
    _ = try await cancelled.start()
    let waiting = Task { try await cancelled.receive(until: attempt.expiresAt) }
    waiting.cancel()
    do {
        _ = try await waiting.value
        preconditionFailure("취소한 로그인이 성공할 수 없음")
    } catch is CancellationError {}
    cancelled.close()
    print("Google 로그인 요청, 임시 루프백, 잘못된 state 거부와 취소 통과")
}

private func checkAccountKeychain() async throws {
    let keychain = AuthKeychain(server: "https://" + UUID().uuidString + ".invalid")
    let user = UUID().uuidString
    let org = UUID().uuidString
    let profile = AccountProfile(userID: user, email: "test@example.org", personalOrganizationID: org,
                                 organizations: [.init(id: org, name: "개인", role: "admin")])
    do {
        for googleProfile in [GoogleProfile(name: "김하늘", picture: nil), nil] {
            let credentials = AccountCredentials(userID: user, sessionToken: UUID().uuidString,
                                                 expiresAt: Date().addingTimeInterval(60), googleProfile: googleProfile)
            try await keychain.save(SavedAccount(credentials: credentials, profile: profile))
            guard let result = try await keychain.read(user), result.profile == profile,
                  result.credentials.sessionToken == credentials.sessionToken,
                  result.credentials.googleProfile == googleProfile,
                  try await keychain.read(UUID().uuidString) == nil else { throw AccountError.invalid }
        }
    } catch {
        try await keychain.remove(user)
        throw error
    }
    try await keychain.remove(user)
    guard try await keychain.read(user) == nil else { throw AccountError.invalid }
    print("로그인 키체인 저장·교체·계정 분리·삭제 통과")
}
