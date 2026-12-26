import Foundation

extension WorkspaceStore {
    // Additive tables preserve old workspaces and their exact pending payloads.
    // A receipt releases its predecessor, including IDs of any deleted atoms.
    static let crdtSchema = """
        CREATE TABLE IF NOT EXISTS sync_crdt (
            row TEXT PRIMARY KEY, spans TEXT NOT NULL
        ) STRICT;
        CREATE TABLE IF NOT EXISTS sync_previous (
            position INTEGER PRIMARY KEY REFERENCES sync_outbox(position) ON DELETE CASCADE,
            changes TEXT NOT NULL
        ) STRICT;
        """

    func prepareEdits(_ edits: [LocalEdit]) throws -> (changes: [SyncChange], previous: [SyncChange]) {
        var previous: [SyncChange] = []
        var original: [String: SyncRow] = [:]
        var changes: [SyncChange] = []
        for edit in edits {
            let base = try syncVersion(edit.id)
            let entry = try db.one("SELECT kind,parent,name,asset_id FROM entries WHERE id=?", [edit.id]) {
                try ($0.string(0), $0.optional(1), $0.string(2), $0.optional(3))
            }
            if entry.0 == "document", let base {
                let rows = try edit.previous.map { try $0.syncRow(in: self) }
                for row in rows {
                    guard original.updateValue(row, forKey: row.id) == nil else { throw WorkspaceStoreError.corrupt }
                }
                let old = edit.previousEntry ?? (name: entry.2, parent: entry.1)
                let priorIDs = Set(rows.map(\.id))
                let inserted = edit.rows.compactMap { priorIDs.contains($0.id) ? nil : $0.id }
                previous.append(SyncChange(id: edit.id, base: base, kind: entry.0, parent: old.parent,
                                           name: old.name, asset: nil, rows: rows, removed: inserted))
            }
            // A transfer queues its source first, so IDs follow moved rows.
            var rows: [SyncRow] = []
            if edits.count == 1, let prior = previous.first,
               prior.removed.count + edit.removed.count == 1,
               let boundary = SyncRowBoundary.find(previous: prior.rows, updated: edit.rows),
               try adjacent(boundary, in: edit.id) {
                rows = try boundary.normalized() ?? []
            }
            // Keep the boundary first so a reader need only inspect two IDs.
            let boundaryRows = rows
            rows.reserveCapacity(edit.rows.count)
            for row in edit.rows where !boundaryRows.contains(where: { $0.id == row.id }) {
                if let old = original[row.id] {
                    rows.append(try row.edited(from: old, continuing: &lastInsertion, hint: edit.hints[row.id]))
                } else {
                    rows.append(row)
                }
            }
            assert(rows.count == edit.rows.count)
            changes.append(SyncChange(id: edit.id, base: base, kind: entry.0, parent: entry.1,
                                      name: entry.2, asset: entry.3, rows: rows, removed: edit.removed))
        }
        return (changes, previous)
    }

    private func adjacent(_ boundary: SyncRowBoundary, in document: String) throws -> Bool {
        let tail = boundary.tail
        let lower = tail.parent == boundary.head.id ? "" : boundary.head.rank
        return try db.one("""
            SELECT NOT EXISTS(SELECT 1 FROM rows
                WHERE document_id=? AND parent_id IS ? AND rank>? AND rank<?)
            """, [document, tail.parent, lower, tail.rank]) { try $0.number(0) == 1 }
    }

    func recordPrevious(_ previous: [SyncChange], at position: Int64, changes: [SyncChange]) throws {
        guard !previous.isEmpty else { return }
        let payload = String(decoding: try JSONEncoder().encode(previous), as: UTF8.self)
        try db.run("""
            INSERT INTO sync_previous(position,changes) VALUES(?,?)
            ON CONFLICT(position) DO UPDATE SET changes=excluded.changes
            """, [String(position), payload])
        try recordSpans(changes)
    }

    func recordSpans(_ changes: [SyncChange]) throws {
        let encoder = JSONEncoder()
        let erase = try WorkspaceSQL.Update(db, "DELETE FROM sync_crdt WHERE row=?")
        let save = try WorkspaceSQL.Update(db, """
            INSERT INTO sync_crdt(row,spans) VALUES(?,?)
            ON CONFLICT(row) DO UPDATE SET spans=excluded.spans
            """)
        for change in changes {
            for id in change.removed { try erase.run([id]) }
        }
        for change in changes {
            for row in change.rows {
                if let spans = row.crdt {
                    try save.run([row.id, String(decoding: try encoder.encode(spans), as: UTF8.self)])
                } else if change.base != nil {
                    try erase.run([row.id])
                }
            }
        }
    }
}

extension WorkspaceStore.StoredRow {
    func syncRow(in store: WorkspaceStore) throws -> SyncRow {
        let decoder = JSONDecoder()
        let parts = try WorkspaceStore.decodeContent(json, using: decoder)
        let spans = try store.db.query("SELECT spans FROM sync_crdt WHERE row=?", [id]) {
            try decoder.decode([CRDTSpan].self, from: Data($0.string(0).utf8))
        }.first
        if let spans { try CRDTSpan.validate(spans, content: parts) }
        return SyncRow(id: id, parent: parent, rank: rank, content: parts, crdt: spans)
    }
}
