import Foundation

extension WorkspaceStore {
    struct RebasePlan {
        var entries: Set<String>
        var positions: [Int64] = []
        var legacy = false
    }

    func affectedSyncEntries(_ operation: SyncOperation) throws -> Set<String> {
        try rebasePlan(operation).entries
    }

    // Walk the queue in causal order. An A → B transfer also makes subsequent
    // changes in B dependent on the incoming edit in A, but not earlier ones.
    func rebasePlan(_ operation: SyncOperation) throws -> RebasePlan {
        var plan = RebasePlan(entries: Set(operation.changes.map(\.id)))
        let _: [Void] = try db.query("""
            SELECT p.position,group_concat(p.entry),b.position IS NULL FROM sync_pending p
            LEFT JOIN sync_previous b ON p.position=b.position GROUP BY p.position ORDER BY p.position
            """) { item in
                let ids = try item.string(1).split(separator: ",").map(String.init)
                if !plan.entries.isDisjoint(with: ids) {
                    plan.entries.formUnion(ids)
                    plan.positions.append(try item.number(0))
                    if try item.number(2) == 1 { plan.legacy = true }
                }
            }
        return plan
    }

    // Read a single payload per pass, even for a long offline history.
    private func pendingChange(_ position: Int64) throws -> (SyncOperation, [SyncChange]) {
        let (payload, previous) = try db.one("""
            SELECT o.payload,b.changes FROM sync_outbox o JOIN sync_previous b ON o.position=b.position
            WHERE o.position=?
            """, [String(position)]) { try ($0.string(0), $0.string(1)) }
        let local = try SyncOperation.decode(payload)
        let prior = try JSONDecoder().decode([SyncChange].self, from: Data(previous.utf8))
        guard !local.seed, !prior.isEmpty, prior.map(\.id) == local.changes.map(\.id),
              prior.allSatisfy({ $0.kind == "document" && $0.base != nil }) else {
            throw WorkspaceStoreError.conflict
        }
        return (local, prior)
    }

    func rewindPending(_ positions: [Int64]) throws {
        try db.execute("PRAGMA defer_foreign_keys=ON")
        for position in positions.reversed() {
            let (local, old) = try pendingChange(position)
            for change in local.changes {
                guard try syncVersion(change.id) == local.operation, let base = change.base else {
                    throw WorkspaceStoreError.conflict
                }
                try setSyncVersion(change.id, base)
            }
            try installDocumentChanges(old)
            try recordSpans(old)
        }
    }

    func replayPending(_ plan: RebasePlan, after incoming: SyncOperation, boundary: SyncRowBoundary?,
                       textRow: String?) throws -> Bool {
        var textOnly = textRow != nil && plan.entries.count == 1
        // A guest sees only a deletion when the owner moves a row into a
        // private document. Preserve concurrent edits under a fresh ID; never
        // reclaim the hidden row. Later offline edits follow the same ID.
        let removed = try Self.hasDocumentScope(db) ? Set(incoming.changes.flatMap(\.removed)) : []
        var boundary = boundary
        var origins: [String: LegacyOrigin] = [:]
        for change in incoming.changes {
            for row in change.rows where row.crdt == nil { origins[row.id] = .reset }
        }
        var replacements: [String: String] = [:]
        func translated(_ id: String) -> String {
            guard removed.contains(id) else { return id }
            if let replacement = replacements[id] { return replacement }
            let replacement = UUID().uuidString
            replacements[id] = replacement
            return replacement
        }
        for position in plan.positions {
            let (local, old) = try pendingChange(position)
            let (changes, previous) = try mergeDocuments(previous: old, local: local.changes, allowed: plan.entries,
                                                          origins: &origins, boundary: &boundary,
                                                          remap: removed.isEmpty ? nil : translated)
            if textOnly {
                // Both sides of every pending edit must have kept their row and
                // layout. A second row may be replayed only if it stayed identical.
                if let original = local.changes.plainUpdate(from: old),
                   let merged = changes.plainUpdate(from: previous) {
                    textOnly = original.id == merged.id && (original.id == textRow || original == merged)
                } else {
                    textOnly = false
                }
            }
            let next = try outgoing(changes, workspace: local.workspace, seed: false)
            let payload = try next.outboxPayload()
            guard payload.utf8.count <= SyncOperation.maxBytes else { throw SyncFailure.size }

            try installDocumentChanges(changes)
            // The old operation can never be accepted with its stale base.
            // Preserve queue order while assigning a fresh receipt identity.
            try db.run("UPDATE sync_outbox SET operation=?,payload=? WHERE position=?",
                       [next.operation, payload, String(position)])
            try db.run("DELETE FROM sync_pending WHERE position=?", [String(position)])
            for change in changes {
                try db.run("INSERT INTO sync_pending VALUES(?,?,0)", [change.id, String(position)])
                try setSyncVersion(change.id, next.operation)
            }
            try recordPrevious(previous, at: position, changes: changes)
        }
        return textOnly
    }

    private func installDocumentChanges(_ changes: [SyncChange]) throws {
        for change in changes {
            try db.run("UPDATE OR IGNORE entries SET parent=?,name=? WHERE id=? AND kind='document'",
                       [change.parent, change.name, change.id])
            guard db.changed() else { throw WorkspaceStoreError.conflict }
            for id in change.removed {
                try db.run("DELETE FROM rows WHERE id=? AND document_id=?", [id, change.id])
                guard db.changed() else { throw WorkspaceStoreError.conflict }
            }
        }
        for change in changes {
            for row in change.rows { try applyRemoteRow(row, document: change.id) }
        }
    }
}

private extension Array where Element == SyncChange {
    func plainUpdate(from previous: [SyncChange]) -> SyncRow? {
        guard count == 1, previous.count == 1, let old = previous.first, let edit = first,
              old.id == edit.id, old.removed.isEmpty, edit.removed.isEmpty,
              old.rows.count == 1, edit.rows.count == 1,
              let base = old.rows.first, let row = edit.rows.first,
              base.id == row.id, base.rank == row.rank, base.parent == row.parent,
              base.plainText != nil, row.plainText != nil else { return nil }
        return row
    }
}

extension Dictionary where Key == String, Value == ReplicaRow {
    func mappingRowIDs(_ map: (String) -> String) throws -> Self {
        var result: Self = [:]
        for value in values {
            let old = value.row
            let row = SyncRow(id: map(old.id), parent: old.parent.map(map), rank: old.rank,
                              content: old.content, crdt: old.crdt)
            guard result[row.id] == nil else { throw SyncFailure.invalid }
            result[row.id] = ReplicaRow(document: value.document, row: row)
        }
        return result
    }
}
