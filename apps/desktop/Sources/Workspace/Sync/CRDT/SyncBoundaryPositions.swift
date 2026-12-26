import Foundation

extension SyncRowBoundary {
    func destination(row id: String, column: Int, before: [String: SyncTextPositions],
                     after: [String: SyncTextPositions], preferNext: Bool = false) -> (row: String, column: Int)? {
        guard let value = before[id], ids.contains(id) else { return nil }
        let anchor = value.anchor(at: column, preferNext: preferNext)
        let (target, transformed) = translated(id, anchor)
        guard let current = after[target] else { return nil }
        return (target, current.offset(for: transformed))
    }

    private func translated(_ id: String, _ anchor: SyncTextAnchor) -> (String, SyncTextAnchor) {
        if split {
            let follows = (anchor.key ?? "") > (cut.key ?? "")
            return (follows ? tail.id : head.id, anchor)
        }
        return (whole.id, SyncTextAnchor(key: namespace(id) + (anchor.key ?? ""), preferNext: anchor.preferNext))
    }

    // Translate the inverse, not just the live caret. An inverse spanning both
    // halves needs a structural undo and cannot safely use a single-line ticket.
    func undo(row id: String, content: [WorkspacePart], column: Int, before: [String: SyncTextPositions],
              after: [String: SyncTextPositions]) throws -> (row: String, content: [WorkspacePart], column: Int)? {
        guard ids.contains(id), let value = before[id]?.row else { return nil }
        let inverse = try SyncRow(id: id, parent: value.parent, rank: value.rank, content: content).edited(from: value)
        let base: SyncRow
        let edit: SyncRow
        if split {
            guard let pieces = try divide(value), let previous = try divide(inverse) else { return nil }
            let changed = pieces.indices.filter { pieces[$0] != previous[$0] }
            guard changed.count == 1, let index = changed.first else { return nil }
            base = pieces[index]
            edit = previous[index]
        } else {
            guard let left = before[head.id]?.row, let right = before[tail.id]?.row,
                  let current = combine(left, right),
                  let previous = combine(id == head.id ? inverse : left, id == tail.id ? inverse : right)
            else { return nil }
            base = current
            edit = previous
        }
        guard let peer = after[base.id]?.row else { return nil }
        let merged = try CRDTMerge.body(base: base, local: edit, peer: peer)
        let updated = SyncRow(id: base.id, parent: peer.parent, rank: peer.rank,
                              content: merged.content, crdt: merged.spans)
        let anchor = SyncTextPositions(row: inverse).anchor(at: column)
        let (_, mapped) = translated(id, anchor)
        let offset = SyncTextPositions(row: updated).offset(for: mapped)
        return (base.id, merged.content, offset)
    }
}
