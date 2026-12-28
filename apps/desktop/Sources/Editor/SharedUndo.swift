import AppKit

/// Keep the native undo stack and grouping. Its ordinary closures are only valid
/// while the editor still owns the original Blood row IDs and attachment tokens.
@MainActor
final class SharedUndo {
    @MainActor struct Frame {
        let source: OutlineRows
        let export: WorkspaceContent.Export

        init?(_ editor: OutlineEditor) {
            guard let workspace = editor.workspace else { return nil }
            source = editor.outline.rows
            export = workspace.export
        }

        func rows() throws -> [WorkspaceRow] { try export.rows(source) }
    }

    private let tickets = NSHashTable<Ticket>.weakObjects()

    var tracked: Set<String> {
        Set(tickets.allObjects.compactMap { $0.line?.id })
    }

    func save(_ frame: Frame, at point: OutlineEditor.Selection, in editor: OutlineEditor, row: Int?,
              replacing range: NSRange?) -> Ticket? {
        guard let other = Frame(editor) else { return nil }
        let action = Ticket()
        action.original = editor.workspace
        action.start = point.start
        action.selected = frame.export.ids[point.first]
        if let row {
            action.line = try? frame.export.row(frame.source[row])
            action.replaced = range
        } else {
            action.tree = (frame, other)
        }
        tickets.add(action)
        return action
    }

    func receive(before: [String: SyncTextPositions], after: [String: SyncTextPositions],
                 boundary: SyncRowBoundary? = nil) {
        for ticket in tickets.allObjects {
            ticket.original = nil
            guard let line = ticket.line, let old = before[line.id] else { continue }
            let result: SyncUndoResult?
            if let boundary, boundary.ids.contains(line.id) {
                result = try? boundary.undo(row: line.id, content: line.content, column: ticket.start,
                                            before: before, after: after, replacing: ticket.replaced)
            } else if let current = after[line.id] {
                result = try? old.rebasedUndo(line.content, onto: current, column: ticket.start,
                                              replacing: ticket.replaced)
            } else {
                result = nil
            }
            guard let result else {
                // Never apply a stale line to a changed document.
                ticket.line = nil
                continue
            }
            ticket.line = WorkspaceRow(id: result.row, depth: line.depth, content: result.content)
            if ticket.selected == line.id { ticket.selected = result.row }
            ticket.start = result.column
            ticket.replaced = result.replaced
        }
    }

    @MainActor final class Ticket {
        fileprivate weak var original: WorkspaceContent?
        fileprivate var selected: String?
        fileprivate var start = 0
        fileprivate var line: WorkspaceRow?
        fileprivate var replaced: NSRange?
        fileprivate var tree: (prior: Frame, authored: Frame)?

        func performIfNeeded(in editor: OutlineEditor, named name: String) -> Bool {
            guard editor.isEditable else { return true }
            if let original, editor.workspace === original { return false }
            do { try apply(in: editor, named: name) }
            catch { editor.presentError(error) }
            return true
        }

        private func apply(in editor: OutlineEditor, named name: String) throws {
            guard let current = Frame(editor) else { return }
            var rows = try current.rows()
            let single: Int?
            var hint: CRDTEditHint?
            if let line, let index = rows.firstIndex(where: { $0.id == line.id }) {
                single = index
                hint = CRDTEditHint.inverse(of: replaced, live: rows[index].content, restoring: line.content)
                rows[index].content = line.content
            } else if let tree {
                guard let updated = try SharedUndoTree.inverse(tree.prior.rows(), of: tree.authored.rows(), in: rows) else {
                    NSSound.beep()
                    return
                }
                rows = updated
                single = nil
            } else { return }

            let previous = editor.selection()
            let content = WorkspaceContent()
            let next = try content.load(rows)
            let index = rows.firstIndex { $0.id == selected } ?? single ?? 0
            let row = next.rows[index]
            let point = OutlineEditor.Selection(row.id, row.collaborationColumn(start))
            editor.present(next, at: point, refreshing: content)
            if let inverse = editor.sharedUndo.save(current, at: previous, in: editor, row: single, replacing: hint?.range) {
                // This inverse has no corresponding native snapshot closure.
                inverse.original = nil
                editor.record(name) { view in _ = inverse.performIfNeeded(in: view, named: name) }
            }
            editor.onWorkspaceChange?(single.map { .content($0, hint: hint) } ?? .all)
        }
    }
}

extension OutlineEditor {
    func recordInput(_ old: Row, at row: Int, selection: Selection, replacing range: NSRange?,
                     ticket: SharedUndo.Ticket?) {
        record("입력") { editor in
            if let ticket, ticket.performIfNeeded(in: editor, named: "입력") { return }
            // Typing may continue after the first keystroke registers this group.
            let inverse = range.flatMap { range -> NSRange? in
                let length = editor.outline.rows[row].text.utf16.count - old.text.utf16.count + range.length
                return length >= 0 ? NSRange(location: range.location, length: length) : nil
            }
            editor.changeText(old.text, at: row, before: editor.selection(), restore: selection, replacing: inverse,
                              restoringRuns: old.runs)
        }
    }

    var editingUndoManager: UndoManager? { documentSession?.undo ?? window?.undoManager }

    func record(_ name: String, _ action: @escaping @MainActor (OutlineEditor) -> Void) {
        guard let manager = editingUndoManager else { return }
        manager.beginUndoGrouping()
        if let documentSession {
            // Closing the originating pane must not invalidate this document's undo history.
            manager.registerUndo(withTarget: documentSession) { [weak self] session in
                if let self, self.documentSession === session { action(self) }
                else { action(session.editor) }
            }
        } else {
            manager.registerUndo(withTarget: self, handler: action)
        }
        manager.setActionName(name)
        manager.endUndoGrouping()
    }

    @objc func undo(_ sender: Any?) {
        guard isEditable, !cancelImageResize(), !cancelImagePaste() else { return }
        finishComposition()
        editingUndoManager?.undo()
    }

    @objc func redo(_ sender: Any?) {
        guard isEditable else { return }
        finishComposition()
        editingUndoManager?.redo()
    }
}
