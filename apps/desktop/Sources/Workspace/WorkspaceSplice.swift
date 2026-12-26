import Foundation

/// Surviving rows retain their order and parents. Each run lies between surviving siblings.
struct WorkspaceSplice: Sendable {
    static let maxClimb = 64

    struct Run: Sendable {
        let start: Int
        let depth: Int
        let previous: WorkspaceRowIdentity?
        let right: String?
        let inserted: [WorkspaceRow]
        let removed: [String]
    }

    let runs: [Run]
    let updated: [WorkspaceRow]

    init?(edits: WorkspaceEdits, source: OutlineRows, export: WorkspaceContent.Export) throws {
        guard let (regions, content) = edits.merged() else { return nil }
        try self.init(regions: regions, content: content, count: source.count, identity: { index in
            let row = source[index]
            guard let id = export.ids[row.id] else { throw WorkspaceStoreError.invalidRows }
            return WorkspaceRowIdentity(id: id, depth: row.depth)
        }, row: { try export.row(source[$0]) })
    }

    init?(regions: [WorkspaceEdits.Region], content: IndexSet, count: Int,
          identity: (Int) throws -> WorkspaceRowIdentity, row: (Int) throws -> WorkspaceRow) rethrows {
        guard count > 0, (content.last ?? 0) < count else { return nil }
        var positions: [String: (region: Int, offset: Int)] = [:]
        var oldCount = count
        for (index, region) in regions.enumerated() {
            guard region.current.lowerBound >= 0, region.current.upperBound <= count else { return nil }
            oldCount += region.original.count - region.current.count
            for (offset, old) in region.original.enumerated() {
                guard positions.updateValue((index, offset), forKey: old.id) == nil else { return nil }
            }
        }
        // Limit per-gap SQL lookups for dense changes.
        let runLimit = max(8, oldCount / 8)
        let updateLimit = max(32, oldCount / 2)
        guard oldCount > 0, content.count <= updateLimit else { return nil }
        var runs: [Run] = []
        var updated = try content.map(row)
        var added = Set<String>()
        for (index, region) in regions.enumerated() {
            let old = region.original
            var oldStart = 0
            var newStart = region.current.lowerBound

            func appendRun(until oldEnd: Int, _ newEnd: Int) throws -> Bool {
                guard runs.count < runLimit else { return false }
                let removed = old[oldStart..<oldEnd]
                let inserted = try (newStart..<newEnd).map(row)
                let previous = newStart > 0 ? try identity(newStart - 1) : nil
                let next = newEnd < count ? try identity(newEnd) : nil
                // A deeper successor would be adopted or orphaned by this edit.
                guard let depth = removed.first?.depth ?? inserted.first?.depth,
                      depth >= 0, (next?.depth ?? 0) <= depth,
                      (-1...Self.maxClimb).contains((previous?.depth ?? -1) - depth),
                      removed.allSatisfy({ $0.depth == depth }), inserted.allSatisfy({ $0.depth == depth })
                else { return false }
                runs.append(Run(start: newStart, depth: depth, previous: previous,
                                right: next?.depth == depth ? next?.id : nil,
                                inserted: inserted, removed: removed.map(\.id)))
                return true
            }

            for current in region.current {
                let item = try identity(current)
                guard let previous = positions[item.id] else {
                    guard !item.id.isEmpty, added.insert(item.id).inserted else { return nil }
                    continue
                }
                guard previous.region == index, previous.offset >= oldStart, old[previous.offset].depth == item.depth
                else { return nil }
                if previous.offset != oldStart || newStart != current {
                    guard try appendRun(until: previous.offset, current) else { return nil }
                }
                guard updated.count < updateLimit else { return nil }
                updated.append(try row(current))
                oldStart = previous.offset + 1
                newStart = current + 1
            }
            if oldStart != old.count || newStart != region.current.upperBound {
                guard try appendRun(until: old.count, region.current.upperBound) else { return nil }
            }
        }
        self.runs = runs
        self.updated = updated
    }
}
