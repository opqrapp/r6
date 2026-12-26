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

    func save(_ frame: Frame, at point: OutlineEditor.Selection, in editor: OutlineEditor, row: Int?) -> Ticket? {
        guard let other = Frame(editor) else { return nil }
        let action = Ticket()
        action.original = editor.workspace
        action.start = point.start
        action.selected = frame.export.ids[point.first]
        if let row {
            action.line = try? frame.export.row(frame.source[row])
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
            guard var line = ticket.line, let old = before[line.id] else { continue }
            if let boundary, boundary.ids.contains(line.id) {
                guard let result = try? boundary.undo(row: line.id, content: line.content, column: ticket.start,
                                                       before: before, after: after) else {
                    ticket.line = nil
                    continue
                }
                ticket.line = WorkspaceRow(id: result.row, depth: line.depth, content: result.content)
                ticket.selected = result.row
                ticket.start = result.column
                continue
            }
            guard let current = after[line.id] else {
                ticket.line = nil
                continue
            }
            do {
                // Merge the incoming edit into the inverse as well. Redo tickets
                // are held by the same manager and follow the same transformation.
                let result = try old.rebasedContent(line.content, onto: current)
                let original = SyncRow(id: line.id, parent: nil, rank: old.row.rank, content: line.content)
                let updated = SyncRow(id: line.id, parent: nil, rank: old.row.rank, content: result)
                let anchor = SyncTextPositions(row: original).anchor(at: ticket.start)
                ticket.start = try SyncTextPositions(row: updated.edited(from: original)).offset(for: anchor)
                line.content = result
                ticket.line = line
            } catch {
                // Never apply a stale line to a changed document.
                ticket.line = nil
            }
        }
    }

    @MainActor final class Ticket {
        fileprivate weak var original: WorkspaceContent?
        fileprivate var selected: String?
        fileprivate var start = 0
        fileprivate var line: WorkspaceRow?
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
            if let line, let index = rows.firstIndex(where: { $0.id == line.id }) {
                single = index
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
            if let inverse = editor.sharedUndo.save(current, at: previous, in: editor, row: single) {
                // This inverse has no corresponding native snapshot closure.
                inverse.original = nil
                editor.record(name) { view in _ = inverse.performIfNeeded(in: view, named: name) }
            }
            editor.onWorkspaceChange?(single.map(WorkspaceChange.content) ?? .all)
        }
    }
}

extension OutlineEditor {
    func record(_ name: String, _ action: @escaping @MainActor (OutlineEditor) -> Void) {
        guard let manager = window?.undoManager else { return }
        manager.beginUndoGrouping()
        manager.registerUndo(withTarget: self, handler: action)
        manager.setActionName(name)
        manager.endUndoGrouping()
    }

    @objc func undo(_ sender: Any?) {
        guard isEditable else { return }
        finishComposition()
        window?.undoManager?.undo()
    }

    @objc func redo(_ sender: Any?) {
        guard isEditable else { return }
        finishComposition()
        window?.undoManager?.redo()
    }
}
