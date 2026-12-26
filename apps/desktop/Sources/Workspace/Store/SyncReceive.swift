import Foundation

@MainActor
extension WorkspaceStore {
    // Pull is the only acknowledgement path. An HTTP response can skip unrelated
    // events or arrive after a newer local save has already changed the same row.
    func receiveSync(_ event: SyncEvent, files: [String: URL]) throws {
        let operation = event.operation
        var installed: [URL] = []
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
                    try applyRemote(operation, files: files, installed: &installed)
                }
                try db.run("UPDATE sync_state SET cursor=?", [String(next)])
                guard db.changed() else { throw WorkspaceStoreError.corrupt }
            }
        } catch {
            for url in installed { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    private func applyRemote(_ operation: SyncOperation, files: [String: URL], installed: inout [URL]) throws {
        let duplicate = try db.one("SELECT EXISTS(SELECT 1 FROM sync_outbox WHERE operation=?)",
                                   [operation.operation]) { try $0.number(0) }
        guard duplicate == 0 else { throw WorkspaceStoreError.conflict }
        guard operation.changes.count <= SyncOperation.maxEntries else { throw SyncFailure.size }

        let ids = try installSyncAssets(operation.assets, files: files, installed: &installed)
        var referenced = Set<String>()
        func resolve(_ hash: String) throws -> String {
            guard let id = ids[hash] else { throw WorkspaceStoreError.missingAsset }
            referenced.insert(hash)
            return id
        }

        // Seed order reflects local creation order, even after reparenting.
        try db.execute("PRAGMA defer_foreign_keys=ON")
        var seen = Set<String>()
        for change in operation.changes {
            guard seen.insert(change.id).inserted, UUID(uuidString: change.id)?.uuidString == change.id,
                  change.base != operation.operation, !operation.seed || change.base == nil else {
                throw SyncFailure.invalid
            }
            let version = try versionAfterReceiving(change, in: operation)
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
        for change in operation.changes where change.kind == "document" {
            if !change.rows.isEmpty || !change.removed.isEmpty || change.base == nil {
                try applyDocument(change, resolve: resolve)
            }
        }
        guard referenced.count == ids.count else { throw SyncFailure.invalid }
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

    private func applyDocument(_ change: SyncChange, resolve: (String) throws -> String) throws {
        guard change.rows.count <= SyncOperation.maxRows else { throw SyncFailure.size }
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
        let stored = try snapshot(change.id)
        guard stored.rows.count <= SyncOperation.maxRows else { throw SyncFailure.size }
        _ = try WorkspaceContent().load(stored.rows)
        if change.base != nil { _ = try advance(change.id, stored.revision) }
    }
}
