import Foundation

struct WorkspaceRowIdentity: Sendable {
    let id: String
    let depth: Int
}

// Indices are relative to the tree immediately before this edit, including hidden rows.
enum WorkspaceChange: Sendable {
    case content(Int, hint: CRDTEditHint? = nil)
    case contentRows(IndexSet)
    case replace(start: Int, removed: [WorkspaceRowIdentity], inserted: Int)
    case all

    var replacedRange: NSRange? {
        guard case .content(_, let hint) = self else { return nil }
        return hint?.range
    }
}

extension WorkspaceContent {
    func updateIDs(from previous: Outline, to tree: Outline, restoring restored: WorkspaceIDs?) -> WorkspaceChange {
        func fullUpdate() -> WorkspaceChange {
            if let restored { ids = restored }
            else { updateIDs(tree.rows) }
            return .all
        }

        // Bound work on the input path even for a paste or a widely separated selection.
        guard let (before, after, content) = tree.change(from: previous),
              ids.count == previous.rows.count else { return fullUpdate() }
        if let content, content.count <= 128 {
            assert(previous.rows.count == tree.rows.count)
            return .contentRows(content)
        }
        guard (1...128).contains(max(before.count, after.count)) else { return fullUpdate() }
        assert(before.lowerBound == after.lowerBound)
        let old = previous.rows[before]
        var removed: [WorkspaceRowIdentity] = []
        removed.reserveCapacity(old.count)
        for row in old {
            guard let id = ids[row.id] else { return fullUpdate() }
            removed.append(WorkspaceRowIdentity(id: id, depth: row.depth))
        }

        if let restored {
            ids = restored
        } else {
            // A split or join can retain one side's identity. Keep the map shared with
            // undo when the affected rows merely move or change content.
            let current = Set(tree.rows[after].map(\.id))
            for row in old where !current.contains(row.id) { ids[row.id] = nil }
            for id in current where ids[id] == nil { ids[id] = UUID().uuidString }
        }
        assert(ids.count == tree.rows.count)
        return .replace(start: before.lowerBound, removed: removed, inserted: after.count)
    }
}
