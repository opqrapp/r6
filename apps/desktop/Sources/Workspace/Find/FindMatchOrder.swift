import Foundation

extension FindMatcher {
    // Keep the snapshot's outline order within each document. Comments may arrive
    // separately, including from the other side of a local/remote merge.
    static func documents(_ items: [FindItem], preferred: FindDocumentID?,
                          deadline: ContinuousClock.Instant? = nil) -> [[Int]]? {
        var positions = [FindDocumentID: Int]()
        var groups = [[Int]]()
        var anchored = Set<Int>()
        if let preferred {
            positions[preferred] = groups.count
            groups.append([])
        }
        for index in items.indices {
            if Task.isCancelled { return [] }
            if let deadline, ContinuousClock.now >= deadline { return nil }
            let id = items[index].id.document
            let position = positions[id] ?? groups.count
            if position == groups.count {
                positions[id] = position
                groups.append([])
            }
            if items[index].id.target == .title {
                groups[position].insert(index, at: 0)
            } else {
                groups[position].append(index)
            }
            if items[index].anchor != nil { anchored.insert(position) }
        }
        for position in anchored {
            if Task.isCancelled { return [] }
            if let deadline, ContinuousClock.now >= deadline { return nil }
            groups[position] = interleaveComments(groups[position], in: items)
        }
        return groups
    }

    private static func interleaveComments(_ indices: [Int], in items: [FindItem]) -> [Int] {
        var byRow = [String: [Int]]()
        for index in indices {
            if let anchor = items[index].anchor { byRow[anchor.row, default: []].append(index) }
        }
        var ordered = [Int]()
        ordered.reserveCapacity(indices.count)
        var remaining = indices[...]
        while let index = remaining.popFirst() {
            if Task.isCancelled { return [] }
            if items[index].id.target == .title {
                ordered.append(index)
                continue
            }
            guard let row = items[index].bodyPosition?.row else { continue }
            guard let comments = byRow.removeValue(forKey: row) else {
                ordered.append(index)
                continue
            }
            var parts = [index]
            while let next = remaining.first, items[next].bodyPosition?.row == row {
                parts.append(next)
                remaining.removeFirst()
            }
            // Equal offsets keep attachment name, caption, then conversation in source order.
            parts.append(contentsOf: comments)
            parts.sort { items[$0].offset < items[$1].offset }
            ordered.append(contentsOf: parts)
        }
        for index in indices where items[index].bodyPosition == nil && items[index].id.target != .title {
            if let anchor = items[index].anchor, byRow[anchor.row] == nil { continue }
            ordered.append(index)
        }
        assert(ordered.count == indices.count)
        return ordered
    }

    // A text part can contain several occurrences, with a comment between them.
    // Only that part's trailing hits can move when the next comment arrives.
    struct MatchPage {
        let limit: Int
        private var hits: [FindHit] = []
        private var more = false

        init(limit: Int) {
            assert(limit >= 0)
            self.limit = limit
        }

        var result: FindResults { FindResults(hits: hits, more: more) }

        func needs(_ item: FindItem) -> Bool {
            !more || (hits.last.map { item.precedes($0) } ?? false)
        }

        mutating func append(_ hit: FindHit) {
            var index = hits.endIndex
            if hit.item.anchor != nil {
                while index > 0, hit.item.precedes(hits[index - 1]) { index -= 1 }
            }
            if hits.count == limit {
                more = true
                if index == limit { return }
                hits.removeLast()
            }
            hits.insert(hit, at: index)
        }
    }
}

private extension FindItem {
    var bodyPosition: Anchor? {
        switch id.target {
        case .row(let row, let offset), .attachment(let row, let offset, _):
            return Anchor(row: row, offset: offset)
        case .title, .comment: return nil
        }
    }

    var offset: Int { anchor?.offset ?? bodyPosition?.offset ?? 0 }

    func precedes(_ hit: FindHit) -> Bool {
        guard let anchor, case .row(let row, let base) = hit.item.id.target,
              anchor.row == row, id.document == hit.item.id.document,
              let range = hit.ranges.first else { return false }
        return anchor.offset < base + range.location
    }
}
