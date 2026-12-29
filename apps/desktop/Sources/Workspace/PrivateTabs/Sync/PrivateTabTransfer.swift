import Foundation

@MainActor
struct PrivateTabTransfer {
    let space: PaneWorkspace
    let store: WorkspaceStore
    let endpoint: SyncEndpoint
    let client: String
    private let current: () -> Bool

    init(space: PaneWorkspace, endpoint: SyncEndpoint, current: @escaping () -> Bool) throws {
        self.space = space
        self.endpoint = endpoint
        self.current = current
        guard try space.store.syncBinding() == endpoint.binding else { throw SyncFailure.authentication }
        store = try space.store.privateTabStore()
        client = try store.privateTabClient()
    }

    func check() throws {
        try Task.checkCancellation()
        guard current(), try space.store.syncBinding() == endpoint.binding else { throw CancellationError() }
    }

    func ensureEditable(_ id: String, automatic: Bool = false) throws {
        try check()
        for session in space.sessions where session.id == id && session.isPrivateTab {
            guard !session.dirty, !automatic || (!session.privateActionPending && session.privateForm == nil),
                  session.editors.allSatisfy({ $0.canFollow && !$0.isPreparingImagePaste }) else {
                throw SyncFailure.busy
            }
        }
    }

    func reconcile(_ id: String, head: PrivateTabHead?) async throws {
        let version = try store.privateTabVersion(id)
        if version.pendingClose { return try await flush(id, version: version) }
        if head?.sealedByMe == true {
            if try space.store.privateRevision(id) != nil {
                try store.queuePrivateClose(id, action: .finish)
                return try await flush(id, version: store.privateTabVersion(id))
            }
            try await endpoint.updatePrivateTab(id, clientID: client, base: version.remote, action: .release)
            try check()
        } else if head?.sealed == true { return }
        if try space.store.privateRevision(id) != nil {
            try retire(id)
            return
        }
        if head?.revision ?? 0 != version.remote {
            return try await pull(id)
        }
        guard let local = try store.privateRevision(id), local != version.local else { return }
        do { _ = try await push(id, local: local) }
        catch SyncFailure.rejected(410) { try retire(id) }
        catch WorkspaceStoreError.conflict { try await pull(id) }
    }

    func push(_ id: String, local: Int64) async throws -> PrivateTabVersion {
        var version = try store.privateTabVersion(id)
        guard !version.pendingClose else { throw PrivateTabSyncError.changed }
        guard version.local != local else { return version }
        // An explicit save can beat the worker to the previous write's missing receipt.
        if let sent = version.sentRevision, sent != local {
            do {
                let content = try await endpoint.privateTabContent(id)
                try check()
                if content.revision != version.remote {
                    guard content.digest == version.sentDigest else { throw WorkspaceStoreError.conflict }
                    version = PrivateTabVersion(local: sent, remote: content.revision)
                }
            } catch SyncFailure.rejected(404) where version.remote == 0 {
                // The first write never reached the server.
            }
        }
        let payload = try await PrivateTabContent.encoded(url: store.url, id: id, revision: local)
        try check()
        guard try store.privateRevision(id) == local else { throw SyncFailure.busy }
        // A lost response must not turn this device's next edit into a competing document.
        version.sentRevision = local
        version.sentDigest = payload.digest
        try store.recordPrivateTab(id, version)
        let remote = try await endpoint.updatePrivateTab(id, clientID: client, base: version.remote,
                                                         action: .write, data: payload.data)
        try check()
        let recorded = PrivateTabVersion(local: local, remote: remote)
        try store.recordPrivateTab(id, recorded)
        return recorded
    }

