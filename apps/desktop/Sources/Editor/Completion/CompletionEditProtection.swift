import AppKit

extension OutlineEditor {
    var canEditVisibleRows: Bool { isEditable && !completionScopeIsEmpty }

    func containsHiddenCompletedRows(in range: ClosedRange<Int>) -> Bool {
        guard hidesCompletedRows, outline.rows.hasChecked else { return false }
        return completedBranch(containing: range.lowerBound) != nil ||
            outline.rows[range].contains { $0.style == .checked }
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
        if let completed = completedBranch(containing: start) {
            start = branch(completed).upperBound
        }
        var index = start
        while index <= range.upperBound {
            if outline.rows[index].style == .checked {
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

    func protectCompletedRowDeletion(_ groups: [ClosedRange<Int>]) -> Bool {
        guard hidesCompletedRows, outline.rows.hasChecked else { return false }
        for selection in selectedLineGroups {
            let first = lines[selection.lowerBound].row
            let last = lines[selection.upperBound].row
            if protectCompletedRows(in: first...last) { return true }
        }
        // Removing a visible parent can promote descendants beyond the selection.
        return groups.contains {
            protectCompletedRows(in: $0.lowerBound...(branch($0.upperBound).upperBound - 1))
        }
    }
}
