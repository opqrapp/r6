import Foundation

struct WorkspaceCopy: Codable, Equatable {
    let name: String
    let path: String
    let localID: String
    let organizationID: String
    let requestID: String
    var remoteID: String?
    var isDefault: Bool?
    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
}

struct OpenWorkspace {
    let store: WorkspaceStore
    let lease: WorkspaceLease
    let binding: SyncBinding
}

/// A per-account index records locations and pending registrations. The server grants access.
@MainActor
final class WorkspaceLibrary {
    let api: AccountAPI
    private(set) var profile: AccountProfile
    private let root: URL
    private let deniedKey: String
    private var denied: Set<String> {
        didSet {
            if denied != oldValue { UserDefaults.standard.set(Array(denied), forKey: deniedKey) }
        }
    }
    private var index: URL { root.appending(component: "copies.json") }
    private var items: [WorkspaceCopy] = []
    private(set) var available: [AccountWorkspace] = []
    private(set) var offline: Bool

    init(api: AccountAPI, profile: AccountProfile, offline: Bool,
         applicationSupport: URL = .applicationSupportDirectory) throws {
        try profile.validate(userID: api.userID)
        self.api = api
        self.profile = profile
        self.offline = offline
        let base = WorktreeProfile.current?.workspaceDirectory ?? applicationSupport
            .appending(component: AppChannel.current.bundleIdentifier).appending(component: "Workspaces")
        let account = SyncEvent.hash(api.server + "\0" + api.userID)
        deniedKey = "r6.deniedWorkspaces." + account
        denied = Set(UserDefaults.standard.stringArray(forKey: deniedKey) ?? [])
        root = base.appending(component: account, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        if FileManager.default.fileExists(atPath: index.path) {
            let size = try index.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let size, size <= 16 << 20 else { throw AccountError.size }
            items = try JSONDecoder().decode([WorkspaceCopy].self, from: Data(contentsOf: index))
        }
    }

    var copies: [WorkspaceCopy] {
        let allowed = Set(profile.organizations.map(\.id))
        return items.filter { copy in
            allowed.contains(copy.organizationID) && !denied.contains(copy.remoteID ?? "") &&
                FileManager.default.fileExists(atPath: copy.path)
        }
    }

    func destination(_ name: String) throws -> URL {
        let folder = root.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let base = name.utf8.count <= 180 && !name.hasPrefix(".") && !name.contains("/") && !name.contains(":")
            ? name : "워크스페이스"
        return folder.appending(component: base + ".r6workspace", directoryHint: .isDirectory)
    }

    func remember(_ item: WorkspaceCopy) throws {
        try Task.checkCancellation()
        var updated = items.filter { $0.path != item.path }
        if item.isDefault == true {
            for index in updated.indices { updated[index].isDefault = nil }
        }
        updated.insert(item, at: 0)
        let data = try JSONEncoder().encode(updated)
        guard data.count <= 16 << 20 else { throw AccountError.size }
        try data.write(to: index, options: .atomic)
        items = updated
    }

    func openDefault() async throws -> OpenWorkspace {
        let org = profile.personalOrganizationID
        guard !org.isEmpty else { throw AccountError.notFound }
        let cached = copies.first { $0.isDefault == true && $0.organizationID == org && $0.remoteID != nil }
        if offline, let cached { return try await resume(cached) }

        let remote: AccountWorkspace
        do {
            remote = try await api.defaultWorkspace(organizationID: org)
            try Task.checkCancellation()
            offline = false
            denied.remove(remote.id)
        } catch let error as URLError where AuthSession.connectionLost(error) {
            guard let cached else { throw error }
            offline = true
            return try await resume(cached)
        } catch AccountError.notFound, AccountError.rejected(403) {
            if let id = cached?.remoteID { revoke(id) }
            throw AccountError.notFound
        }

        // A separately downloaded copy for conflict recovery must not replace the primary copy.
        let existing = cached?.remoteID == remote.id ? cached : copies.first {
            $0.organizationID == org && $0.remoteID == remote.id
        }
        if let existing {
            return try await open(existing.url, asDefault: remote, confirm: { _ in false })
        }

        let target = try binding(for: remote)
        let url = try destination(remote.name)
        if target.account?.localOnly == true {
            let store = try WorkspaceStore(url: url, create: true)
            _ = try store.create(.document, name: "제목 없음", parent: nil)
            try store.enableSync(server: api.server, workspace: remote.id, publish: true, account: target.account)
        } else {
            guard remote.published else { throw AccountError.invalid }
            try await SyncDownload.save(SyncEndpoint(api: api, binding: target), to: url)
        }
        return try await open(url, asDefault: remote, confirm: { _ in true })
    }

    func refresh() async throws {
        do {
            let current = try await api.me()
            try Task.checkCancellation()
            profile = current
            available = []
            let remote = try await api.workspaces()
            try Task.checkCancellation()
            let allowed = Set(current.organizations.map(\.id))
            available = remote.filter { allowed.contains($0.organizationID) }
            denied.subtract(available.map(\.id))
            offline = false
        } catch let error as URLError where AuthSession.connectionLost(error) {
            try Task.checkCancellation()
            offline = true
            available = []
        }
    }

    func binding(for workspace: AccountWorkspace) throws -> SyncBinding {
        guard profile.organizations.contains(where: { $0.id == workspace.organizationID }) else {
            throw AccountError.notFound
        }
        let account = WorkspaceAccount(userID: api.userID, organizationID: workspace.organizationID,
                                       localOnly: WorktreeProfile.current?.isSync == false)
        return SyncBinding(server: api.server, workspace: workspace.id, account: account)
    }

    // Keep pending edits on disk, but never use a previously rejected copy as an offline fallback.
    func revoke(_ id: String) {
        available.removeAll { $0.id == id }
        if items.contains(where: { $0.remoteID == id }) { denied.insert(id) }
    }

    func verifiedWorkspace(_ id: String) async throws -> AccountWorkspace {
        do {
            let remote = try await api.workspace(id)
            try Task.checkCancellation()
            _ = try binding(for: remote)
            denied.remove(id)
            return remote
        } catch AccountError.notFound, AccountError.rejected(403) {
            try Task.checkCancellation()
            revoke(id)
            throw AccountError.notFound
        }
    }

    func download(_ workspace: AccountWorkspace, to url: URL) async throws -> OpenWorkspace {
        let endpoint = try SyncEndpoint(api: api, binding: binding(for: workspace))
        try await SyncDownload.save(endpoint, to: url)
        try Task.checkCancellation()
        return try await open(url, confirm: { _ in true })
    }

    func resume(_ item: WorkspaceCopy) async throws -> OpenWorkspace {
        guard item.remoteID == nil else { return try await open(item.url, confirm: { _ in false }) }
        let lease = try WorkspaceLease(url: item.url)
        let registered = try await api.register(organizationID: item.organizationID,
                                                name: item.name, requestID: item.requestID)
        try Task.checkCancellation()
        let target = try binding(for: registered)
        let previous = try WorkspaceStore.connection(at: item.url)
        guard previous == target || (previous == nil && !registered.published) else {
            throw WorkspaceStoreError.conflict
        }
        let store = try WorkspaceStore(url: item.url, create: false)
        guard store.id == item.localID else { throw WorkspaceStoreError.conflict }
        try store.enableSync(server: target.server, workspace: registered.id, publish: true, account: target.account)
        var finished = item
        finished.remoteID = registered.id
        try remember(finished)
        return OpenWorkspace(store: store, lease: lease, binding: target)
    }
}
