import AppKit

extension OutlineEditor {
    struct Line {
        let row: Int
        fileprivate(set) var start: Int
        let controls: RowLayout.Controls
    }

    // Without folds or focus, the visible and underlying row indices
    // coincide. Retain the previous offsets until TextKit has replaced the old range.
    struct VisibleLines: RandomAccessCollection {
        private(set) var direct: OutlineRows?
        private var projected: [Line]
        private var numbers: [Int: Int] = [:]

        init(_ rows: OutlineRows) {
            direct = rows
            projected = []
            guard rows.numberedCount > 0 else { return }
            numbers.reserveCapacity(rows.numberedCount)
            for index in rows.numberedIndices() {
                let depth = rows[index].depth
                var number = 1
                if let previous = rows.previousBoundary(before: index, depth: depth),
                   let prior = numbers[previous], rows[previous].depth == depth {
                    number += prior
                }
                numbers[index] = number
            }
        }

        init(_ lines: [Line]) {
            projected = lines
        }

        var startIndex: Int { 0 }
        var endIndex: Int { direct?.count ?? projected.count }

        subscript(index: Int) -> Line {
            guard let rows = direct else { return projected[index] }
            let row = rows[index]
            let parent = index + 1 < rows.count && rows[index + 1].depth > row.depth
            return Line(row: index, start: rows.start(index),
                        controls: .init(parent: parent, collapsed: false, focused: false, style: row.style,
                                        number: row.style == .numbered ? numbers[index]! : 0))
        }

        // A structural edit can renumber later siblings across entire subtrees.
        // Include the last changed marker in the paragraph update (e.g. 9 to 10).
        func renumberedSuffix(from end: Int, previous: VisibleLines, oldEnd: Int) -> Int {
            assert(direct != nil && previous.direct != nil)
            var extra = 0
            for (index, number) in numbers where index >= end {
                let offset = index - end
                if previous.numbers[oldEnd + offset] != number { extra = Swift.max(extra, offset + 1) }
            }
            return extra
        }

        private func lowerBound(for row: Int) -> Int {
            var low = 0, high = projected.count
            while low < high {
                let mid = (low + high) / 2
                if projected[mid].row < row { low = mid + 1 }
                else { high = mid }
            }
            return low
        }

        func index(ofRow row: Int) -> Int? {
            if direct != nil { return row }
            let i = lowerBound(for: row)
            return i < projected.count && projected[i].row == row ? i : nil
        }

        func previousRow(before row: Int) -> Int? {
            if direct != nil { return row > 0 ? row - 1 : nil }
            let i = lowerBound(for: row)
            return i > 0 ? projected[i - 1].row : nil
        }

        mutating func textChanged(in rows: OutlineRows, at row: Int, by delta: Int) {
            if direct != nil {
                direct = rows
            } else if delta != 0 {
                for i in projected.indices.reversed() {
                    if projected[i].row <= row { break }
                    projected[i].start += delta
                }
            }
        }
    }

    func visibleLines(in range: Range<Int>, base: Int) -> (VisibleLines, Int) {
        let rows = outline.rows, focused = focusID, folded = visibility.folded
        // For dense lists one sequential pass costs less than seeking each sibling.
        if focused == nil, folded.isEmpty, rows.numberedCount <= rows.count / 64 {
            assert(range == rows.indices && base == 0)
            return (VisibleLines(rows), rows.maxDepth)
        }
        var visible: [Line] = []
        visible.reserveCapacity(folded.isEmpty ? range.count : min(range.count, lines.count))
        var deepest = 0
        var numbers = ListNumbers(rows: rows, startingAt: range.lowerBound)
        var offset = 0
        var i = range.lowerBound
        var iterator = rows.makeIterator(startingAt: i)
        var current = iterator.next()
        while i < range.upperBound, let row = current {
            current = iterator.next()
            deepest = max(deepest, row.depth - base)
            let parent = (current?.depth ?? 0) > row.depth
            let controls = RowLayout.Controls(parent: parent, collapsed: parent && folded.contains(row.id),
                                              focused: row.id == focused, style: row.style,
                                              number: numbers.next(row.style, depth: row.depth - base))
            visible.append(Line(row: i, start: offset, controls: controls))
            offset += row.text.utf16.count + 1
            i += 1
            if controls.collapsed {
                i = rows.boundary(from: i, depth: row.depth)
                iterator = rows.makeIterator(startingAt: i)
                current = iterator.next()
            }
        }
        assert(i == range.upperBound)
        assert(!visible.isEmpty && visible.first?.start == 0)
        return (VisibleLines(visible), deepest)
    }
}
