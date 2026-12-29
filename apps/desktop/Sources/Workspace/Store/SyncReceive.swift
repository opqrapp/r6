import Foundation

@MainActor
extension WorkspaceStore {
    // Pull is the only acknowledgement path. An HTTP response can skip unrelated
    // events or arrive after a newer local save has already changed the same row.
    // Return a row only if the committed change can refresh one plain-text paragraph.
    @discardableResult
    func receiveSync(_ event: SyncEvent, files: [String: URL]) throws -> String? {
        let operation = event.operation
        var installed: [URL] = []
        var textRow: String?
        do {
            try db.transaction {
                guard let binding = try syncBinding() else { throw SyncFailure.invalid }
                try operation.validate(for: binding)
                let (next, overflow) = try syncCursor().addingReportingOverflow(1)
                guard !overflow, event.seq == next else { throw SyncFailure.invalid }
                let pending = try pendingSync()
                if let pending, pending.utf8.elementsEqual(event.payload.utf8) {
                    try db.execute("DELETE FROM sync_outbox WHERE position=(SELECT min(position) FROM sync_outbox)")
                    guard db.changed() else { throw WorkspaceStoreError.corrupt }
                } else {
                    if operation.seed {
                        guard pending == nil, try entries().isEmpty else { throw WorkspaceStoreError.conflict }
                    }
                    textRow = try applyRemote(operation, files: files, installed: &installed)
                }
                try db.run("UPDATE sync_state SET cursor=?", [String(next)])
                guard db.changed() else { throw WorkspaceStoreError.corrupt }
            }
        } catch {
            for url in installed { try? FileManager.default.removeItem(at: url) }
            throw error
        }
        return textRow
    }

    private func applyRemote(_ operation: SyncOperation, files: [String: URL], installed: inout [URL]) throws -> String? {
        let duplicate = try db.one("SELECT EXISTS(SELECT 1 FROM sync_outbox WHERE operation=?)",
                                   [operation.operation]) { try $0.number(0) }
        guard duplicate == 0 else { throw WorkspaceStoreError.conflict }
        guard operation.changes.count <= SyncOperation.maxEntries else { throw SyncFailure.size }
        if operation.changes.contains(where: { $0.kind == "removed" }) {
            try receiveTransferredEntries(operation)
            return nil
        }
        if try acceptMatchingDraftParent(operation) { return nil }

        let ids = try installSyncAssets(operation.assets, files: files, installed: &installed)
        var referenced = Set<String>()
        func resolve(_ hash: String) throws -> String {
            guard let id = ids[hash] else { throw WorkspaceStoreError.missingAsset }
            referenced.insert(hash)
            return id
        }

        let plan = try rebasePlan(operation)
        let replay = !plan.positions.isEmpty && !plan.legacy
        if replay { try rewindPending(plan.positions) }
        let boundary = try replay ? syncRowBoundary(operation, rewound: true) : nil

        // Seed order reflects local creation order, even after reparenting.
        try db.execute("PRAGMA defer_foreign_keys=ON")
        var seen = Set<String>()
        for change in operation.changes {
            guard seen.insert(change.id).inserted, UUID(uuidString: change.id)?.uuidString == change.id,
                  change.base != operation.operation, !operation.seed || change.base == nil else {
                throw SyncFailure.invalid
            }
            let version: String
            if plan.legacy {
                version = try rebaseLegacy(change, in: operation)
            } else {
                guard try syncVersion(change.id) == change.base else { throw WorkspaceStoreError.conflict }
                version = operation.operation
            }
            try applyEntry(change, asset: try change.asset.map(resolve))
            try setSyncVersion(change.id, version)
        }

        // Concurrent moves of different folders can form a cycle only when combined.
        let updated = try entries(onCycle: .conflict)
        guard updated.count <= SyncOperation.maxEntries else { throw SyncFailure.size }
        var names: [String?: Set<String>] = [:]
        for entry in updated {
            guard names[entry.parent, default: []].insert(entry.name).inserted else {
                throw WorkspaceStoreError.conflict
            }
        }
        var textRow: String?
        for change in operation.changes where change.kind == "document" {
            if !change.rows.isEmpty || !change.removed.isEmpty || change.base == nil {
                let row = try applyDocument(change, resolve: resolve)
                if operation.changes.count == 1 { textRow = row }
            }
        }
        guard referenced.count == ids.count else { throw SyncFailure.invalid }
        try recordSpans(operation.changes)
        guard replay else { return textRow }
        let textOnly = try replayPending(plan, after: operation, boundary: boundary, textRow: textRow)
        let merged = try entries(onCycle: .conflict)
        if textOnly, let textRow, let final = try currentReplica(textRow),
           seen.contains(final.document), final.row.plainText != nil {
            _ = try WorkspaceContent().load([WorkspaceRow(id: textRow, depth: 0, content: final.row.content)])
            return textRow
        }
        for entry in merged where entry.kind == .document && plan.entries.contains(entry.id) {
            let id = entry.id
            let stored = try snapshot(id)
            guard stored.rows.count <= SyncOperation.maxRows else { throw SyncFailure.size }
            _ = try WorkspaceContent().load(stored.rows)
            if !seen.contains(id) { _ = try advance(id, stored.revision) }
        }
        return nil
    }

