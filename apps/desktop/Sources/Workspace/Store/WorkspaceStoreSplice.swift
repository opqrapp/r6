import Foundation

extension WorkspaceStore {
    // The preceding visible or hidden row may end a subtree of the left sibling.
    private func spliceBoundary(in document: String, for run: WorkspaceSplice.Run) throws
        -> (parent: String?, left: String?) {
        guard let previous = run.previous else {
            guard run.start == 0, run.depth == 0 else { throw WorkspaceStoreError.invalidRows }
            return (nil, nil)
        }
        guard run.start > 0, run.depth >= 0, previous.depth >= 0,
              (-1...WorkspaceSplice.maxClimb).contains(previous.depth - run.depth) else {
            throw WorkspaceStoreError.invalidRows
        }
        if previous.depth == run.depth - 1 { return (previous.id, nil) }
        var id: String? = previous.id
        var depth = previous.depth
        while let current = id {
            let (parent, rank) = try db.one("SELECT parent_id,rank FROM rows WHERE document_id=? AND id=?",
                                            [document, current]) { try ($0.optional(0), $0.string(1)) }
            guard RowRank.valid(rank) else { throw WorkspaceStoreError.corrupt }
            guard (depth == 0) == (parent == nil) else { throw WorkspaceStoreError.conflict }
            if depth == run.depth { return (parent, rank) }
            id = parent
            depth -= 1
        }
        throw WorkspaceStoreError.conflict
    }

    // Validate every interval under the revision lock before deleting anything.
    func spliceRanks(in document: String, for splice: WorkspaceSplice, deleted: inout [StoredRow]) throws
        -> [(parent: String?, keys: [String])]? {
        func rank(of id: String?, parent: String?) throws -> String? {
            guard let id else { return nil }
            let key = try db.one("SELECT rank FROM rows WHERE document_id=? AND parent_id IS ? AND id=?",
                                 [document, parent, id]) { try $0.string(0) }
            guard RowRank.valid(key) else { throw WorkspaceStoreError.corrupt }
            return key
        }

        let interval = "document_id=? AND parent_id IS ? AND rank>? AND rank<?"
        var ranks: [(parent: String?, keys: [String])] = []
        var deletions: [(bounds: [String?], count: Int)] = []
        for run in splice.runs {
            let (parent, left) = try spliceBoundary(in: document, for: run)
            let right = try rank(of: run.right, parent: parent)
            // Every valid rank lies strictly between the empty string and "g".
            let bounds = [document, parent, left ?? "", right ?? "g"]
            guard (left ?? "") < (right ?? "g"), !run.inserted.isEmpty || !run.removed.isEmpty else {
                throw WorkspaceStoreError.invalidRows
            }
            let rows = try db.query("SELECT id,parent_id,rank,content FROM rows WHERE \(interval) ORDER BY rank",
                                    bounds, StoredRow.init)
            guard rows.map(\.id) == run.removed else { throw WorkspaceStoreError.conflict }
            if !rows.isEmpty {
                deletions.append((bounds, rows.count))
                deleted.append(contentsOf: rows)
            }
            if let keys = RowRank.keys(between: left, and: right, count: run.inserted.count) {
                ranks.append((parent, keys))
            }
        }
        // A single exhausted gap requires the full writer to see the original document.
        guard ranks.count == splice.runs.count else { return nil }
        for deletion in deletions {
            try db.run("DELETE FROM rows WHERE \(interval)", deletion.bounds)
            guard db.changedCount == deletion.count else { throw WorkspaceStoreError.conflict }
        }
        return ranks
    }

    // Only rank exhaustion needs the whole document. Starts refer to the final preorder,
    // so every surviving row is copied once even when earlier gaps changed the offsets.
    func rewriteSplice(in document: String, for splice: WorkspaceSplice) throws -> LocalEdit {
        var remaining = try snapshot(document).rows[...]
        var rows: [WorkspaceRow] = []
        rows.reserveCapacity(remaining.count)
        var updates: [String: WorkspaceRow] = [:]
        for row in splice.updated {
            guard updates.updateValue(row, forKey: row.id) == nil else { throw WorkspaceStoreError.invalidRows }
        }
        func copySurvivors(_ count: Int) throws {
            guard (0...remaining.count).contains(count) else { throw WorkspaceStoreError.conflict }
            for row in remaining.prefix(count) {
                let current = updates.removeValue(forKey: row.id) ?? row
                guard current.depth == row.depth else { throw WorkspaceStoreError.invalidRows }
                rows.append(current)
            }
            remaining.removeFirst(count)
        }
        for run in splice.runs {
            guard run.start >= rows.count else { throw WorkspaceStoreError.invalidRows }
            try copySurvivors(run.start - rows.count)
            guard rows.last?.id == run.previous?.id, rows.last?.depth == run.previous?.depth else {
                throw WorkspaceStoreError.conflict
            }
            let removed = remaining.prefix(run.removed.count)
            guard removed.lazy.map(\.id).elementsEqual(run.removed) else { throw WorkspaceStoreError.conflict }
            remaining.removeFirst(removed.count)
            if let right = run.right, remaining.first?.id != right { throw WorkspaceStoreError.conflict }
            rows.append(contentsOf: run.inserted)
        }
        try copySurvivors(remaining.count)
        guard updates.isEmpty else { throw WorkspaceStoreError.conflict }
        return try writeRows(document, rows: rows)
    }
}
