import AppKit

extension OutlineEditor {
    struct BranchVisibility {
        fileprivate(set) var folded: Set<UInt64> = []
        var hidesCompletedRows = false
        var completionScopeIsEmpty = false
        fileprivate var focus = FocusPath()

        mutating func restoreBranches(from source: Self) {
            folded = source.folded
            focus = source.focus
        }

        mutating func copyFold(from source: UInt64, to copy: UInt64) {
            if folded.contains(source) { folded.insert(copy) }
        }

        // Undo can rewind the row allocator. Keep absent folds with their undo
        // action so an unrelated new row cannot inherit a recycled ID's fold.
        mutating func removeMissingFolds(in rows: OutlineRows) {
            guard !folded.isEmpty else { return }
            var missing = folded
            for row in rows {
                missing.remove(row.id)
                if missing.isEmpty { return }
            }
            folded.subtract(missing)
        }

        mutating func expand(_ ids: Set<UInt64>) {
            folded.subtract(ids)
        }

        mutating func restoreFolds(_ ids: Set<UInt64>) {
            folded.formUnion(ids)
        }

        fileprivate mutating func follow(_ path: [UInt64], back: FocusPath.ReturnPoint?) {
            focus.follow(fromLeaf: path, folded: &folded, back: back)
        }

        fileprivate mutating func truncate(to depth: Int) {
            focus.truncate(to: depth, folded: &folded)
        }

        fileprivate mutating func ascend(to depth: Int) {
            focus.ascend(to: depth, folded: &folded)
        }
    }

    private var focusPath: [FocusPath.Level] { visibility.focus.levels }
    var focusID: UInt64? { focusPath.last?.id }

    var focusedWorkspaceRow: WorkspaceRow? {
        guard let focusID, let index = outline.rows.index(ofID: focusID) else { return nil }
        return workspaceRow(at: index)
    }

    var focusedPath: [WorkspaceRow] {
        guard workspace != nil else { return [] }
        var path = [WorkspaceRow]()
        path.reserveCapacity(focusPath.count)
        for level in focusPath {
            guard let index = outline.rows.index(ofID: level.id), let row = workspaceRow(at: index) else { return [] }
            path.append(row)
        }
        return path
    }

    private func workspaceRow(at index: Int) -> WorkspaceRow? {
        guard let workspace else { return nil }
        let row = try? workspace.rows([outline.rows[index]]).first
        assert(row != nil)
        return row
    }

    func navigate(to rowID: String) throws {
        finishComposition()
        guard let workspace, let row = outline.rows.firstIndex(where: { workspace.ids[$0.id] == rowID }) else {
            throw WorkspaceIssue("이 문서에서 해당 행을 찾을 수 없습니다.")
        }
        showCompletedTarget(at: row)
        visibility.truncate(to: 0)
        focus(on: row, recording: false)
        assert(workspaceRowID == rowID)
    }

    func scope(containing caret: Selection) -> Range<Int> {
        let rows = outline.rows
        // Undo may remove the focused row or restore a selection outside it.
        while let last = focusPath.indices.last {
            if let root = rows.index(ofID: focusPath[last].id), rows[root].depth == last {
                let range = branch(root)
                func contains(_ part: Selection) -> Bool {
                    guard let first = rows.index(ofID: part.first), range.contains(first) else { return false }
                    return part.last == part.first || rows.index(ofID: part.last).map(range.contains) == true
                }
                if contains(caret), caret.additional.allSatisfy(contains) {
                    // Undoing a move can change the ancestors without changing the depth.
                    followParents(of: root)
                    return range
                }
            }
            visibility.truncate(to: last)
        }
        return rows.indices
    }

    func reveal(_ id: UInt64) {
        guard !visibility.folded.isEmpty, let index = outline.rows.index(ofID: id) else { return }
        if hidesCompletedRows, completedBranch(containing: index) != nil { return }
        var depth = outline.rows[index].depth
        for row in outline.rows[..<index].reversed() {
            if depth == 0 { break }
            if row.depth < depth {
                visibility.folded.remove(row.id)
                depth = row.depth
            }
        }
    }

    func protectFoldedChildren(of line: Line) -> Bool {
        guard line.controls.collapsed else { return false }
        let row = outline.rows[line.row]
        visibility.folded.remove(row.id)
        present(outline, at: Selection(row.id, row.text.utf16.count))
        protectedKey = NSApp.currentEvent?.type == .keyDown ? NSApp.currentEvent?.keyCode : nil
        warn("접힌 내용을 펼쳤습니다. 내용을 확인한 뒤 다시 선택하세요.")
        return true
    }