    // A transfer retires a whole set of entries. Never rebase offline edits onto a removed ID.
    private func receiveTransferredEntries(_ operation: SyncOperation) throws {
        guard !operation.seed, operation.assets.isEmpty else { throw SyncFailure.invalid }
        let plan = try rebasePlan(operation)
        guard plan.positions.isEmpty, try !CommentStore(self).hasUnpublishedComments(in: plan.entries) else {
            throw WorkspaceStoreError.conflict
        }
        try db.execute("PRAGMA defer_foreign_keys=ON")
        for change in operation.changes {
            guard change.kind == "removed", let base = change.base, base != operation.operation,
                  UUID(uuidString: change.id)?.uuidString == change.id,
                  change.asset == nil, change.parent == nil, change.rows.isEmpty, change.removed.isEmpty else {
                throw SyncFailure.invalid
            }
            guard try syncVersion(change.id) == base else { throw WorkspaceStoreError.conflict }
            try db.run("DELETE FROM sync_crdt WHERE row IN (SELECT id FROM rows WHERE document_id=?)", [change.id])
            try db.run("DELETE FROM rows WHERE document_id=?", [change.id])
            try db.run("DELETE FROM sync_versions WHERE entry=?", [change.id])
            try db.run("DELETE FROM entries WHERE id=?", [change.id])
            guard db.changed() else { throw WorkspaceStoreError.conflict }
        }
        // A pending link or new child in another document can also depend on a removed entry.
        guard try db.one("SELECT EXISTS(SELECT 1 FROM pragma_foreign_key_check)", [], { try $0.number(0) }) == 0 else {
            throw WorkspaceStoreError.conflict
        }
    }

    private func applyEntry(_ change: SyncChange, asset: String?) throws {
        guard let kind = WorkspaceEntry.Kind(rawValue: change.kind),
              (kind == .file) == (asset != nil),
              kind == .document || (change.rows.isEmpty && change.removed.isEmpty) else {
            throw SyncFailure.invalid
        }
        if change.base == nil {
            try db.run("""
                INSERT OR IGNORE INTO entries(id,parent,name,kind,revision,asset_id) VALUES(?,?,?,?,?,?)
                """, [change.id, change.parent, change.name, change.kind, kind == .document ? "1" : "0", asset])
        } else {
            try db.run("UPDATE OR IGNORE entries SET parent=?,name=?,asset_id=? WHERE id=? AND kind=?",
                       [change.parent, change.name, asset, change.id, change.kind])
        }
        guard db.changed() else { throw WorkspaceStoreError.conflict }
    }

    private func applyDocument(_ change: SyncChange, resolve: (String) throws -> String) throws -> String? {
        guard change.rows.count <= SyncOperation.maxRows else { throw SyncFailure.size }
        let textRevision = try unchangedLayoutRevision(change)
        var seen = Set<String>()
        for id in change.removed {
            guard UUID(uuidString: id)?.uuidString == id, seen.insert(id).inserted else { throw SyncFailure.invalid }
            try db.run("DELETE FROM rows WHERE id=? AND document_id=?", [id, change.id])
            guard db.changed() else { throw WorkspaceStoreError.conflict }
        }
        for row in change.rows {
            guard UUID(uuidString: row.id)?.uuidString == row.id, seen.insert(row.id).inserted,
                  RowRank.valid(row.rank) else { throw SyncFailure.invalid }
            let parts = try row.content.map { part in
                var part = part
                part.assetID = try part.assetID.map(resolve)
                return part
            }
            try applyRemoteRow(SyncRow(id: row.id, parent: row.parent, rank: row.rank, content: parts),
                               document: change.id)
        }
        if let textRevision {
            _ = try advance(change.id, textRevision)
            return change.rows.first?.id
        }
        let stored = try snapshot(change.id)
        guard stored.rows.count <= SyncOperation.maxRows else { throw SyncFailure.size }
        _ = try WorkspaceContent().load(stored.rows)
        if change.base != nil { _ = try advance(change.id, stored.revision) }
        return nil
    }

    // A replacement of plain text cannot alter the validated tree, its references
    // or the document's attachment-token budget. Validate just that row in this case.
    private func unchangedLayoutRevision(_ change: SyncChange) throws -> Int64? {
        guard change.base != nil, change.removed.isEmpty, change.rows.count == 1,
              let row = change.rows.first, row.plainText != nil else { return nil }
        let saved = try db.query("""
            SELECT r.id,r.parent_id,r.rank,r.content,e.revision FROM rows r
            JOIN entries e ON r.document_id=e.id WHERE e.id=? AND r.id=?
            """, [change.id, row.id]) {
                try (StoredRow($0), $0.number(4))
            }.first
        guard let (prior, revision) = saved, revision > 0, prior.rank == row.rank, prior.parent == row.parent,
              try prior.syncRow(in: self).plainText != nil else { return nil }
        _ = try WorkspaceContent().load([WorkspaceRow(id: row.id, depth: 0, content: row.content)])
        return revision
    }
}