    func pull(_ id: String) async throws {
        let content: PrivateTabContent
        do { content = try await endpoint.privateTabContent(id) }
        catch SyncFailure.rejected(410) { return try retire(id) }
        try check()
        let version = try store.privateTabVersion(id)
        guard !version.pendingClose else { throw PrivateTabSyncError.changed }
        if let sent = version.sentRevision, content.digest == version.sentDigest {
            try store.recordPrivateTab(id, PrivateTabVersion(local: sent, remote: content.revision))
            return
        }
        guard content.revision > version.remote else { return }
        let staged = try await content.stageFiles()
        defer { for url in staged.values { try? FileManager.default.removeItem(at: url) } }
        try ensureEditable(id, automatic: true)
        guard try space.store.privateRevision(id) == nil else { return try retire(id) }
        var installed = [URL]()
        var backup: String?
        do {
            try store.db.transaction {
                let local = try store.privateRevision(id)
                if let local, version.local != local { backup = try store.copyPrivateConflict(id) }
                let rows = try content.install(in: store, staged: staged, installed: &installed)
                let next: Int64
                // With draft locations, two documents in different folders can share a title.
                let name = try store.draftFolder() == nil
                    ? store.availablePrivateName(content.name, excluding: id)
                    : content.name
                if let local {
                    try store.db.run("UPDATE entries SET name=? WHERE id=?", [name, id])
                    _ = try store.writeRows(id, rows: rows)
                    next = try store.advance(id, local)
                } else {
                    let item = WorkspaceEntry(id: id, parent: nil, name: name, kind: .document, revision: 1)
                    _ = try store.insert(item, rows: rows)
                    next = 1
                }
                try store.installDraftLocation(content.location, for: id)
                // Saving is one-way. Keep a locally saved document safe to close even
                // when an older client has rewritten its archive without the marker.
                if content.isSaved { try store.markPrivateDocumentSaved(id) }
                let restoreMarker = try !content.isSaved && store.savedDocumentIDs().contains(id)
                try CommentStore(store).installDraftComments(content.comments, in: id)
                _ = try WorkspaceContent().load(rows)
                let acknowledged = restoreMarker ? next - 1 : next
                try store.recordPrivateTab(id, PrivateTabVersion(local: acknowledged, remote: content.revision))
            }
        } catch {
            for url in installed { try? FileManager.default.removeItem(at: url) }
            throw error
        }
        publish(backup)
    }

    func retire(_ id: String) throws {
        try ensureEditable(id, automatic: true)
        try space.checkTransferDrafts([id])
        let version = try store.privateTabVersion(id)
        let backup = try store.db.transaction {
            var name: String?
            if let local = try store.privateRevision(id), local != version.local {
                name = try store.copyPrivateConflict(id)
            }
            try store.deletePrivateRows(id)
            try store.recordPrivateTab(id, nil)
            return name
        }
        publish(backup)
    }

    private func publish(_ backup: String?) {
        space.privateTabUpdates()
        guard let backup else { return }
        for host in space.windows {
            host.window?.subtitle = "다른 기기와 변경이 겹쳐 이 Mac의 내용을 ‘\(backup)’에 보관했습니다. ‘\(PaneTabCommands.newTab.current.toolTip)’에서 열 수 있습니다."
        }
    }
}

private extension WorkspaceStore {
    func availablePrivateName(_ proposed: String, excluding id: String? = nil) throws -> String {
        let used = Set(try entries().filter { $0.id != id }.map { $0.name.workspaceNameKey })
        guard used.contains(proposed.workspaceNameKey) else { return proposed }
        for number in 1...257 where !used.contains("제목 없음 \(number)") { return "제목 없음 \(number)" }
        throw SyncFailure.size
    }

    func copyPrivateConflict(_ id: String) throws -> String {
        let source = try snapshot(id).rows
        let rows = source.map { WorkspaceRow(depth: $0.depth, content: $0.content) }
        let name = try availablePrivateName("제목 없음 1")
        let copy = WorkspaceEntry(id: UUID().uuidString, parent: nil, name: name, kind: .document, revision: 1)
        _ = try insert(copy, rows: rows)
        try copyDraftParent(from: id, to: copy.id)
        if try savedDocumentIDs().contains(id) { try markPrivateDocumentSaved(copy.id) }
        let log = try CommentStore(self)
        if let comments = try log.draftComments(id) {
            let rowIDs = Dictionary(uniqueKeysWithValues: zip(source.map(\.id), rows.map(\.id)))
            let backup = try DraftComment.copy(comments, to: copy.id, rows: rowIDs)
            try log.installDraftComments(backup, in: copy.id)
        }
        return name
    }
}
