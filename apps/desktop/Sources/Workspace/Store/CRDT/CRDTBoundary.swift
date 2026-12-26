import Foundation

extension WorkspaceStore {
    // The editor captures anchors just before the receive transaction. Find
    // the same predecessor as rewindPending, without modifying the live rows.
    func syncRowBoundary(_ operation: SyncOperation, rewound: Bool = false) throws -> SyncRowBoundary? {
        guard operation.changes.count == 1, let change = operation.changes.first, change.base != nil,
              change.rows.count + change.removed.count == 2, !change.rows.isEmpty,
              change.rows.allSatisfy({ $0.crdt != nil }) else { return nil }
        var unresolved = Set(change.rows.map(\.id) + change.removed)
        guard unresolved.count == 2 else { return nil }
        var prior: [SyncRow] = []
        if !rewound {
            let _: [Void] = try db.query("""
                SELECT b.changes FROM sync_pending p JOIN sync_previous b ON b.position=p.position
                WHERE p.entry=? ORDER BY p.position
                """, [change.id]) { item in
                    guard !unresolved.isEmpty else { return }
                    let data = try Data(item.string(0).utf8)
                    let previous = try JSONDecoder().decode([SyncChange].self, from: data)
                    guard let entry = previous.first(where: { $0.id == change.id }) else { return }
                    unresolved.subtract(entry.removed)
                    for row in entry.rows where unresolved.remove(row.id) != nil { prior.append(row) }
                }
        }
        for id in unresolved {
            if let value = try currentReplica(id), value.document == change.id { prior.append(value.row) }
        }
        guard let boundary = SyncRowBoundary(previous: prior, updated: change.rows),
              try boundary.matches(change.rows) else { return nil }
        return boundary
    }

    // The pending operation changed the boundary. Apply that same boundary to
    // the peer's edited row(s), preserving every current key on the right side.
    func moveLocalBoundary(base: inout [String: ReplicaRow], mine: inout [String: ReplicaRow]) throws {
        guard base.count + mine.count == 3, let document = base.values.first?.document,
              base.values.allSatisfy({ $0.document == document }),
              mine.values.allSatisfy({ $0.document == document }) else { return }
        let updated = mine.values.map(\.row)
        guard let boundary = SyncRowBoundary(previous: base.values.map(\.row), updated: updated),
              try boundary.matches(updated),
              let first = try currentReplica(boundary.head.id), first.document == document else { return }
        let second = try currentReplica(boundary.tail.id)
        if boundary.split {
            guard second == nil, first.row.crdt != nil, let pieces = try boundary.divide(first.row) else { return }
            base[first.row.id] = first
            for row in pieces { mine[row.id] = ReplicaRow(document: document, row: row) }
        } else {
            guard let second, second.document == document,
                  let combined = boundary.combine(first.row, second.row) else { return }
            base[first.row.id] = first
            base[second.row.id] = second
            mine[first.row.id] = ReplicaRow(document: document, row: combined)
        }
    }
}

extension SyncRowBoundary {
    // The incoming operation changed the boundary. Translate both sides of
    // each pending text edit first, so subsequent offline edits use the same
    // coordinates, even if they were made on different halves of a joined row.
    func movePeerBoundary(base: inout [String: ReplicaRow], mine: inout [String: ReplicaRow],
                          in store: WorkspaceStore) throws -> Self? {
        guard let first = base[head.id] ?? base[tail.id] else { return self }
        let document = first.document
        if base.count + mine.count == 3, base.values.allSatisfy({ $0.document == document }),
           mine.values.allSatisfy({ $0.document == document }) {
            let updated = mine.values.map(\.row)
            if let local = Self(previous: base.values.map(\.row), updated: updated), try local.matches(updated) {
                func nextRank() throws -> String? {
                    try store.db.query("""
                        SELECT rank FROM rows WHERE document_id=? AND parent_id IS ? AND rank>?
                        ORDER BY rank LIMIT 1
                        """, [document, tail.parent, tail.rank]) { try $0.string(0) }.first
                }
                if let pair = try dividingBoth(with: local, nextRank: nextRank) {
                    for row in pair.before { base[row.id] = ReplicaRow(document: document, row: row) }
                    for row in pair.after { mine[row.id] = ReplicaRow(document: document, row: row) }
                    return pair.next
                }
                if !split, !local.split, ids == local.ids {
                    // The same separator was removed on both replicas.
                    base = mine
                    return nil
                }
            }
        }
        for id in ids {
            guard base[id]?.document == mine[id]?.document,
                  base[id] == nil || base[id]?.document == document else { return self }
        }
        if split {
            guard base[tail.id] == nil, let old = base[head.id], let edit = mine[head.id],
                  let previous = try divide(old.row), let updated = try divide(edit.row) else { return self }
            for row in previous { base[row.id] = ReplicaRow(document: document, row: row) }
            for row in updated { mine[row.id] = ReplicaRow(document: document, row: row) }
        } else {
            guard let old = combine(base[head.id]?.row ?? head, base[tail.id]?.row ?? tail),
                  let edit = combine(mine[head.id]?.row ?? head, mine[tail.id]?.row ?? tail) else { return self }
            base[head.id] = ReplicaRow(document: document, row: old)
            mine[head.id] = ReplicaRow(document: document, row: edit)
            base[tail.id] = nil
            mine[tail.id] = nil
        }
        return self
    }
}
