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
        guard targets.contains(previous.id), activeEntry?.revision != previous.revision else { return }
        let point = editor.selection()
        let ids = editor.workspace?.ids ?? [:]
        // A fresh session invalidates undo actions for rows moved to a different document.
        try openDocument(previous.id, reload: true, reveal: false)
        guard let replacement = self.editor, let rows = replacement.workspace?.ids,
              let first = ids[point.first],
              let row = replacement.outline.rows.first(where: { rows[$0.id] == first }) else { return }

        // The old UTF-16 column may now fall inside a character or beyond the new line.
        let text = row.text as NSString
        let column = point.start < text.length
            ? text.rangeOfComposedCharacterSequence(at: point.start).location : text.length
        var selection = OutlineEditor.Selection(row.id, column, outline: point.outline)
        // Only restore a text range if it still selects the same content within the same row.
        if point.first == point.last, point.end > point.start, point.end <= text.length,
           point.additional.isEmpty, column == point.start,
           let prior = editor.outline.rows.first(where: { $0.id == point.first }),
           prior.text.utf8.elementsEqual(row.text.utf8),
           editor.workspace?.parts(in: prior.text) == replacement.workspace?.parts(in: row.text) {
            selection = .init(row.id, column, end: point.end, outline: point.outline, reversed: point.reversed)
        }
        replacement.restore(selection)
        replacement.scrollRangeToVisible(replacement.selectedRange())
    }
}
