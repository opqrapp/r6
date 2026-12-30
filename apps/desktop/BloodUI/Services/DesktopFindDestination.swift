import Foundation

extension DesktopService {
    // Preview and Return go through the same grant, private-revision and
    // occurrence checks. Preview never selects a workspace or opens a tab.
    func findDestination(_ hit: FindHit, session: DesktopFind.Session, library: WorkspaceLibrary,
                         origin: OpenWorkspace) async throws -> OpenWorkspace {
        let id = hit.item.id
        func check() throws {
            try Task.checkCancellation()
            guard self.library === library, self.api == library.api, opened?.store === origin.store,
                  try finding.session(ticket: session.ticket, revision: library.accessRevision) === session else {
                throw WorkspaceStoreError.conflict
            }
        }
        try check()
        guard let choice = library.choices.first(where: { $0.id == id.workspaceID }),
              choice.remote != nil || choice.copy?.remoteID != nil else { throw AccountError.notFound }
        let destination = try await workspaceForTabs(choice, library: library)
        try check()
        let store = destination.store
        let binding = destination.binding
        guard binding.workspace == id.workspaceID, binding.account?.organizationID == choice.organizationID,
              binding.account?.documentID == nil || binding.account?.documentID == id.documentID,
              binding.account?.userID == library.api.userID, binding.server == library.api.server,
              try library.currentChoice(choice).copy?.localID == store.id,
              try WorkspaceStore.readBinding(store.db) == binding else { throw AccountError.notFound }
        let paused = UserDefaults.standard.bool(forKey: SyncLocation(store: store, binding: binding).pauseKey)
        if !paused, !library.offline, let syncBinding = try store.syncBinding() {
            let endpoint = try SyncEndpoint(api: library.api, binding: syncBinding, accessChecks: library.workspaceChecks)
            let cached = background[store.id]
            if hit.item.isPrivateTab {
                guard binding.account?.documentID == nil, try store.privateRevision(id.documentID) == nil else {
                    throw PrivateTabSyncError.changed
                }
                let drafts = cached?.drafts ?? DesktopPrivateTabs(store: store, service: self)
                try await drafts.privateSync.fetch(id.documentID, endpoint: endpoint, revision: hit.item.privateRevision)
            } else if let cached {
                // A second worker would race edits in the live document.
                try await awaitFindSync(hit, in: cached)
            } else {
                let pull = WorkspaceSync(store: store, endpoint: endpoint)
                pull.canPush = false
                if try store.pendingSync() == nil { try await pull.synchronize() }
                try check()
                if case .comment = id.target {
                    let comments = CommentSync(log: try CommentStore(store), endpoint: endpoint)
                    comments.canPost = false
                    try await comments.drain()
                }
            }
            try check()
        }
        guard try library.currentChoice(choice).copy?.localID == store.id,
              try WorkspaceStore.readBinding(store.db) == binding else { throw AccountError.notFound }
        return destination
    }

    private func awaitFindSync(_ hit: FindHit, in cached: BackgroundSpace) async throws {
        guard let worker = cached.worker else { return }
        let store = cached.workspace.store
        let id = hit.item.id
        guard !cached.tabs.editing.contains(id.documentID) else { throw SyncFailure.busy }
        worker.wake()
        for attempt in 0...30 {
            try Task.checkCancellation()
            guard background[store.id] === cached, !cached.tabs.editing.contains(id.documentID) else {
                throw WorkspaceStoreError.conflict
            }
            if try store.entries().contains(where: { $0.id == id.documentID && $0.kind == .document }) {
                let snapshot = try store.load(id.documentID)
                let document = try DesktopDocument(snapshot)
                if (try? resolveFindHit(hit, document: document, snapshot: snapshot, source: store)) != nil {
                    return
                }
            }
            if attempt < 30 { try await Task.sleep(for: .milliseconds(150)) }
        }
        throw WorkspaceIssue("검색 결과가 바뀌었거나 아직 동기화되지 않았습니다. 다시 찾아 주세요.")
    }
}
