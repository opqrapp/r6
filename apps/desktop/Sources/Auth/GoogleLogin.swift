import AppKit
import CryptoKit
import Security

struct GoogleProfile: Codable, Equatable, Sendable {
    let name: String?
    let picture: String?
}

struct AccountCredentials: Codable, Sendable {
    let userID: String
    let sessionToken: String
    let expiresAt: Date
    let googleProfile: GoogleProfile?
}

struct GoogleLogin {
    struct Attempt: Decodable {
        let attemptID: String
        let clientID: String
        let nonce: String
        let expiresAt: Date
    }

    let state: String
    let verifier: String
    let challenge: String

    init() throws {
        state = try Self.random()
        verifier = try Self.random()
        challenge = Self.encode(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    private static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }

    private static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw AccountError.authentication
        }
        return encode(Data(bytes))
    }

    func browserURL(_ attempt: Attempt, redirectURI: String) throws -> URL {
        guard !attempt.attemptID.isEmpty, !attempt.nonce.isEmpty, !attempt.clientID.isEmpty,
              [attempt.attemptID, attempt.nonce, attempt.clientID].allSatisfy({ $0.utf8.count <= 1024 }),
              var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")
        else { throw AccountError.invalid }
        url.queryItems = [
            URLQueryItem(name: "client_id", value: attempt.clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "openid email profile"),
            URLQueryItem(name: "prompt", value: "select_account"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "nonce", value: attempt.nonce),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        guard let result = url.url else { throw AccountError.invalid }
        return result
    }

    @MainActor
    func authenticate(server: String) async throws -> AccountCredentials {
        let listener = try OAuthCallback(state: state)
        defer { listener.close() }
        let redirectURI = try await listener.start()
        let start = try JSONEncoder().encode(["redirectURI": redirectURI, "codeChallenge": challenge])
        let data = try await AccountHTTP.send("POST", server: server, path: "auth/google/start", body: start)
        let attempt = try AccountHTTP.decode(Attempt.self, from: data)
        try Task.checkCancellation()
        guard attempt.expiresAt > Date() else { throw AccountError.timeout }
        guard NSWorkspace.shared.open(try browserURL(attempt, redirectURI: redirectURI)) else {
            throw AccountError.browser
        }
        let code = try await listener.receive(until: attempt.expiresAt)
        let finish = try JSONEncoder().encode(["attemptID": attempt.attemptID, "code": code, "verifier": verifier])
        let result = try await AccountHTTP.send("POST", server: server, path: "auth/google/finish", body: finish)
        return try AccountHTTP.decode(AccountCredentials.self, from: result)
    }
}
