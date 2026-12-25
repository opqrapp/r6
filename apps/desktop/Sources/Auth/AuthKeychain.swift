import Foundation
import Security

struct SavedAccount: Codable, Sendable {
    let credentials: AccountCredentials
    let profile: AccountProfile

    func validate(for userID: String) throws {
        guard credentials.userID == userID, (1...4096).contains(credentials.sessionToken.utf8.count),
              credentials.sessionToken.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw AccountError.authentication
        }
        try profile.validate(userID: userID)
    }
}

/// A single item keeps the token, its expiry and the last confirmed memberships together.
actor AuthKeychain {
    private let service: String

    init(server: String) {
        service = (Bundle.main.bundleIdentifier ?? "com.opqrapp.r6.tests") + ".account." + server
    }

    private func item(_ userID: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: userID]
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw WorkspaceIssue("키체인에서 계정 정보를 관리할 수 없습니다. 접근 권한을 확인하세요 (\(status)).")
        }
    }

    func read(_ userID: String) throws -> SavedAccount? {
        var query = item(userID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = result as? Data, data.count <= AccountHTTP.limit,
              let saved = try? JSONDecoder().decode(SavedAccount.self, from: data)
        else { throw AccountError.authentication }
        try saved.validate(for: userID)
        return saved
    }

    func save(_ account: SavedAccount) throws {
        let userID = account.credentials.userID
        try account.validate(for: userID)
        let data = try JSONEncoder().encode(account)
        guard data.count <= AccountHTTP.limit else { throw AccountError.size }
        var query = item(userID)
        query[kSecAttrLabel as String] = AppChannel.current.name + " 로그인"
        query[kSecValueData as String] = data
        try Task.checkCancellation()
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let update = [kSecValueData as String: data]
            try check(SecItemUpdate(item(userID) as CFDictionary, update as CFDictionary))
        } else {
            try check(status)
        }
    }

    func remove(_ userID: String) throws {
        let status = SecItemDelete(item(userID) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }
}
