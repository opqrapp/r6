import Foundation

extension WorkspaceStore {
    @discardableResult
    func transfer(row: String, from: String, revision: Int64, to: String,
                  targetRevision: Int64, copy: Bool,
                  validateTarget: ([WorkspaceRow]) throws -> Void = { _ in }) throws -> String {
        guard from != to else { throw WorkspaceStoreError.invalidRows }
        return try localWrite { edits in
            let source = try snapshot(from)
            let target = try snapshot(to)
            guard source.revision == revision, target.revision == targetRevision else {
                throw WorkspaceStoreError.conflict
            }
            var remaining = source.rows
            guard let start = remaining.firstIndex(where: { $0.id == row }) else {
                throw WorkspaceStoreError.invalidRows
            }
            let level = remaining[start].depth
            var end = start + 1
            while end < remaining.count && remaining[end].depth > level { end += 1 }
            let branch = remaining[start..<end].map { item in
                WorkspaceRow(id: copy ? UUID().uuidString : item.id, depth: item.depth - level, content: item.content)
            }
            let combined = target.rows + branch
            try validateTarget(combined)
            if !copy {
                remaining.removeSubrange(start..<end)
                if remaining.isEmpty { remaining.append(Self.blankRow()) }
                var sourceEdit = try writeRows(from, rows: remaining)
                try updatePageTitle(&sourceEdit)
                edits.append(sourceEdit)
                _ = try advance(from, revision)
            }
            edits.append(try writeRows(to, rows: combined))
            _ = try advance(to, targetRevision)
            return branch[0].id
        }
    }
}
