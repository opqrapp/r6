import Foundation

/// A per-account index records locations and pending registrations. The server grants access.
@MainActor
final class WorkspaceLibrary {
    let api: AccountAPI
    private(set) var profile: AccountProfile
    var invitations: [OrganizationInvitation] = []
    var invitationFocus: InvitationFocus = .badge
    private let storage: AppStorage
    private let root: URL
    private let deniedKey: String
    private var denied: Set<String> {
        didSet {
            if denied != oldValue { UserDefaults.standard.set(Array(denied), forKey: deniedKey) }
        }
    }
    private var index: URL { root.appending(component: "copies.json") }
    private var items: [WorkspaceCopy] = []
    private var opening = Set<String>()
    // A permission change from a live window takes precedence over an older catalog read.
    private(set) var accessRevision: UInt64 = 0
    let workspaceChecks = WorkspaceAccessChecks()
    private(set) var available: [AccountWorkspace] = []
    private(set) var trash: [AccountWorkspace] = []
    private(set) var offline: Bool
    private(set) var lastCatalogCheck = -TimeInterval.infinity
    var onMembershipLoss: ((Set<String>) -> Void)?
    var onMembershipRefresh: ((WorkspaceLibrary) throws -> Void)?
    var onAccessChange: ((String, CollaborationAccess) -> Void)?

    init(api: AccountAPI, profile: AccountProfile, offline: Bool,
         applicationSupport: URL = .applicationSupportDirectory) throws {
        try profile.validate(userID: api.userID)
        self.api = api
        self.profile = profile
        self.offline = offline
        storage = AppStorage(applicationSupport: applicationSupport)
        let base = try storage.directory(.workspaces)
        let account = SyncEvent.hash(api.server + "\0" + api.userID)
        deniedKey = "r6.deniedWorkspaces." + account
        denied = Set(UserDefaults.standard.stringArray(forKey: deniedKey) ?? [])
        root = try AppStorage.prepare(base.appending(component: account, directoryHint: .isDirectory))
        try checkIndex()
        if FileManager.default.fileExists(atPath: index.path) {
            let size = try index.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let size, size <= 16 << 20 else { throw AccountError.size }
            items = try JSONDecoder().decode([WorkspaceCopy].self, from: Data(contentsOf: index))
            // Older indexes identified the default copy but never marked its comparison copies.
            if let id = items.first(where: { $0.isDefault == true })?.remoteID {
                for i in items.indices where items[i].remoteID == id && items[i].isRecovery == nil {
                    items[i].isRecovery = items[i].isDefault != true
                }
            }
        }
    }

