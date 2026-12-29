import AppKit

extension WorkspaceStore {
    func explorerEntries() throws -> [WorkspaceEntry] {
        let ordinary = try entries()
        return try ordinary + draftEntries(among: ordinary)
    }
}

extension PaneWorkspace {
    func createExplorerDocument(name: String, parent: String?, rows: [WorkspaceRow]? = nil,
                                privateCopy: Bool = false) throws -> WorkspaceEntry {
        guard access?.canOrganize != false else { throw AccountError.rejected(403) }
        let items = try store.explorerEntries()
        let folder = items.first { $0.id == parent && $0.kind == .folder }
        guard parent == nil || folder != nil else { throw WorkspaceStoreError.invalidEntry }
        try WorkspaceStore.validateName(name, parent: parent, in: items)
        // Copying a draft must keep it private even after it has moved out of the draft folder.
        if privateCopy || folder?.isPrivateEntry == true {
            let document = try store.createDraft(name: name, parent: parent, rows: rows)
            privateTabUpdates()
            privateSync.wake()
            return document
        }
        return try store.create(.document, name: name, parent: parent, rows: rows)
    }
}

extension WorkspaceWindow {
    // A sidebar action can target an open session whose panes belong to another window.
    func saveExplorerSession(_ session: DocumentSession) throws {
        guard !session.privateActionPending, let (host, tab) = space.owner(of: session.id, preferring: self),
              host.panes.contents[tab]?.session === session else { throw SyncFailure.busy }
        try host.saveSession(session)
    }

    // Both the destination menu and drag-and-drop reach this check at commit time.
    func moveEntry(_ entry: WorkspaceEntry, to parent: String?) throws {
        guard canOrganize else { throw AccountError.rejected(403) }
        guard !importing, window?.attachedSheet == nil else { throw SyncFailure.busy }
        let items = try store.explorerEntries()
        guard let source = items.first(where: { $0.id == entry.id }),
              source.kind == entry.kind, source.parent == entry.parent, source.name == entry.name,
              source.isPrivateEntry == entry.isPrivateEntry else { throw WorkspaceStoreError.invalidEntry }
        if let parent {
            guard let folder = items.first(where: { $0.id == parent && $0.kind == .folder }) else {
                throw WorkspaceStoreError.invalidEntry
            }
            if folder.isPrivateEntry && !source.isPrivateEntry {
                throw WorkspaceIssue("일반 항목은 비공개 초안 폴더로 옮길 수 없습니다.")
            }
        }
        try WorkspaceStore.validateName(entry.name, parent: parent, excluding: entry.id, in: items)
        try updateExplorerEntry(entry, name: entry.name, parent: parent)
        try refresh(selectID: entry.id)
    }

    func updateExplorerEntry(_ entry: WorkspaceEntry, name: String, parent: String?) throws {
        guard entry.isPrivateEntry else {
            return try store.update(entry.id, name: name, parent: parent)
        }
        let session = panes.session(for: entry.id, in: space)
        if let session {
            guard let personal = session.privateStore else { throw SyncFailure.busy }
            try saveExplorerSession(session)
            guard try personal.privateRevision(entry.id) == session.revision else { throw WorkspaceStoreError.conflict }
        }
        if let revision = try store.updateDraft(entry.id, name: name, parent: parent) {
            session?.recordDraftRevision(revision)
        }
        space.privateTabUpdates()
        space.privateSync.wake()
    }
}
