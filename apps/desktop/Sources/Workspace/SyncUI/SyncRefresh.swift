import AppKit

extension WorkspaceWindow {
    func canApplyRemote(_ targets: Set<String>, saving: Bool = false) -> Bool {
        guard !importing, NSApp.modalWindow == nil, window?.attachedSheet == nil else { return false }
        guard let currentID, targets.contains(currentID), let editor else { return true }
        guard editor.canFollow, !commentUI.isComposing,
              !(panel.isSearching && panel.search.input.hasMarkedText()) else { return false }
        if saving && window?.isDocumentEdited == true {
            // A continuous stream of local typing should not starve incoming changes.
            do { try saveCurrent(commitInput: false) } catch { return false }
        }
        return window?.isDocumentEdited == false
    }

    func refreshRemote(_ targets: Set<String>, transition: RemoteEdit? = nil) throws {
        guard canApplyRemote(targets) else { throw SyncFailure.busy }
        let searching = panel.search.currentEditor() != nil
        defer { if searching && panel.isSearching { window?.makeFirstResponder(panel.search) } }
        let previous = activeEntry
        try refresh()
        guard let previous, let editor else {
            if let first = entries.first(where: { $0.kind == .document && targets.contains($0.id) }) {
                try openDocument(first.id)
            }
            return
        }
        guard targets.contains(previous.id), activeEntry?.revision != currentRevision else { return }
        if let transition {
            try applyRemote(transition)
            return
        }
        // A fresh session invalidates undo actions for rows moved to a different document.
        let editingComment = window?.firstResponder === commentUI.panel.composer.input
        try openDocument(previous.id, reload: true, reveal: false)
        if editingComment, !commentUI.panel.composer.isHiddenOrHasHiddenAncestor {
            window?.makeFirstResponder(commentUI.panel.composer.input)
        }
        if let replacement = self.editor { restorePosition(from: editor, in: replacement) }
    }

    func restorePosition(from editor: OutlineEditor, in replacement: OutlineEditor) {
        assert(editor !== replacement && editor.workspaceID == replacement.workspaceID)
        guard let ids = editor.workspace?.ids, let rows = replacement.workspace?.ids else { return }
        let point = editor.selection()
        let original = editor.lines[editor.selectedLines.lowerBound].row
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
        // Even an empty outline selection deletes the entire branch, including hidden attachments.
        let outline = point.outline && selected != nil && point.first == point.last && point.additional.isEmpty &&
            sameBranch(editor, at: original, replacement, at: index)
        var selection = OutlineEditor.Selection(row.id, column, outline: outline)
        // Only restore a text range if it still selects the same content within the same row.
        if selected != nil, !point.outline || outline, point.first == point.last,
           point.end > point.start, point.end <= text.length, point.additional.isEmpty, column == point.start,
           let before = editor.workspace?.parts(in: editor.outline.rows[original].text),
           let after = replacement.workspace?.parts(in: row.text),
           before.elementsEqual(after, by: samePart) {
            selection = .init(row.id, column, end: point.end, outline: point.outline, reversed: point.reversed)
        }
        replacement.restoreAfterRefresh(from: editor, row: index, selection: selection)
        replacement.scrollRangeToVisible(replacement.selectedRange())
    }

    private func sameBranch(_ old: OutlineEditor, at source: Int, _ new: OutlineEditor, at target: Int) -> Bool {
        guard let prior = old.workspace, let current = new.workspace else { return false }
        let before = old.outline.rows[old.branch(source)]
        let after = new.outline.rows[new.branch(target)]
        guard before.count == after.count else { return false }
        return before.elementsEqual(after) { a, b in
            prior.ids[a.id] == current.ids[b.id] && a.depth == b.depth &&
                a.style == b.style && a.language == b.language &&
                prior.parts(in: a.text).elementsEqual(current.parts(in: b.text), by: samePart)
        }
    }

    // Attachment tokens are local to each editor. The UTF-16 range also depends
    // on the exact encoding of text, including code breaks and decomposed Hangul.
    private func samePart(_ lhs: WorkspacePart, _ rhs: WorkspacePart) -> Bool {
        if let a = lhs.text, let b = rhs.text { return a.utf8.elementsEqual(b.utf8) }
        return lhs == rhs
    }
}
