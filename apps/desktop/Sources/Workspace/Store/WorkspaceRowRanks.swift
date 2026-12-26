import Foundation

extension WorkspaceStore {
    // A full save may contain moves across several parents. Retain a longest
    // increasing subsequence of old ranks independently for each sibling list.
    static func siblingRanks(_ previous: [String?]) throws -> [String] {
        var tails: [(rank: String, index: Int)] = []
        var predecessors = [Int?](repeating: nil, count: previous.count)
        for (index, old) in previous.enumerated() {
            guard let old else { continue }
            var low = 0
            var high = tails.count
            while low < high {
                let middle = low + (high - low) / 2
                if tails[middle].rank < old { low = middle + 1 }
                else { high = middle }
            }
            if low > 0 { predecessors[index] = tails[low - 1].index }
            if low == tails.count { tails.append((old, index)) }
            else { tails[low] = (old, index) }
        }

        var result = [String](repeating: "", count: previous.count)
        var anchor = tails.last?.index
        while let index = anchor {
            guard let key = previous[index] else { throw WorkspaceStoreError.corrupt }
            result[index] = key
            anchor = predecessors[index]
        }
        var start = 0
        while start < result.count {
            if !result[start].isEmpty { start += 1; continue }
            var end = start
            while end < result.count && result[end].isEmpty { end += 1 }
            let left = start == 0 ? nil : result[start - 1]
            let right = end == result.count ? nil : result[end]
            guard let keys = RowRank.keys(between: left, and: right, count: end - start) else {
                // The key length bound was reached. Reassign only this parent's ranks.
                guard let reset = RowRank.keys(between: nil, and: nil, count: result.count) else {
                    throw WorkspaceStoreError.invalidRows
                }
                return reset
            }
            result.replaceSubrange(start..<end, with: keys)
            start = end
        }
        return result
    }
}