    private func checkIndex() throws {
        try storage.check(index, in: .workspaces)
        if FileManager.default.fileExists(atPath: index.path) {
            guard try index.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw WorkspaceIssue("워크스페이스 목록 파일을 확인해 주세요.")
            }
        }
    }

    func checkLocation(_ item: WorkspaceCopy) throws {
        guard item.path.hasPrefix("/"), !item.path.utf8.contains(0) else { throw WorkspaceStoreError.corrupt }
        try storage.check(item.url, in: .workspaces)
    }

    var copies: [WorkspaceCopy] {
        let groups = profile.organizationsByID
        // Preserve inaccessible records and pending registrations on disk.
        return items.filter { copy in
            groups[copy.organizationID]?.allowsWorkspace(copy.access) == true &&
                !denied.contains(copy.remoteID ?? "") &&
                (try? checkLocation(copy)) != nil &&
                FileManager.default.fileExists(atPath: copy.path)
        }
    }

    func destination(_ name: String) throws -> URL {
        let folder = root.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try storage.check(folder, in: .workspaces)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let base = name.utf8.count <= 180 && Self.isValidName(name) && name.fitsLocalFilename ? name : "워크스페이스"
        return folder.appending(component: base + ".r6workspace", directoryHint: .isDirectory)
    }

    func remember(_ item: WorkspaceCopy) throws {
        try Task.checkCancellation()
        try checkLocation(item)
        var updated = items.filter { $0.path != item.path }
        if item.isDefault == true {
            for index in updated.indices { updated[index].isDefault = nil }
        }
        updated.insert(item, at: 0)
        try saveIndex(updated)
    }

    private func saveIndex(_ updated: [WorkspaceCopy]) throws {
        try checkIndex()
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
            $0.organizationID == org && $0.remoteID == remote.id && $0.isRecovery != true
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

    private func refreshProfile(at revision: UInt64) async throws -> Bool {
        let current = try await api.me()
        try Task.checkCancellation()
        guard revision == accessRevision else { return false }
        try await applyProfile(current)
        try Task.checkCancellation()
        return revision == accessRevision
    }

    func refresh(onCacheFailure: (Error) throws -> Void = { throw $0 }) async throws {
        lastCatalogCheck = ProcessInfo.processInfo.systemUptime
        let revision = accessRevision
        do {
            guard try await refreshProfile(at: revision) else { return }
            var groups = profile.organizationsByID
            let earlier = workspaceChecks.latest
            let remote = try await api.workspaces()
            try Task.checkCancellation()
            guard revision == accessRevision else { return }
            func allowed(_ space: AccountWorkspace) -> Bool {
                groups[space.organizationID]?.allowsWorkspace(space.access) == true
            }
            let deleted: [AccountWorkspace]
            do { deleted = try await api.workspaces(trash: true) }
            catch AccountError.rejected(400) where remote.allSatisfy({ $0.revision == nil }) {
                // Older servers reject the trash query.
                deleted = []
            }
            try Task.checkCancellation()
            guard revision == accessRevision else { return }
            // A new membership, invitation or restore may already be visible in either list.
            if remote.contains(where: { !allowed($0) }) || deleted.contains(where: { !allowed($0) }) {
                guard try await refreshProfile(at: revision) else { return }
                groups = profile.organizationsByID
            }
            // A workspace detail request may still be in flight with the previous grant.
            accessRevision += 1
            trash = deleted.filter { allowed($0) }
            let removed = Set(trash.map(\.id))
            denied.formUnion(items.compactMap(\.remoteID).filter { removed.contains($0) })
            available = remote.filter { allowed($0) && !removed.contains($0.id) }
            let visible = Set(available.map(\.id))
            workspaceChecks.confirm(visible, through: earlier)
            for item in items where item.access?.role == .viewer || item.access?.role == .editor {
                if let id = item.remoteID, !visible.contains(id) { denied.insert(id) }
            }
            denied.subtract(visible)
            offline = false
            do { try cacheNames() }
            catch { try onCacheFailure(error) }
        } catch let error as URLError where AuthSession.connectionLost(error) {
            try Task.checkCancellation()
            offline = true
            available = []
            trash = []
        }
    }

    private func cacheNames() throws {
        let spaces = Dictionary(uniqueKeysWithValues: available.map { ($0.id, $0) })
        var updated = items
        for index in updated.indices {
            guard let id = updated[index].remoteID, let space = spaces[id] else { continue }
            updated[index].name = space.name
            updated[index].access = space.access
        }
        try saveCachedCopies(updated)
    }

    func changeAccess(_ access: CollaborationAccess, for id: String) throws {
        accessRevision += 1
        if let index = available.firstIndex(where: { $0.id == id }) {
            available[index].role = access.role
            available[index].inherited = access.inherited
        }
        var updated = items
        for index in updated.indices where updated[index].remoteID == id {
            updated[index].access = access
        }
        // Paused windows have no presence updates. Apply the grant even if persistence fails.
        defer { onAccessChange?(id, access) }
        try saveCachedCopies(updated)
    }

    private func saveCachedCopies(_ updated: [WorkspaceCopy]) throws {
        assert(updated.count == items.count)
        guard updated != items else { return }
        do { try saveIndex(updated) }
        catch {
            // Keep the drafts, but never fall back to a stale grant after a failed write.
            denied.formUnion(zip(items, updated).compactMap { old, new in
                assert(old.path == new.path)
                return old.access != new.access ? old.remoteID : nil
            })
            throw error
        }
    }

    func rename(_ remote: AccountWorkspace, to name: String) async throws {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidName(title) else { throw WorkspaceStoreError.invalidEntry }
        try await change(remote, name: title)
    }

    func moveToTrash(_ remote: AccountWorkspace) async throws {
        guard remote.isDefault != true else { throw WorkspaceIssue("기본 워크스페이스는 삭제할 수 없습니다.") }
        try await change(remote, deleted: true)
    }

    func restore(_ remote: AccountWorkspace) async throws {
        try await change(remote, deleted: false)
    }

    private func change(_ remote: AccountWorkspace, name: String? = nil, deleted: Bool? = nil) async throws {
        guard !offline, (deleted == false ? trash : available).contains(remote) else { throw AccountError.notFound }
        let changed: AccountWorkspace
        do { changed = try await api.updateWorkspace(remote, name: name, deleted: deleted) }
        catch AccountError.rejected(409) {
            throw WorkspaceIssue("기본 워크스페이스이거나 다른 기기에서 변경되었습니다. 목록을 다시 열어 확인하세요.")
        }
        try Task.checkCancellation()
        if changed.deleted == true {
            revoke(changed.id)
            trash.append(changed)
        } else {
            denied.remove(changed.id)
            trash.removeAll { $0.id == changed.id }
            if let index = available.firstIndex(where: { $0.id == changed.id }) {
                available[index] = changed
            } else {
                available.append(changed)
            }
            try cacheNames()
        }
    }

    // Keep pending edits on disk, but never use a previously rejected copy as an offline fallback.
    func revoke(_ id: String) {
        accessRevision += 1
        available.removeAll { $0.id == id }
        if items.contains(where: { $0.remoteID == id }) { denied.insert(id) }
    }

    private func applyProfile(_ current: AccountProfile) async throws {
        let groups = current.organizationsByID
        let lost = Set(profile.organizations.compactMap { old -> String? in
            guard let group = groups[old.id] else { return old.id }
            return old.role != "guest" && group.role != old.role ? old.id : nil
        })
        profile = current
        available.removeAll { groups[$0.organizationID]?.allowsWorkspace($0.access) != true }
        trash.removeAll { groups[$0.organizationID]?.allowsWorkspace($0.access) != true }
        // A confirmed loss takes effect even if Keychain or the next catalog page fails.
        let ids = Set(items.filter { lost.contains($0.organizationID) }.compactMap(\.remoteID))
        denied.formUnion(ids)
        let checks = ids.map { ($0, workspaceChecks.begin($0)) }
        // Closing the last editor can cancel this task. Let the session persist the change first.
        defer {
            // Another window can confirm a new grant even if caching it offline fails.
            let remaining = Set(checks.compactMap { id, check in
                workspaceChecks.finish(check) ? id : nil
            })
            if !lost.isEmpty && (ids.isEmpty || !remaining.isEmpty) { onMembershipLoss?(remaining) }
        }
        try await api.onProfile?(api, current)
    }

    // The write succeeded. A dropped connection before the next /me must not revive old access.
    func recordMembership(_ group: AccountOrganization, joined: Bool) async throws {
        guard group.id != profile.personalOrganizationID else { throw AccountError.invalid }
        accessRevision += 1
        var groups = profile.organizations.filter { $0.id != group.id }
        if joined { groups.append(group) }
        let next = AccountProfile(userID: profile.userID, email: profile.email,
                                  personalOrganizationID: profile.personalOrganizationID, organizations: groups)
        assert(next.organizations.contains(where: { $0.id == group.id }) == joined)
        try await applyProfile(next)
    }

    func refreshForAccessCheck() async throws {
        var cacheFailure: Error?
        try await refresh(onCacheFailure: { cacheFailure = $0 })
        try Task.checkCancellation()
        // Even a rejected link can confirm changes for other, paused windows.
        try onMembershipRefresh?(self)
        if let cacheFailure { throw cacheFailure }
    }

    func verifiedWorkspace(_ id: String, restoreAccess: Bool = true) async throws -> AccountWorkspace {
        let revision = accessRevision
        let check = workspaceChecks.begin(id)
        defer { workspaceChecks.finish(check) }
        do {
            let remote = try await api.workspace(id)
            try Task.checkCancellation()
            // An invitation can turn into membership while the guest still has the old sidebar.
            let joining = remote.inherited == true && profile.organizationsByID[remote.organizationID]?.role == "guest"
            if joining {
                try await refreshForAccessCheck()
                guard !offline else { throw URLError(.notConnectedToInternet) }
            }
            if revision != accessRevision {
                guard !denied.contains(id), available.first(where: { $0.id == id })?.access == remote.access else {
                    throw CancellationError()
                }
            }
            _ = try binding(for: remote)
            // All copies, including recovery copies, share the same server grant.
            if let grant = remote.access,
               available.contains(where: { $0.id == id && $0.access != grant }) ||
               items.contains(where: { $0.remoteID == id && $0.access != grant }) {
                try changeAccess(grant, for: id)
            }
            // A preview response may arrive after a newer revocation.
            if restoreAccess {
                // Confirming the same role also supersedes any earlier presence response.
                accessRevision += 1
                denied.remove(id)
                workspaceChecks.confirm([id], through: check)
            }
            return remote
        } catch AccountError.notFound, AccountError.rejected(403) {
            try Task.checkCancellation()
            guard workspaceChecks.isCurrent(check) else { throw CancellationError() }
            revoke(id)
            throw AccountError.notFound
        }
    }

    func openChoice(_ choice: WorkspaceChoice) async throws -> OpenWorkspace {
        try Task.checkCancellation()
        guard opening.insert(choice.id).inserted else { throw SyncFailure.busy }
        defer { opening.remove(choice.id) }
        let current = try currentChoice(choice)
        if let copy = current.copy {
            guard copy.remoteID != nil || !offline else { throw WorkspaceIssue("연결 후 등록을 다시 시도하세요.") }
            return try await resume(copy)
        }
        guard current.remote?.published == true, !offline else {
            throw WorkspaceIssue("이 Mac에서 열 수 있는 사본이 없습니다.")
        }
        let remote = try await verifiedWorkspace(current.id)
        guard remote.organizationID == current.organizationID, remote.published else { throw AccountError.notFound }
        return try await download(remote, to: destination(remote.name), asRecovery: false)
    }
}