    func protectFoldedChildren(in range: NSRange) -> Bool {
        for i in line(at: range.location)..<line(at: NSMaxRange(range)) {
            if protectFoldedChildren(of: lines[i]) { return true }
        }
        return false
    }

    // A caret deletion must reveal children before removing their parent.
    // An explicit selection can still merge the titles of two branches.
    func protectRemovedParent(at row: Int, in tree: Outline) -> Bool {
        let id = outline.rows[row].id
        let folded = visibility.folded.contains(id)
        guard hidesCompletedRows || folded, tree.rows.index(ofID: id) == nil else { return false }
        if hidesCompletedRows && protectCompletedRows(in: row...(branch(row).upperBound - 1)) { return true }
        guard folded, selectedRanges.count == 1, selectedRange().length == 0,
              let index = lines.index(ofRow: row) else { return false }
        return protectFoldedChildren(of: lines[index])
    }

    func protect(_ range: NSRange) -> Bool {
        let first = line(at: range.location), last = line(at: NSMaxRange(range))
        guard first < last else { return false }
        if hidesCompletedRows {
            let rows = lines[first].row...lines[last].row
            // A text replacement keeps the first row, but can remove any later parent.
            let next = outline.rows.index(after: rows.lowerBound)
            if protectCompletedRows(in: rows) || protectCompletedDescendants(of: next...rows.upperBound) {
                return true
            }
        }
        if protectFoldedChildren(in: range) { return true }
        if outline.rows[lines[first].row].id == focusID {
            warnMoveOutsideFocus()
            return true
        }
        return false
    }

    @objc func collapseRow(_ sender: Any?) { fold(true) }
    @objc func expandRow(_ sender: Any?) { fold(false) }
    @objc func collapseCompletely(_ sender: Any?) { fold(true, completely: true) }
    @objc func expandCompletely(_ sender: Any?) { fold(false, completely: true) }

    // Keep endpoints visible so restoring a selection does not reopen a branch.
    private func visibleAncestor(of row: Int) -> Int {
        var visible = row
        var depth = outline.rows[row].depth
        for i in outline.rows.indices[..<row].reversed() {
            if depth == 0 { break }
            guard outline.rows[i].depth < depth else { continue }
            depth = outline.rows[i].depth
            if visibility.folded.contains(outline.rows[i].id) { visible = i }
        }
        return visible
    }

    // The same document was reloaded. Only workspace IDs survive the new outline.
    func restoreAfterRefresh(from old: OutlineEditor, row: Int, selection: Selection) {
        visibility.hidesCompletedRows = old.hidesCompletedRows
        let caret = restoreVisibility(old.branchState, at: row, selection: selection)
        present(outline, at: caret, scrollToCaret: false)
    }

    struct BranchState {
        let folds: Set<String>
        let focus: String?
        let collapsed: Bool
        var history: [(id: String?, back: FocusPath.ReturnPoint?)] = []
    }

    var branchState: BranchState {
        var previous = visibility
        previous.truncate(to: 0)
        return BranchState(folds: Set(previous.folded.compactMap { workspace?.ids[$0] }),
                           focus: focusID.flatMap { workspace?.ids[$0] },
                           collapsed: focusID.map(visibility.folded.contains) == true,
                           history: focusPath.map { (workspace?.ids[$0.id], $0.back) })
    }

    func restoreVisibility(_ previous: BranchState, at row: Int, selection: Selection) -> Selection {
        visibility.restoreBranches(from: BranchVisibility())
        guard let ids = workspace?.ids, previous.focus != nil || !previous.folds.isEmpty else {
            return selection
        }
        var root: Int?
        var collapsed = Set<UInt64>()
        for (index, item) in outline.rows.enumerated() {
            guard let id = ids[item.id] else { continue }
            if previous.folds.contains(id), hasChildren(index) { collapsed.insert(item.id) }
            if id == previous.focus { root = index }
        }
        visibility.restoreFolds(collapsed)
        if let root, branch(root).contains(row) {
            followParents(of: root)
            visibility.focus.restore(previous.history, id: { ids[$0] })
            if hasChildren(root), previous.collapsed {
                visibility.restoreFolds([outline.rows[root].id])
            }
        }
        let visible = visibleAncestor(of: row)
        return visible == row ? selection : Selection(outline.rows[visible].id, 0)
    }

