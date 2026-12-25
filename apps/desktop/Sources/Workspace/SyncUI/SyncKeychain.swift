import Foundation
import Security

/// A copied or moved package must not inherit permission to contact a server.
struct SyncKeychain {
    let account: String

    @MainActor
    init(store: WorkspaceStore, binding: SyncBinding) {
        self.init(url: store.url, localID: store.id, binding: binding)
    }

    init(url: URL, localID: String, binding: SyncBinding) {
        let directory = url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        let path = directory.appendingPathComponent(url.lastPathComponent).path
        account = SyncEvent.hash([path, localID, binding.server, binding.workspace].joined(separator: "\0"))
    }

    private var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.opqrapp.r6.workspace-sync",
         kSecAttrAccount as String: account]
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw WorkspaceIssue("키체인에서 동기화 토큰을 관리할 수 없습니다. 접근 권한을 확인하세요 (\(status)).")
        }
    }

    func read() throws -> String? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = result as? Data, let token = String(data: data, encoding: .utf8), !token.isEmpty else {
            throw WorkspaceIssue("키체인에 저장된 동기화 토큰을 읽을 수 없습니다.")
        }
        return token
    }

    func write(_ token: String) throws {
        let data = Data(token.utf8)
        var query = item
        query[kSecAttrLabel as String] = "r6 워크스페이스 동기화"
        query[kSecValueData as String] = data
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecDuplicateItem {
            try check(SecItemUpdate(item as CFDictionary, [kSecValueData as String: data] as CFDictionary))
        } else {
            try check(status)
        }
    }

    func remove() throws {
        let status = SecItemDelete(item as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }
}

extension SyncKeychain {
    var pauseKey: String { "r6.sync.paused." + account }

    @MainActor
    static func connect(_ endpoint: SyncEndpoint, to store: WorkspaceStore, publish: Bool) throws {
        let binding = endpoint.binding
        let key = SyncKeychain(store: store, binding: binding)
        let existing = try store.syncBinding()
        guard existing == nil || existing == binding else { throw SyncFailure.invalid }
        try key.write(endpoint.token)
        if existing == nil {
            do { try store.enableSync(server: binding.server, workspace: binding.workspace, publish: publish) }
            catch {
                try key.remove()
                throw error
            }
        }
        UserDefaults.standard.removeObject(forKey: key.pauseKey)
    }
}
