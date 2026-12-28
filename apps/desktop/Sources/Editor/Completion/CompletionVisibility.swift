import AppKit

extension OutlineEditor {
    var hidesCompletedRows: Bool { visibility.hidesCompletedRows }

    var completionScopeIsEmpty: Bool {
        get { visibility.completionScopeIsEmpty }
        set { visibility.completionScopeIsEmpty = newValue }
    }

    var focusHasCompletedAncestor: Bool {
        guard let focusID, let row = outline.rows.index(ofID: focusID),
              let completed = completedBranch(containing: row) else { return false }
        return completed < row
    }

    func setHidesCompletedRows(_ hide: Bool) {
        guard hidesCompletedRows != hide else { return }
        finishComposition()
        let current = selection()
        // Revealing more rows must not expand an old selection into those rows.
        let caret = !hide && selectionSpansHiddenCompletion() ? activeEndpoint(of: current) : current
        visibility.hidesCompletedRows = hide
        let wasEmpty = completionScopeIsEmpty
        present(outline, at: caret, reuse: .matching)
        if wasEmpty == completionScopeIsEmpty { onCompletionVisibilityChange?() }
    }

    func showCompletedTarget(at row: Int) {
        guard hidesCompletedRows, completedBranch(containing: row) != nil else { return }
        setHidesCompletedRows(false)
        warn("이 항목을 열기 위해 완료된 항목을 표시했습니다.")
    }

    func projectLines(in range: Range<Int>, selection: Selection) -> (VisibleLines, Int) {
        let rows = outline.rows
        func revealEndpoints(_ part: Selection) {
            reveal(part.first)
            if part.last != part.first { reveal(part.last) }
        }
        revealEndpoints(selection)
        for part in selection.additional { revealEndpoints(part) }
        let endpoint = activeEndpoint(of: selection)
        let index = hidesCompletedRows ? rows.index(ofID: endpoint.first) ?? range.lowerBound : range.lowerBound
        let anchor = range.contains(index) ? index : range.lowerBound
        return visibleLines(in: range, base: rows[range.lowerBound].depth, emptyAnchor: anchor)
    }

    func fitCompletionSelection(_ caret: Selection) -> Selection {
        guard hidesCompletedRows, outline.rows.hasChecked else { return caret }
        let rows = outline.rows
        let endpoint = activeEndpoint(of: caret)
        if completionScopeIsEmpty {
            // Retain a real, non-editable row internally so position restoration
            // can still use its stable ID and UTF-16 column.
            let row = rows[lines[0].row]
            let column = endpoint.first == row.id ? row.collaborationColumn(endpoint.start) : 0
            return Selection(row.id, column)
        }
        if ([caret] + caret.additional).allSatisfy({ part in
            visibleIndex(ofID: part.first) != nil && visibleIndex(ofID: part.last) != nil
        }) { return caret }

        guard let row = rows.index(ofID: endpoint.first) else { return Selection(rows[lines[0].row].id, 0) }
        if lines.index(ofRow: row) != nil { return endpoint }
        let visible = lines.first { $0.row > row } ?? lines.last!
        return Selection(rows[visible.row].id, 0)
    }

    private func activeEndpoint(of selection: Selection) -> Selection {
        if selection.reversed == true { return Selection(selection.first, selection.start) }
        return Selection(selection.last, selection.end)
    }

    private func selectionSpansHiddenCompletion() -> Bool {
        guard !completionScopeIsEmpty else { return false }
        return selectedRanges.contains { value in
            let range = value.rangeValue
            guard range.length > 0 || isOutlineMode else { return false }
            let first = lines[line(at: range.location)].row
            let last = lines[line(at: NSMaxRange(range))].row
            let end = isOutlineMode ? branch(last).upperBound - 1 : last
            return containsHiddenCompletedRows(in: first...end)
        }
    }
}