    func fold(_ collapse: Bool, at index: Int? = nil, completely: Bool = false) {
        finishComposition()
        let ranges = index.map { [$0...$0] } ?? selectedLineGroups
        var changed: UInt64?
        func apply(_ row: Int) {
            let id = outline.rows[row].id
            guard hasChildren(row), visibility.folded.contains(id) != collapse else { return }
            if collapse { visibility.folded.insert(id) } else { visibility.folded.remove(id) }
            if changed == nil { changed = id }
        }
        for range in ranges {
            if completely {
                let last = lines[branchLines(range).upperBound].row
                for row in lines[range.lowerBound].row..<branch(last).upperBound { apply(row) }
            } else {
                for line in lines[range] { apply(line.row) }
            }
        }
        guard let changed else { return }
        var caret = selection()
        if collapse {
            let parts = [caret] + caret.additional
            var kept: [Selection] = []
            for (part, value) in zip(parts, selectedRanges) {
                let range = lineRange(value.rangeValue)
                var first = visibleAncestor(of: lines[range.lowerBound].row)
                let last = visibleAncestor(of: lines[range.upperBound].row)
                if first != lines[range.lowerBound].row {
                    // Omit a fully hidden selection. Keep any selected siblings after the fold.
                    guard first != last else { continue }
                    first = branch(first).upperBound
                }
                let a = outline.rows[first], b = outline.rows[last]
                // A hidden end stops at the parent's text, before its line break.
                kept.append(Selection(a.id, a.id == part.first ? part.start : 0,
                                      through: b.id, end: b.id == part.last ? part.end : b.text.utf16.count,
                                      outline: isOutlineMode, reversed: selectingUp))
            }
            if let first = kept.first {
                caret = first
                caret.additional = Array(kept.dropFirst())
            } else {
                // Clicking a disclosure can hide the entire selection.
                let parent = outline.rows[visibleAncestor(of: lines[selectedLines.lowerBound].row)]
                caret = Selection(parent.id, 0, outline: isOutlineMode)
            }
        }
        present(outline, at: caret, motion: .fold(changed, collapse: collapse), reuse: .matching)
    }

    @objc func focusInRow(_ sender: Any?) {
        finishComposition()
        focus(on: lines[line(at: selectedRange().location)].row)
    }

    func focus(on row: Int, recording: Bool = true) {
        let target = outline.rows[row]
        guard target.id != focusID else { return }
        let back = recording ? zoomReturnPoint(at: row, depth: focusPath.count) : nil
        followParents(of: row, back: back)
        present(outline, at: Selection(target.id, 0), motion: .focus(target.id, entering: true), reuse: .matching)
    }

    private func followParents(of row: Int, back: FocusPath.ReturnPoint? = nil) {
        var path = [outline.rows[row].id]
        var depth = outline.rows[row].depth
        for parent in outline.rows[..<row].reversed() {
            if depth == 0 { break }
            if parent.depth < depth {
                path.append(parent.id)
                depth = parent.depth
            }
        }
        visibility.follow(path, back: back)
    }

    @objc func focusOutRow(_ sender: Any?) {
        finishComposition()
        guard let last = focusPath.indices.last else { return }
        let back = focusPath[last].back
        leaveFocus(from: back?.depth ?? last, returning: back)
    }

    @objc func focusParentRow(_ sender: Any?) {
        finishComposition()
        guard let last = focusPath.indices.last else { return }
        leaveFocus(from: last)
    }

    func returnToAncestor(_ rowID: String) {
        finishComposition()
        guard let workspace, let ancestor = focusPath.dropLast().firstIndex(where: {
            workspace.ids[$0.id] == rowID
        }) else { return }
        leaveFocus(from: focusPath.index(after: ancestor))
    }

    @objc func goHome(_ sender: Any?) {
        finishComposition()
        guard let first = focusPath.indices.first else { return }
        leaveFocus(from: first)
    }

    private func leaveFocus(from level: Int, returning back: FocusPath.ReturnPoint? = nil) {
        assert(focusPath.indices.contains(level))
        let child = focusPath[level].id
        var caret = Selection(child, 0)
        var offset: CGFloat?
        if let back, let target = focusID, let row = outline.rows.index(ofID: target) {
            caret = Selection(target, back.column(in: outline.rows[row].text))
            if caret.start > 0 { caret.affinity = back.upstream ? .upstream : .downstream }
            offset = back.offset
        }
        visibility.ascend(to: level)
        present(outline, at: caret, motion: .focus(caret.first, entering: false, offset: offset), reuse: .matching)
    }
}
