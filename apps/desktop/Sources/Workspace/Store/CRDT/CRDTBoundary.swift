import Foundation

extension WorkspaceStore {
    // The editor captures anchors just before the receive transaction. Find
    // the same predecessor as rewindPending, without modifying the live rows.
    func syncRowBoundary(_ operation: SyncOperation, rewound: Bool = false) throws -> SyncRowBoundary? {
        guard operation.changes.count == 1, let change = operation.changes.first, change.base != nil,
              change.removed.count <= 1 else { return nil }
        let updated = Array(change.rows.prefix(2 - change.removed.count))
        guard updated.allSatisfy({ $0.crdt != nil }) else { return nil }
        var unresolved = Set(updated.map(\.id) + change.removed)
        guard unresolved.count == 2 else { return nil }
        var prior: [SyncRow] = []
        var local: SyncRowBoundary?
        if !rewound {
            let _: [Void] = try db.query("""
                SELECT b.changes,o.payload,p.mergeable FROM sync_pending p JOIN sync_previous b ON b.position=p.position
                JOIN sync_outbox o ON o.position=p.position
                WHERE p.entry=? ORDER BY p.position
                """, [change.id]) { item in
                    guard !unresolved.isEmpty else { return }
                    let data = try Data(item.string(0).utf8)
                    let previous = try JSONDecoder().decode([SyncChange].self, from: data)
                    guard let entry = previous.first(where: { $0.id == change.id }) else { return }
                    unresolved.subtract(entry.removed)
                    let relevant = entry.rows.filter { unresolved.remove($0.id) != nil }
                    prior.append(contentsOf: relevant)
                    let mergeable = try item.number(2) != 0
                    guard !relevant.isEmpty, local == nil, previous.count == 1,
                          entry.removed.count == 1 || (entry.rows.count >= 2 && !mergeable),
                          let edit = try SyncOperation.decode(item.string(1)).changes.first else { return }
                    local = try SyncRowBoundary.recorded(previous: entry.rows, updated: edit.rows)
                }
        }
        for id in unresolved {
            if let value = try currentReplica(id), value.document == change.id { prior.append(value.row) }
        }
        guard let boundary = try SyncRowBoundary.recorded(previous: prior, updated: updated) else { return nil }
        // The editor already shows the pending break. Its cursor and undo
        // anchors must follow the same transformed boundary as the outbox.
        if let local, let pair = try boundary.crossing(local) {
            var projected = boundary.split ? pair.division : pair.join
            projected.rekeyedHead = boundary.head.id
            return projected
        }
        return boundary
    }

    // The pending operation changed the boundary. Apply that same boundary to
    // the peer's edited row(s), preserving every current key on the right side.
    func moveLocalBoundary(base: inout [String: ReplicaRow], mine: inout [String: ReplicaRow]) throws {
        guard abs(base.count - mine.count) == 1, let document = base.values.first?.document,
              base.values.allSatisfy({ $0.document == document }),
              mine.values.allSatisfy({ $0.document == document }) else { return }
        let updated = mine.values.map(\.row)
        guard let boundary = try SyncRowBoundary.recorded(previous: base.values.map(\.row), updated: updated),
              let first = try currentReplica(boundary.head.id), first.document == document else { return }
        let second = try currentReplica(boundary.tail.id)
        if boundary.split {
            guard second == nil, first.row.crdt != nil,
                  let pieces = try boundary.divideForReplay(first.row) else { return }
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
                          in store: WorkspaceStore, rekey: inout String?) throws -> Self? {
        guard let first = base[head.id] ?? base[tail.id] else { return self }
        let document = first.document
        if abs(base.count - mine.count) == 1, base.values.allSatisfy({ $0.document == document }),
           mine.values.allSatisfy({ $0.document == document }) {
            let updated = mine.values.map(\.row)
            if let local = try Self.recorded(previous: base.values.map(\.row), updated: updated) {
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
                if let pair = try crossing(local) {
                    // The first row gained or lost a join prefix. Subsequent
                    // queued edits on it still use their original coordinates.
                    if split {
                        rekey = head.id
                        mine[tail.id] = ReplicaRow(document: document, row: pair.join.whole)
                        base[head.id] = nil
                        mine[head.id] = nil
                        base[tail.id] = ReplicaRow(document: document, row: tail)
                        return pair.division
                    }
                    // The local split may also have edited the row the peer
                    // just joined. Consume that edit here instead of reviving it.
                    var right = pair.join.whole
                    if let edited = mine[tail.id] {
                        guard let joined = pair.join.combine(pair.join.head, edited.row) else { return self }
                        right = joined
                    }
                    rekey = head.id
                    base[tail.id] = nil
                    mine[tail.id] = nil
                    mine[right.id] = ReplicaRow(document: document, row: right)
                    base[head.id] = ReplicaRow(document: document, row: whole)
                    mine[head.id] = ReplicaRow(document: document, row: pair.left)
                    return pair.join
                }
                if !split, !local.split, ids == local.ids {
                    // The same separator was removed on both replicas.
                    for id in ids { base[id] = mine[id] }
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
