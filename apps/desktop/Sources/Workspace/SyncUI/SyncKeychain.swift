import Foundation
import Security

extension SyncCredentials {
    // Neither token can contain a newline. One Keychain item keeps rotations atomic
    // and a single line remains compatible with the original r6 token format.
    var keychainData: Data {
        Data([token, vmToken].compactMap { $0 }.joined(separator: "\n").utf8)
    }

    init(keychainData: Data) throws {
        guard keychainData.count <= Self.maxTokenBytes + Self.maxVMTokenBytes + 1,
              let value = String(data: keychainData, encoding: .utf8) else {
            throw SyncFailure.authentication
        }
        let lines = value.components(separatedBy: "\n")
        guard lines.count <= 2 else { throw SyncFailure.authentication }
        try self.init(token: lines[0], vmToken: lines.count == 2 ? lines[1] : nil)
    }
}

/// Persistent credentials belong to one package location. A worktree uses only its own live server.
struct SyncKeychain {
    let account: String
    private let server: String

    @MainActor
    init(store: WorkspaceStore, binding: SyncBinding) {
        self.init(url: store.url, localID: store.id, binding: binding)
    }

    init(url: URL, localID: String, binding: SyncBinding) {
        server = binding.server
        let directory = url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        let path = directory.appendingPathComponent(url.lastPathComponent).path
        account = SyncEvent.hash([path, localID, binding.server, binding.workspace].joined(separator: "\0"))
    }

    private var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "com.opqrapp.r6.tests") + ".workspace-sync",
         kSecAttrAccount as String: account]
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw WorkspaceIssue("키체인에서 동기화 토큰을 관리할 수 없습니다. 접근 권한을 확인하세요 (\(status)).")
        }
    }

    func read() throws -> SyncCredentials? {
        if let profile = WorktreeProfile.current {
            guard profile.isSync, server == AppChannel.current.server else { return nil }
            return profile.credentials
        }
        return try readData().map(SyncCredentials.init(keychainData:))
    }

    private func readData() throws -> Data? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = result as? Data else {
            throw WorkspaceIssue("키체인에 저장된 동기화 토큰을 읽을 수 없습니다.")
        }
        return data
    }

    func replace(_ credentials: SyncCredentials?, committing commit: () throws -> Void) throws {
        if WorktreeProfile.current != nil {
            guard let active = try read(), credentials == nil || credentials == active else {
                throw SyncFailure.authentication
            }
            return try commit()
        }
        let previous = try readData()
        try write(credentials?.keychainData)
        do { try commit() }
        catch {
            try write(previous)
            throw error
        }
    }

    private func write(_ data: Data?) throws {
        guard let data else { return try remove() }
        var query = item
        query[kSecAttrLabel as String] = AppChannel.current.name + " 워크스페이스 동기화"
        query[kSecValueData as String] = data
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecDuplicateItem {
            try check(SecItemUpdate(item as CFDictionary, [kSecValueData as String: data] as CFDictionary))
        } else {
            try check(status)
        }
    }

    func remove() throws {
        guard WorktreeProfile.current == nil else { return }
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
        try key.replace(endpoint.credentials) {
            if existing == nil {
                try store.enableSync(server: binding.server, workspace: binding.workspace, publish: publish)
            }
        }
        UserDefaults.standard.removeObject(forKey: key.pauseKey)
    }
}
