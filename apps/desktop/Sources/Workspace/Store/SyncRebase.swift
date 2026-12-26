import Foundation

extension WorkspaceStore {
    // A pre-collaboration server can never have accepted an operation containing
    // spans. Keep the bytes of all older requests, including retries, untouched.
    func prepareLegacyQueue() throws -> Bool {
        let positions = try db.query("SELECT position FROM sync_previous ORDER BY position") { try $0.number(0) }
        guard !positions.isEmpty else { return false }
        return try db.transaction {
            for position in positions {
                let raw = try db.one("SELECT payload FROM sync_outbox WHERE position=?", [String(position)]) {
                    try $0.string(0)
                }
                var operation = try SyncOperation.decode(raw)
                guard operation.changes.contains(where: { $0.rows.contains { $0.crdt != nil } }) else { continue }
                operation.changes = operation.changes.map { change in
                    let rows = change.rows.map {
                        SyncRow(id: $0.id, parent: $0.parent, rank: $0.rank, content: $0.content)
                    }
                    return SyncChange(id: change.id, base: change.base, kind: change.kind, parent: change.parent,
                                      name: change.name, asset: change.asset, rows: rows, removed: change.removed)
                }
                try db.run("UPDATE sync_outbox SET payload=? WHERE position=?",
                           [try operation.outboxPayload(), String(position)])
            }
            // The old protocol uses visible scalar indices as the only identity.
            try db.execute("DELETE FROM sync_previous; DELETE FROM sync_crdt;")
            return true
        }
    }

    // Old outboxes have no CRDT predecessors. Keep the conservative disjoint-row path
    // for them rather than guessing which of their changes were deletions.
    func rebaseLegacy(_ change: SyncChange, in operation: SyncOperation) throws -> String {
        let previous = try syncVersion(change.id)
        var expected = change.base
        var next = operation.operation
        var position: Int64 = 0
        let changed = Set(change.rows.map(\.id))

        // Scan one payload at a time: an offline queue may contain many edits.
        while let pending = try db.query("""
            SELECT p.position,p.mergeable,q.payload FROM sync_pending p
            JOIN sync_outbox q ON p.position=q.position
            WHERE p.entry=? AND p.position>? ORDER BY p.position LIMIT 1
            """, [change.id, String(position)], { try ($0.number(0), $0.number(1), $0.string(2)) }).first {
            if position == 0 {
                guard operation.changes.count == 1, change.kind == "document", change.base != nil,
                      !changed.isEmpty, change.removed.isEmpty, try preservesExistingRanks(change) else {
                    throw WorkspaceStoreError.conflict
                }
            }
            position = pending.0
            var local = try SyncOperation.decode(pending.2)
            guard pending.1 == 1, local.changes.count == 1, let edit = local.changes.first,
                  edit.id == change.id, edit.base == expected, edit.parent == change.parent,
                  edit.name.utf8.elementsEqual(change.name.utf8), changed.isDisjoint(with: edit.rows.map(\.id)) else {
                throw WorkspaceStoreError.conflict
            }
            // No request with that old base can have been accepted ahead of this
            // event. Give the replacement and every dependent edit fresh IDs.
            expected = local.operation
            local.changes[0].base = next
            local.operation = UUID().uuidString
            next = local.operation
            try db.run("UPDATE sync_outbox SET operation=?,payload=? WHERE position=?",
                       [next, try local.encoded(), String(position)])
        }
        guard previous == expected else { throw WorkspaceStoreError.conflict }
        return next
    }

    private func preservesExistingRanks(_ change: SyncChange) throws -> Bool {
        for row in change.rows {
            // A missing ID is a concurrent insertion. Pending deletions and moves
            // cannot reach the rebase path, so no local removal can be resurrected.
            let prior = try db.query("SELECT document_id,parent_id,rank FROM rows WHERE id=?", [row.id]) {
                try ($0.string(0), $0.optional(1), $0.string(2))
            }.first
            if let prior, prior.0 != change.id || prior.1 != row.parent || prior.2 != row.rank { return false }
        }
        return true
    }
}
