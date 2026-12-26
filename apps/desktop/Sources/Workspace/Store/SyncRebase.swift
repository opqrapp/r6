import Foundation

extension WorkspaceStore {
    // A remote event that precedes a pending edit in the server log must share
    // its original base. Disjoint inserts and content edits commute when existing rows keep their ranks.
    func versionAfterReceiving(_ change: SyncChange, in operation: SyncOperation) throws -> String {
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
