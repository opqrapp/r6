import AppKit

extension OutlineEditor {
    /// Only the originating view records the edit. The others keep their own selection and viewport.
    func reflect(_ change: WorkspaceChange, from source: OutlineEditor) {
        assert(source !== self && source.documentSession === documentSession)
        assert(!hasMarkedText() && composition.pending == nil)
        let replaced = workspace !== source.workspace
        let caret = paneSelection(after: change, from: source)
        var reuse: ParagraphReuse = replaced ? .none : .matching
        if !replaced, case .content(let row, _) = change,
           outline.rows[row].style == source.outline.rows[row].style {
            if lines.index(ofRow: row) == nil {
                reflectHiddenText(source.outline, row: row)
                if isOutlineMode && !caret.outline { restore(caret) }
                return
            }
            reuse = .except(row: row)
        }
        let viewport = window == nil ? nil : RemoteEdit.Viewport(self)
        let restoreBranches = replaced || (reuse == .matching && (focusID != nil || !visibility.folded.isEmpty))
        present(source.outline, at: caret, scrollToCaret: false, reuse: reuse,
                refreshing: restoreBranches ? source.workspace : nil)
        viewport?.restore(in: self, remapIDs: replaced)
    }

    private func paneSelection(after change: WorkspaceChange, from source: OutlineEditor) -> Selection {
        let point = selection()
        let previous = lines[selectedLines.lowerBound].row
        let rows = source.outline.rows
        let sameIDs = workspace === source.workspace
        if sameIDs, case .content(let row, _) = change, row != previous {
            let intersects = selectedLineGroups.contains { group in
                let first = lines[group.lowerBound].row
                let last = lines[group.upperBound].row
                return first <= row && row < (point.outline ? branch(last).upperBound : last + 1)
            }
            if !intersects { return point }
        }

        func index(_ local: UInt64) -> Int? {
            if sameIDs { return rows.index(ofID: local) }
            // Undo after a remote update can rebuild both the local IDs and attachment tokens.
            guard let id = workspace?.ids[local] else { return nil }
            return rows.firstIndex { source.workspace?.ids[$0.id] == id }
        }

        let target = index(point.first)
        if let root = focusID.flatMap(index) {
            let end = rows.boundary(from: root + 1, depth: rows[root].depth)
            if let target, !(root..<end).contains(target) { return Selection(rows[root].id, 0) }
            if target == nil { return Selection(rows[min(max(root, previous), end - 1)].id, 0) }
        }
        guard let target else { return Selection(rows[min(previous, rows.count - 1)].id, 0) }
        let row = rows[target]
        let original = outline.rows[previous].text
        let single = !point.outline && point.first == point.last && point.additional.isEmpty
        // Stable row IDs carry untouched text selections across inserts and deletes.
        // A change inside the selection must not leave new text selected for a cut.
        if sameIDs, !point.outline, !single {
            switch change {
            case .replace(let start, let removed, _):
                let end = outline.rows.index(start, offsetBy: removed.count)
                // Adjacent selections can have an unselected insertion point between them.
                let untouched = selectedRanges.allSatisfy { value in
                    let range = lineRange(value.rangeValue)
                    return end <= lines[range.lowerBound].row || start > lines[range.upperBound].row
                }
                if untouched { return point }
            case .contentRows(let indices):
                if !selectedRowGroups.contains(where: { indices.intersects(integersIn: Range($0)) }) { return point }
            case .content(let changed, let hint):
                let edited = rows[changed]
                let edges = PaneTextChange(before: outline.rows[changed].text, after: edited.text, hint: hint?.range)
                // A cut acts on every range. Keep the selection only if all parts survived.
                if var primary = edges.preserving(point, in: edited) {
                    let others = point.additional.compactMap { edges.preserving($0, in: edited) }
                    if others.count == point.additional.count {
                        primary.additional = others
                        return primary
                    }
                }
                let caret = changed == previous ? row.collaborationColumn(edges.column(point.start)) : point.start
                return Selection(row.id, caret)
            case .all: break
            }
        }
        if sameIDs && single && point.end <= original.utf16.count && sameUTF8(original, row.text) { return point }
        let edges = PaneTextChange(before: original, after: row.text, hint: sameIDs ? change.replacedRange : nil)
        if sameIDs, single, let kept = edges.preserving(point, in: row) { return kept }
        let from = row.collaborationColumn(edges.column(point.start, preferNext: single && point.end > point.start))
        return Selection(row.id, from)
    }
}

/// A TextKit replacement, or the changed middle of a row for edits without an input range.
private struct PaneTextChange {
    private let start: Int
    private let limit: Int
    private let delta: Int
    private let originalLength: Int

    init(before: String, after: String, hint: NSRange?) {
        let old = before.utf16, new = after.utf16
        originalLength = old.count
        delta = new.count - old.count
        if let hint, hint.location <= old.count, hint.length <= old.count - hint.location,
           hint.length + delta >= 0 {
            start = hint.location
            limit = NSMaxRange(hint)
            return
        }
        var head = 0, tail = 0
        for (lhs, rhs) in zip(old, new) {
            guard lhs == rhs else { break }
            head += 1
        }
        let remaining = min(old.count, new.count) - head
        for (lhs, rhs) in zip(old.reversed(), new.reversed()) {
            guard tail < remaining && lhs == rhs else { break }
            tail += 1
        }
        start = head
        limit = old.count - tail
    }

    func column(_ value: Int, preferNext: Bool = false) -> Int {
        if value < start || (value == start && !preferNext) { return value }
        return value >= limit ? value + delta : start
    }

    func preserving(_ part: OutlineEditor.Selection, in row: Row) -> OutlineEditor.Selection? {
        guard part.first == part.last else { return nil }
        guard part.first == row.id else { return part }
        guard part.end <= originalLength, part.end <= start || part.start >= limit else { return nil }
        let from = row.collaborationColumn(column(part.start, preferNext: part.end > part.start))
        let end = row.collaborationColumn(column(part.end))
        guard end - from == part.end - part.start else { return nil }
        return .init(row.id, from, end: end, reversed: part.reversed)
    }
}
