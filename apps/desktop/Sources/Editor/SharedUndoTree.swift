import Foundation

/// An inverse changes the author's rows only. A newly arrived branch is kept
/// in its gap, and every row must still have the parent it is meant to keep.
enum SharedUndoTree {
    static func inverse(_ prior: [WorkspaceRow], of authored: [WorkspaceRow],
                        in current: [WorkspaceRow]) throws -> [WorkspaceRow]? {
        let previous = Dictionary(uniqueKeysWithValues: prior.map { ($0.id, $0) })
        let written = Dictionary(uniqueKeysWithValues: authored.map { ($0.id, $0) })
        let live = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        let structural = !sameStructure(prior, authored)
        var result = current
        var combined: [String: [WorkspacePart]] = [:]
        if structural {
            guard let restored = restore(prior, authored, current, previous: previous, written: written) else {
                return nil
            }
            result = restored
            combined = try boundaryContent(prior, authored, current, previous: previous, written: written)
            for added in authored where previous[added.id] == nil {
                guard let row = live[added.id],
                      row.matchesExactly(added) || combined[added.id] != nil else { return nil }
            }
        }
        for i in result.indices {
            let id = result[i].id
            if let content = combined[id] {
                result[i].content = content
                continue
            }
            guard let before = previous[id], let edit = written[id], let now = live[id] else { continue }
            if before.hasSameContent(as: edit) {
                result[i].content = now.content
            } else if now.matchesExactly(edit) {
                result[i].content = before.content
            } else {
                let base = SyncRow(id: id, parent: nil, rank: "8", content: edit.content)
                let peer = SyncRow(id: id, parent: nil, rank: "8", content: now.content)
                let new = try SyncTextPositions(row: peer.edited(from: base))
                result[i].content = try SyncTextPositions(row: base).rebasedContent(before.content, onto: new)
            }
        }
        return result
    }

    private static func sameStructure(_ lhs: [WorkspaceRow], _ rhs: [WorkspaceRow]) -> Bool {
        lhs.elementsEqual(rhs) { $0.id == $1.id && $0.depth == $1.depth }
    }

    private static func restore(_ prior: [WorkspaceRow], _ authored: [WorkspaceRow], _ current: [WorkspaceRow],
                                previous: [String: WorkspaceRow], written: [String: WorkspaceRow]) -> [WorkspaceRow]? {
        if sameStructure(authored, current) { return prior }
        // Refuse a competing move or deletion. The inverse must never resurrect
        // a deleted branch or silently turn another person's child into a root.
        guard current.count > authored.count, let original = parents(of: prior),
              let base = parents(of: authored), let live = parents(of: current) else { return nil }
        var additions: [String: [WorkspaceRow]] = [:]
        var gap: [WorkspaceRow] = []
        var index = 0
        for row in current {
            if written[row.id] != nil {
                guard index < authored.count, authored[index].id == row.id,
                      base[row.id] == live[row.id] else { return nil }
                if previous[row.id] != nil, !gap.isEmpty {
                    additions[row.id] = gap
                    gap = []
                }
                index += 1
            } else {
                guard previous[row.id] == nil else { return nil }
                gap.append(row)
            }
        }
        guard index == authored.count else { return nil }
        var result: [WorkspaceRow] = []
        for row in prior {
            if let extra = additions[row.id] { result += extra }
            result.append(row)
        }
        result += gap
        guard let restored = parents(of: result),
              restored.allSatisfy({ (original[$0.key] ?? live[$0.key]) == $0.value }) else { return nil }
        return result
    }

    // The empty string is the document root. Persisted row IDs are UUIDs.
    private static func parents(of rows: [WorkspaceRow]) -> [String: String]? {
        var path = [""]
        var result: [String: String] = [:]
        for row in rows {
            guard path.indices.contains(row.depth) else { return nil }
            path.removeLast(path.count - row.depth - 1)
            result[row.id] = path[row.depth]
            path.append(row.id)
        }
        return result
    }

    /// A Return moves the suffix rather than creating new text. Undoing it
    /// must move any subsequent changes to that suffix back to the first row.
    private static func boundaryContent(_ prior: [WorkspaceRow], _ authored: [WorkspaceRow],
                                        _ current: [WorkspaceRow], previous: [String: WorkspaceRow],
                                        written: [String: WorkspaceRow]) throws -> [String: [WorkspacePart]] {
        guard abs(prior.count - authored.count) == 1 else { return [:] }
        let split = prior.count < authored.count
        let parts = split ? authored : prior
        let whole = split ? previous : written
        guard let index = parts.firstIndex(where: { whole[$0.id] == nil }), index > 0 else { return [:] }
        let head = parts[index - 1]
        let tail = parts[index]
        guard let source = whole[head.id], source.depth == head.depth,
              tail.depth == head.depth || tail.depth == head.depth + 1,
              let at = current.firstIndex(where: { $0.id == head.id }) else { return [:] }
        func row(_ item: WorkspaceRow) -> SyncRow {
            let isTail = item.id == tail.id
            let parent = isTail && tail.depth > head.depth ? head.id : nil
            return SyncRow(id: item.id, parent: parent, rank: isTail ? "c" : "8", content: item.content)
        }
        let base = row(source)
        guard let boundary = SyncRowBoundary(previous: [base], updated: [row(head), row(tail)]) else { return [:] }
        if split {
            guard at + 1 < current.count, current[at + 1].id == tail.id,
                  let joined = boundary.combine(row(current[at]), row(current[at + 1])) else { return [:] }
            return [head.id: joined.content, tail.id: current[at + 1].content]
        }
        guard !current[at].matchesExactly(source),
              let divided = try boundary.divide(row(current[at]).edited(from: base)) else { return [:] }
        return Dictionary(uniqueKeysWithValues: divided.map { ($0.id, $0.content) })
    }
}
