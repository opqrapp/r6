import AppKit

extension WorkspaceWindow {
    func canApplyRemote(_ targets: Set<String>) -> Bool {
        guard !importing, NSApp.modalWindow == nil, window?.attachedSheet == nil else { return false }
        guard let currentID, targets.contains(currentID), let editor else { return true }
        return !panel.isSearching && window?.isDocumentEdited == false && !editor.hasMarkedText() &&
            editor.composition.pending == nil && editor.composition.depth == 0 && editor.rowDrag == nil
    }

    func refreshRemote(_ targets: Set<String>) throws {
        guard canApplyRemote(targets) else { throw SyncFailure.busy }
        let previous = activeEntry
        try refresh()
        guard let previous, let editor else {
            if let first = entries.first(where: { $0.kind == .document && targets.contains($0.id) }) {
                try openDocument(first.id)
            }
            return
        }
        guard targets.contains(previous.id), activeEntry?.revision != currentRevision else { return }
        let point = editor.selection()
        let ids = editor.workspace?.ids ?? [:]
        // A fresh session invalidates undo actions for rows moved to a different document.
        try openDocument(previous.id, reload: true, reveal: false)
        guard let replacement = self.editor, let rows = replacement.workspace?.ids else { return }
        func newIndex(_ previousID: UInt64) -> Int? {
            guard let id = ids[previousID] else { return nil }
            return replacement.outline.rows.firstIndex { rows[$0.id] == id }
        }
        // If the selected row was deleted, stay at the surviving focused root.
        let selected = newIndex(point.first)
        let index = selected ?? editor.focusID.flatMap(newIndex) ?? 0
        let row = replacement.outline.rows[index]

        // The old UTF-16 column may now fall inside a character or beyond the new line.
        let text = row.text as NSString
        let start = selected == nil ? 0 : point.start
        let column = start < text.length ? text.rangeOfComposedCharacterSequence(at: start).location : text.length
        var selection = OutlineEditor.Selection(row.id, column, outline: selected != nil && point.outline)
        // Only restore a text range if it still selects the same content within the same row.
        if selected != nil, point.first == point.last, point.end > point.start, point.end <= text.length,
           point.additional.isEmpty, column == point.start,
           let prior = editor.outline.rows.first(where: { $0.id == point.first }),
           let before = editor.workspace?.parts(in: prior.text),
           let after = replacement.workspace?.parts(in: row.text),
           before.elementsEqual(after, by: samePart) {
            selection = .init(row.id, column, end: point.end, outline: point.outline, reversed: point.reversed)
        }
        replacement.restoreAfterRefresh(from: editor, row: index, selection: selection)
        replacement.scrollRangeToVisible(replacement.selectedRange())
    }

    // Attachment tokens are local to each editor. The UTF-16 range also depends
    // on the exact encoding of text, including code breaks and decomposed Hangul.
    private func samePart(_ lhs: WorkspacePart, _ rhs: WorkspacePart) -> Bool {
        if let a = lhs.text, let b = rhs.text { return a.utf8.elementsEqual(b.utf8) }
        return lhs == rhs
    }
}
