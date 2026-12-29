import Foundation

/// A preview may not have a package yet. Resolve it without activating its tab,
/// and keep the lease alive throughout the user's review.
@MainActor
struct TransferWorkspace {
    let choice: WorkspaceChoice
    let space: PaneWorkspace
    let group: AccountOrganization
    let endpoint: SyncEndpoint?

    var id: String { choice.id }
    var store: WorkspaceStore { space.store }

    static func open(_ choice: WorkspaceChoice, app: WorkspaceApplication,
                     library: WorkspaceLibrary) async throws -> Self {
        let current = try library.currentChoice(choice)
        guard choice.copy?.isRecovery != true, current.copy?.isRecovery != true,
              choice.copy == nil || choice.copy?.localID == current.copy?.localID,
              !library.offline else { throw AccountError.notFound }
        let remote = try await library.verifiedWorkspace(choice.id)
        guard let group = library.profile.organizationsByID[choice.organizationID],
              group.role != "guest", remote.organizationID == group.id,
              group.allowsWorkspace(remote.access), remote.documentID == nil,
              remote.access?.canOrganize != false else {
            throw WorkspaceIssue("두 워크스페이스의 멤버만 이동하거나 복사할 수 있어요.")
        }
        let space = try await app.documentSpace(current, library: library)
        let resolved = try library.currentChoice(choice)
        guard resolved.name == remote.name, resolved.copy?.localID == space.store.id else {
            throw WorkspaceIssue("워크스페이스가 바뀌었어요. 다시 선택하세요.")
        }
        let endpoint = try space.sync.binding.map {
            try SyncEndpoint(api: library.api, binding: $0, accessChecks: library.workspaceChecks)
        }
        let side = Self(choice: resolved, space: space, group: group, endpoint: endpoint)
        try side.check(library)
        return side
    }

    func check(_ library: WorkspaceLibrary) throws {
        let latest = try library.currentChoice(choice)
        guard space.lease != nil, space.remoteID == id, !library.offline,
              latest.name == choice.name, latest.copy?.localID == store.id,
              latest.copy?.isRecovery != true, library.profile.organizationsByID[group.id] == group,
              !space.sync.paused, space.access?.canOrganize != false,
              let binding = try WorkspaceStore.readBinding(store.db), binding.workspace == id,
              binding.server == library.api.server, binding.account?.userID == library.api.userID,
              binding.account?.organizationID == group.id,
              binding.account?.localOnly == (endpoint == nil) else {
            throw WorkspaceIssue("워크스페이스의 접근 권한과 동기화 상태를 확인하세요.")
        }
    }

    // An open workspace already owns a sync loop. Never race its cursor with a second worker.
    func synchronize(until ready: (() -> Bool)? = nil) async throws {
        await store.waitForPendingWrite()
        guard let endpoint else { return }
        if space.windows.isEmpty, space.lease != nil {
            let worker = WorkspaceSync(store: store, endpoint: endpoint)
            try await worker.synchronize()
            space.publish(try store.entries())
            try space.reloadPrivateEntries()
            guard ready?() != false else { throw SyncFailure.temporary }
            return
        }
        space.sync.requestChanges()
        for _ in 0..<80 {
            guard !space.sync.paused, space.sync.status != .conflict else { throw SyncFailure.busy }
            // Applying the removal can close the last source tab and stop its worker.
            // Only a committed transfer with its expected changes already visible may finish here.
            if space.lease == nil {
                guard space.windows.isEmpty, ready?() == true else { throw SyncFailure.busy }
                return
            }
            guard space.sync.running else { throw SyncFailure.busy }
            if try store.pendingSync() == nil, ready?() != false { return }
            try await Task.sleep(for: .milliseconds(125))
        }
        throw WorkspaceIssue("동기화를 마친 뒤 다시 시도하세요.")
    }

    func prepare(_ selected: [WorkspaceEntry], remotePreview: Bool) async throws -> [WorkspaceEntry] {
        await store.waitForPendingWrite()
        func resolve() throws -> [WorkspaceEntry] {
            let index = Dictionary(uniqueKeysWithValues: try store.explorerEntries().map { ($0.id, $0) })
            return try selected.map { item in
                guard let current = index[item.id], current.parent == item.parent, current.kind == item.kind,
                      current.name == item.name, current.visibility == item.visibility,
                      remotePreview || current.assetID == item.assetID else { throw AccountError.transfer("changed") }
                return current
            }
        }
        let items = try store.transferSelection(resolve())
        try checkEditors(Set(items.map(\.id)), save: true)
        try await synchronize()
        let roots = try resolve()
        let expanded = try store.transferSelection(roots)
        let ids = Set(expanded.map(\.id))
        try checkEditors(ids, save: false)
        return roots.filter { $0.isPrivateEntry || !ids.contains($0.parent ?? "") }
    }

    func checkEditors(_ ids: Set<String>, save: Bool) throws {
        guard space.canApplyRemote(ids, saving: save) else { throw SyncFailure.busy }
        for session in space.sessions where ids.contains(session.id) && session.isPrivateTab {
            guard !session.privateActionPending, session.privateForm == nil,
                  session.editors.allSatisfy({ $0.canFollow && !$0.isPreparingImagePaste }) else {
                throw SyncFailure.busy
            }
            if save && session.dirty {
                try space.owner(of: session.id)?.window.saveSession(session, commitInput: false)
            }
            guard !session.dirty else { throw SyncFailure.busy }
        }
    }

    func title(_ folder: WorkspaceEntry?, profile: AccountProfile) throws -> String {
        let index = Dictionary(uniqueKeysWithValues: try store.entries().map { ($0.id, $0) })
        if let folder {
            guard folder.kind == .folder, !folder.isPrivateEntry, folder.matchesExplorerItem(index[folder.id]) else {
                throw WorkspaceIssue("붙여넣을 폴더를 다시 선택하세요.")
            }
        }
        let path = index.navigationPath(folder?.id)
        let organization = group.id == profile.personalOrganizationID ? "개인" : profile.organizationTitle(group)
        return [organization, choice.name, path].filter { !$0.isEmpty }.joined(separator: "  ›  ")
    }

    func refresh(in app: WorkspaceApplication) {
        for window in app.windows where window.space !== space && window.sidebar.isExpanded(choice) {
            window.previews.collapse(choice)
            window.sidebar.setPreview(space.explorerEntries, for: id)
        }
    }
}
