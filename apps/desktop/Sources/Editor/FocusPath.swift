import Foundation

/// The complete ancestry drives breadcrumbs and folds. Only a zoom destination
/// carries a return point, so history is bounded by the current branch depth.
struct FocusPath {
    struct ReturnPoint {
        let depth: Int
        var text: String?
        var column = 0
        var upstream = false
        var offset: CGFloat?

        func column(in current: String) -> Int {
            guard let text, sameUTF8(text, current) else { return 0 }
            return column
        }
    }

    struct Level {
        let id: UInt64
        let wasFolded: Bool
        var back: ReturnPoint?
    }

    private(set) var levels: [Level] = []

    mutating func follow(fromLeaf path: [UInt64], folded: inout Set<UInt64>, back: ReturnPoint?) {
        assert(!path.isEmpty)
        let common = zip(levels, path.reversed()).prefix { $0.id == $1 }.count
        truncate(to: common, folded: &folded)
        for id in path.reversed().dropFirst(common) {
            levels.append(Level(id: id, wasFolded: folded.remove(id) != nil))
        }
        if let back, back.depth == common, let last = levels.indices.last, last >= common {
            levels[last].back = back
        }
        assert(levels.count == path.count && levels.last?.id == path.first)
    }

    // Structural changes drop all visits beyond the common prefix, even when
    // undo moves the same row under a different parent at the same depth.
    mutating func truncate(to depth: Int, folded: inout Set<UInt64>) {
        assert((0...levels.count).contains(depth))
        while levels.count > depth {
            let level = levels.removeLast()
            if level.wasFolded { folded.insert(level.id) }
        }
        assert(levels.count == depth)
    }

    // An explicit parent or breadcrumb click can stop inside a skipped span.
    // Keep its origin, but the old title's caret no longer belongs to this row.
    mutating func ascend(to depth: Int, folded: inout Set<UInt64>) {
        assert(levels.indices.contains(depth))
        let crossed = levels[depth...].first { $0.back != nil }?.back
        truncate(to: depth, folded: &folded)
        if let crossed, crossed.depth < depth, let last = levels.indices.last {
            levels[last].back = ReturnPoint(depth: crossed.depth)
        }
    }

    // Reloads can renumber every local row. A saved jump is valid only while
    // all ancestors up to and including its destination still match.
    mutating func restore(_ history: [(id: String?, back: ReturnPoint?)], id: (UInt64) -> String?) {
        for (index, saved) in history.enumerated() {
            guard levels.indices.contains(index), let original = saved.id,
                  id(levels[index].id) == original else { break }
            levels[index].back = saved.back
        }
    }
}
