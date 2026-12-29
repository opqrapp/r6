import AppKit

extension OutlineEditor {
    var canEditVisibleRows: Bool { isEditable && !completionScopeIsEmpty }

    func containsHiddenCompletedRows(in range: ClosedRange<Int>) -> Bool {
        guard hidesCompletedRows, outline.rows.hasChecked else { return false }
        return hiddenCompletedBranch(containing: range.lowerBound) != nil ||
            outline.rows[range].contains { isHiddenCompletion($0) }
    }

    func protectCompletedRows(in range: ClosedRange<Int>) -> Bool {
        guard containsHiddenCompletedRows(in: range) else { return false }
        protectedKey = NSApp.currentEvent?.type == .keyDown ? NSApp.currentEvent?.keyCode : nil
        warn("숨겨진 완료 항목이 있습니다. 완료된 항목을 표시한 뒤 다시 선택하세요.")
        return true
    }

    // Folded children normally belong to a copy. Completion filtering also
    // applies inside folded branches whose rows are absent from the projection.
    func excludingHiddenCompletedRows(from range: ClosedRange<Int>) -> [ClosedRange<Int>] {
        guard containsHiddenCompletedRows(in: range) else { return [range] }
        var visible: [ClosedRange<Int>] = []
        var start = range.lowerBound
        if let completed = hiddenCompletedBranch(containing: start) {
            start = branch(completed).upperBound
        }
        var index = start
        while index <= range.upperBound {
            if isHiddenCompletion(outline.rows[index]) {
                if start < index { visible.append(start...(index - 1)) }
                index = branch(index).upperBound
                start = index
            } else {
                index += 1
            }
        }
        if start < index { visible.append(start...(index - 1)) }
        return visible
    }

    // A selection ending on a child can still remove or move its parent.
    // Include descendants of the shallowest selected level, not just the last row.
    func protectCompletedDescendants(of range: ClosedRange<Int>, outdenting: Bool = false) -> Bool {
        guard hidesCompletedRows, outline.rows.hasChecked else { return false }
        let rows = outline.rows
        let depth = rows[range].reduce(Int.max) { min($0, $1.depth) }
        let start = rows.index(after: range.upperBound)
        var end = rows.boundary(from: start, depth: depth)
        if start < end, protectCompletedRows(in: start...rows.index(before: end)) { return true }

        // A text outdent also makes the remaining siblings children of the lifted row.
        guard outdenting, depth > 0 else { return false }
        while end < rows.count, rows[end].depth == depth {
            if isHiddenCompletion(rows[end]) { return protectCompletedRows(in: end...end) }
            end = branch(end).upperBound
        }
        return false
    }

    func protectCompletedRowDeletion(_ groups: [ClosedRange<Int>]) -> Bool {
        guard hidesCompletedRows, outline.rows.hasChecked else { return false }
        for selection in selectedLineGroups {
            let first = lines[selection.lowerBound].row
            let last = lines[selection.upperBound].row
            if protectCompletedRows(in: first...last) { return true }
        }
        // Removing a visible parent can promote descendants beyond the selection.
        return groups.contains {
            protectCompletedRows(in: $0) || protectCompletedDescendants(of: $0)
        }
    }
}
