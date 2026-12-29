import AppKit

extension OutlineEditor {
    struct Line {
        let row: Int
        fileprivate(set) var start: Int
        fileprivate(set) var controls: RowLayout.Controls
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

    func isHiddenCompletion(_ row: Row) -> Bool {
        hidesCompletedRows && row.style == .checked && !isPendingCompletion(row.id)
    }

    func completedBranch(containing row: Int) -> Int? {
        completionRoots(containing: row).checked
    }

    func hiddenCompletedBranch(containing row: Int) -> Int? {
        guard hidesCompletedRows else { return nil }
        return completionRoots(containing: row).hidden
    }

    // A pending parent dims its visible children, but an already hidden child stays hidden.
    private func completionRoots(containing row: Int) -> (checked: Int?, hidden: Int?) {
        let rows = outline.rows
        assert(rows.indices.contains(row))
        guard rows.hasChecked else { return (nil, nil) }
        let item = rows[row]
        var checked = item.style == .checked ? row : nil
        var hidden = isHiddenCompletion(item) ? row : nil
        var index = row, depth = item.depth
        while depth > 0, let parent = rows.previousBoundary(before: index, depth: depth - 1) {
            let item = rows[parent]
            if item.style == .checked { checked = parent }
            if isHiddenCompletion(item) { hidden = parent }
            index = parent
            depth = item.depth
        }
        return (checked, hidden)
    }

    func visibleLines(in range: Range<Int>, base: Int, emptyAnchor: Int) -> (VisibleLines, Int) {
        let rows = outline.rows, focused = focusID, folded = visibility.folded
        assert(range.contains(emptyAnchor) && rows[range.lowerBound].depth == base)
        completionScopeIsEmpty = false
        // For dense lists one sequential pass costs less than seeking each sibling.
        if focused == nil, folded.isEmpty, !rows.hasChecked, rows.numberedCount <= rows.count / 64 {
            assert(range == rows.indices && base == 0)
            return (VisibleLines(rows), rows.maxDepth)
        }
        var visible: [Line] = []
        let hidesCompleted = hidesCompletedRows && rows.hasChecked
        visible.reserveCapacity(folded.isEmpty && !hidesCompleted ? range.count : min(range.count, lines.count))
        var parentLines: [Int] = []
        var deepest = 0
        var numbers = ListNumbers(rows: rows, startingAt: range.lowerBound)
        var offset = 0
        var i = range.lowerBound
        // The focused row can inherit completion from a parent outside the current scope.
        let roots = completionRoots(containing: i)
        var completedEnd = roots.checked.map { $0 < i } == true ? range.upperBound : i
        if let hidden = roots.hidden, hidden < i { i = range.upperBound }
        var iterator = rows.makeIterator(startingAt: i)
        var current = iterator.next()
        while i < range.upperBound, let row = current {
            current = iterator.next()
            let inheritedCompletion = i < completedEnd
            let depth = row.depth - base
            let number = numbers.next(row.style, depth: depth)
            let hidden = isHiddenCompletion(row)
            if hidesCompleted {
                // Only the immediate parent gets a ring. Skipped subtrees never enter this path.
                while parentLines.count > depth { parentLines.removeLast() }
                assert(parentLines.count == depth)
                if let parent = parentLines.last {
                    if hidden { visible[parent].controls.hiddenCompletedChildCount += 1 }
                    // Once a child is visible, the parent is no longer the last visible line.
                    visible[parent].controls.allChildrenHidden = hidden && parent == visible.indices.last
                }
            }
            if hidden {
                i = rows.boundary(from: rows.index(after: i), depth: row.depth)
                iterator = rows.makeIterator(startingAt: i)
                current = iterator.next()
                continue
            }
            deepest = max(deepest, depth)
            let parent = (current?.depth ?? 0) > row.depth
            let controls = RowLayout.Controls(parent: parent, collapsed: parent && folded.contains(row.id),
                                              focused: row.id == focused, style: row.style,
                                              number: number, inheritedCompletion: inheritedCompletion)
            if hidesCompleted && parent && !controls.collapsed { parentLines.append(visible.count) }
            visible.append(Line(row: i, start: offset, controls: controls))
            offset += row.text.utf16.count + 1
            i += 1
            if controls.collapsed {
                i = rows.boundary(from: i, depth: row.depth)
                iterator = rows.makeIterator(startingAt: i)
                current = iterator.next()
            } else if parent, !inheritedCompletion, row.style == .checked {
                completedEnd = rows.boundary(from: i, depth: row.depth)
            }
        }
        assert(i == range.upperBound)
        if visible.isEmpty {
            // Keep TextKit and selection restoration anchored to a source row while the pane shows its empty state.
            assert(hidesCompleted)
            completionScopeIsEmpty = true
            let anchor = rows[emptyAnchor]
            let parent = hasChildren(emptyAnchor)
            let inheritedCompletion = completedBranch(containing: emptyAnchor).map { $0 < emptyAnchor } == true
            let controls = RowLayout.Controls(parent: parent, collapsed: parent && folded.contains(anchor.id),
                                              focused: anchor.id == focused, style: anchor.style, number: 0,
                                              inheritedCompletion: inheritedCompletion)
            return (VisibleLines([Line(row: emptyAnchor, start: 0, controls: controls)]), 0)
        }
        assert(visible.first?.start == 0 && rows[visible[0].row].depth == base)
        return (VisibleLines(visible), deepest)
    }
}
