import Foundation

// Keep each edit in the coordinates the editor used. Only preparation needs to
// compose them, so typing never shifts the ranges of earlier structural edits.
struct WorkspaceEdits: Sendable {
    private struct Replacement: Sendable {
        let contentBefore: IndexSet
        let start: Int
        let removed: [WorkspaceRowIdentity]
        let inserted: Int
    }

    private var replacements: [Replacement] = []
    private var content = IndexSet()
    private(set) var hints: [Int: CRDTEditHint] = [:]
    private var full = false
    var isEmpty: Bool { !full && replacements.isEmpty && content.isEmpty }
    var contentOnly: IndexSet? { !full && replacements.isEmpty ? content : nil }

    mutating func record(_ change: WorkspaceChange) {
        guard !full else { return }
        switch change {
        case .content(let row, let hint):
            // A missing interval invalidates this row until the next save.
            if replacements.isEmpty, let hint {
                hints[row] = content.contains(row) ? hints[row]?.followed(by: hint) : hint
            } else {
                hints[row] = nil
            }
            content.insert(row)
        case .contentRows(let indices):
            if !hints.isEmpty { hints = hints.filter { !indices.contains($0.key) } }
            content.formUnion(indices)
        case let .replace(start, removed, inserted) where replacements.count < 64:
            hints.removeAll()
            replacements.append(Replacement(contentBefore: content, start: start, removed: removed, inserted: inserted))
            content = []
        default:
            hints.removeAll()
            full = true
        }
    }

    // Each region replaces 'original' from the last committed version with the
    // rows in 'current'. Adjacent regions share no surviving anchor, so merge them.
    struct Region {
        var current: Range<Int>
        var original: [WorkspaceRowIdentity]
    }

    func merged() -> (regions: [Region], content: IndexSet)? {
        guard !full else { return nil }
        var regions: [Region] = []
        var indices = IndexSet()
        for edit in replacements {
            let old = edit.start..<(edit.start + edit.removed.count)
            let delta = edit.inserted - edit.removed.count
            indices.formUnion(edit.contentBefore)
            indices.remove(integersIn: old)
            if delta != 0 { indices.shift(startingAt: old.upperBound, by: delta) }

            let first = regions.firstIndex { $0.current.upperBound >= old.lowerBound } ?? regions.count
            let end = regions[first...].firstIndex { $0.current.lowerBound > old.upperBound } ?? regions.count
            var original = edit.removed
            var start = old.lowerBound
            var limit = old.upperBound
            // Undo earlier replacements inside this edit, from right to left so
            // offsets in 'removed' stay valid. Empty ranges represent deletions.
            for region in regions[first..<end].reversed() {
                let overlap = region.current.clamped(to: old)
                let lower = overlap.lowerBound - edit.start
                original.replaceSubrange(lower..<(lower + overlap.count), with: region.original)
                start = min(start, region.current.lowerBound)
                limit = max(limit, region.current.upperBound)
            }
            if delta != 0 {
                for i in end..<regions.count {
                    let range = regions[i].current
                    regions[i].current = (range.lowerBound + delta)..<(range.upperBound + delta)
                }
            }
            let region = Region(current: start..<(limit + delta), original: original)
            regions.replaceSubrange(first..<end, with: [region])
        }
        indices.formUnion(content)
        for region in regions { indices.remove(integersIn: region.current) }
        return (regions, indices)
    }
}
