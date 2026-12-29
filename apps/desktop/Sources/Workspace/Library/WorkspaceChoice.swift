import Foundation

struct WorkspaceCopy: Codable, Equatable {
    var name: String
    let path: String
    let localID: String
    let organizationID: String
    let requestID: String
    var remoteID: String?
    var isDefault: Bool?
    var isRecovery: Bool?
    var access: CollaborationAccess?
    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
}

struct WorkspaceChoice {
    let id: String
    let name: String
    let organizationID: String
    let remote: AccountWorkspace?
    let copy: WorkspaceCopy?
    let isDefault: Bool
}

extension WorkspaceLibrary {
    // The server lists published spaces. Pending registrations and unsent first edits
    // must remain reachable even before a matching catalog row appears.
    var choices: [WorkspaceChoice] {
        let local = copies.filter { $0.isRecovery != true }
        var byID = [String: WorkspaceCopy]()
        for item in local {
            guard let id = item.remoteID else { continue }
            if item.isDefault == true || byID[id] == nil { byID[id] = item }
        }
        var result = available.map { remote in
            let localCopy = byID.removeValue(forKey: remote.id)
            let item = localCopy?.organizationID == remote.organizationID ? localCopy : nil
            return WorkspaceChoice(id: remote.id, name: remote.name, organizationID: remote.organizationID, remote: remote,
                                   copy: item, isDefault: remote.isDefault ?? (item?.isDefault == true))
        }
        for item in local {
            if let id = item.remoteID, byID[id] != item { continue }
            result.append(WorkspaceChoice(id: item.remoteID ?? item.requestID, name: item.name,
                                          organizationID: item.organizationID, remote: nil,
                                          copy: item, isDefault: item.isDefault == true))
        }
        return result
    }

    func displayName(for url: URL) -> String? {
        guard let root = try? WorkspaceStore.packageRoot(at: url),
              let copy = copies.first(where: { $0.path == root.path }) else { return nil }
        return copy.isRecovery == true ? copy.name + " (비교용 사본)" : copy.name
    }
}

extension WorkspaceLibrary {
    // A captured sidebar row may predate a catalog refresh or a first download.
    func currentChoice(_ choice: WorkspaceChoice) throws -> WorkspaceChoice {
        guard let current = choices.first(where: { $0.id == choice.id && $0.organizationID == choice.organizationID })
        else { throw AccountError.notFound }
        return current
    }

    func previewEntries(_ choice: WorkspaceChoice, opened: WorkspaceStore?) async throws -> [WorkspaceEntry] {
        let current = try currentChoice(choice)
        if let copy = current.copy {
            guard let id = copy.remoteID else { throw WorkspaceIssue("등록 대기 중 · 메뉴에서 다시 시도하세요.") }
            if opened == nil && !offline {
                let remote = try await verifiedWorkspace(id, restoreAccess: false)
                guard remote.organizationID == copy.organizationID else { throw AccountError.notFound }
            }
            // The metadata check opens a separate connection to the same package.
            await opened?.waitForPendingWrite()
            try Task.checkCancellation()
            guard try currentChoice(choice).copy?.localID == copy.localID else { throw AccountError.notFound }
            return try snapshot(copy, opened: opened)
        }

        guard !offline, let remote = current.remote, remote.published else {
            throw WorkspaceIssue("이 Mac에서 열 수 있는 사본이 없습니다.")
        }
        let endpoint = try SyncEndpoint(api: api, binding: binding(for: remote))
        do {
            let entries = try await endpoint.previewEntries()
            try Task.checkCancellation()
            _ = try currentChoice(choice)
            return entries
        } catch SyncFailure.authentication {
            api.onUnauthorized?(api)
            throw AccountError.authentication
        } catch SyncFailure.rejected(404) {
            // Older servers lack the metadata endpoint. An explicit open still downloads the package.
            _ = try await verifiedWorkspace(remote.id, restoreAccess: false)
            throw WorkspaceIssue("메뉴에서 워크스페이스를 먼저 여세요.")
        }
    }

    private func snapshot(_ copy: WorkspaceCopy, opened: WorkspaceStore?) throws -> [WorkspaceEntry] {
        guard let id = copy.remoteID,
              let binding = try WorkspaceStore.connection(at: copy.url), binding.workspace == id,
              binding.server == api.server, binding.account?.userID == api.userID,
              binding.account?.organizationID == copy.organizationID,
              binding.account?.localOnly == (WorktreeProfile.current?.isSync == false) else {
            throw AccountError.notFound
        }
        // A preview never holds the editor's exclusive package lease.
        let store = try opened ?? WorkspaceStore(url: copy.url, create: false)
        return try store.db.transaction(write: false) {
            guard store.url.path == copy.path, store.id == copy.localID,
                  try WorkspaceStore.readBinding(store.db) == binding else { throw WorkspaceStoreError.conflict }
            let entries = try store.entries()
            guard copy.isRecovery != true, copy.organizationID == profile.personalOrganizationID else { return entries }
            return try WorkspaceStore.mergingDrafts(store.draftEntries(among: entries), into: entries)
        }
    }
}
