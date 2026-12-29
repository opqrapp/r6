import AppKit

extension WorkspaceWindow {
    private func saveTransferDocument(_ entry: WorkspaceEntry) throws {
        // The editor can belong to another window. Finish composition and join any pending autosave.
        if let session = panes.session(for: entry.id, in: space) {
            guard session.isPrivateTab == entry.isPrivateEntry else { throw SyncFailure.busy }
            try saveExplorerSession(session)
        }
    }

    func prepareDocumentTransfer(_ entry: WorkspaceEntry, move: Bool) throws -> WorkspaceFileTransfer {
        try saveTransferDocument(entry)
        // Saving the first row of a linked page can also update its explorer title.
        var selected = entry
        selected.name = space.names[entry.id] ?? entry.name
        return try WorkspaceFileTransfer.captureDocument(selected, move: move, in: store)
    }

    func pasteExplorerItem(_ transfer: WorkspaceFileTransfer, to destination: WorkspaceEntry?) throws -> String {
        // Edits made after a cut must settle before validating the name and location again.
        if transfer.move && transfer.source.kind == .document { try saveTransferDocument(transfer.source) }
        let id = try transfer.apply(in: store, to: destination, moveEntry: updateExplorerEntry)
        if !transfer.move && transfer.source.isPrivateEntry {
            space.privateTabUpdates()
            space.privateSync.wake()
        }
        return id
    }
}

extension WorkspaceFileTransfer {
    static func captureDocument(_ entry: WorkspaceEntry, move: Bool, in store: WorkspaceStore) throws -> Self {
        guard entry.kind == .document, let current = try store.explorerEntries().first(where: { $0.id == entry.id }),
              entry.matchesExplorerItem(current) else {
            throw SidebarNameFailure.unavailable("원본 문서가 변경되었습니다. 문서를 다시 선택해 주세요.")
        }
        if move { return Self(source: current, move: true) }
        let repository = current.isPrivateEntry ? try store.privateTabStore() : store
        return try Self(source: current, move: false, rows: repository.load(current.id).rows)
    }

    func copyDocument(in store: WorkspaceStore, parent: String?, name: String) throws -> String {
        // Repeated pastes share captured content, never row IDs. The source determines visibility.
        guard let rows else { throw WorkspaceStoreError.invalidRows }
        let copy = rows.map { WorkspaceRow(depth: $0.depth, content: $0.content) }
        if source.isPrivateEntry {
            return try store.createDraft(name: name, parent: parent, rows: copy, saved: source.visibility == .personal).id
        }
        return try store.create(.document, name: name, parent: parent, rows: copy).id
    }
}
