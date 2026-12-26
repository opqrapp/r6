import AppKit

/// Captured immediately before the log entry commits. Neither side crosses an await.
@MainActor
struct RemoteEdit {
    let document: String
    let before: [String: SyncTextPositions]
    var single: String?
    let boundary: SyncRowBoundary?

    /// The ordinary keystroke path keeps the same outline, visible line index
    /// and attachment dictionary. Structural changes use install().
    func replaceText(in editors: [OutlineEditor], from store: WorkspaceStore) throws -> Bool {
        guard let editor = editors.first, let id = single, let old = before[id], let prior = old.row.plainText,
              let current = try store.syncTextPositions(in: document, row: id),
              current.row.parent == old.row.parent, current.row.rank == old.row.rank,
              let text = current.row.plainText, let workspace = editor.workspace,
              let index = editor.presence?.rowIndex(id) ?? editor.outline.rows.firstIndex(where: {
                  workspace.ids[$0.id] == id
              }) else { return false }
        let original = editor.outline.rows[index]
        guard original.style == .normal, original.text.utf8.elementsEqual(prior.utf8) else { return false }
        var target = original
        target.text = text
        let positions = editors.map { view in
            (view, Viewport(view), selection(in: view, at: index, target: target, old: old, current: current))
        }
        try editor.outline.setText(text, at: index)
        editor.sharedUndo.receive(before: before, after: [id: current])
        for (view, viewport, selection) in positions {
            view.present(editor.outline, at: selection, scrollToCaret: false, reuse: .except(row: index))
            viewport?.restore(in: view)
        }
        return true
    }

    private func selection(in editor: OutlineEditor, at index: Int, target: Row, old: SyncTextPositions,
                           current: SyncTextPositions) -> OutlineEditor.Selection {
        let original = editor.outline.rows[index]
        let point = editor.selection()
        var selection = point
        if point.first == original.id, !point.outline, point.last == point.first, point.additional.isEmpty {
            selection = Self.textSelection(point, in: target, original: original.text, old: old, current: current)
        } else if point.outline || point.last != point.first || !point.additional.isEmpty {
            // A changed branch must not remain selected for a subsequent cut.
            let intersects = editor.selectedLineGroups.contains { group in
                let start = editor.lines[group.lowerBound].row
                let end = editor.lines[group.upperBound].row
                return index >= start && index < (point.outline ? editor.branch(end).upperBound : end + 1)
            }
            if intersects {
                selection = .init(point.first, point.first == original.id ? target.collaborationColumn(point.start) : point.start)
            }
        }
        return selection
    }

    func install(_ rows: [WorkspaceRow], in editors: [OutlineEditor], from store: WorkspaceStore) throws {
        guard let editor = editors.first else { throw SyncFailure.busy }
        var after: [String: SyncTextPositions] = [:]
        for id in Set(before.keys).union(boundary?.ids ?? []) {
            after[id] = try store.syncTextPositions(in: document, row: id)
        }
        try boundary?.alignHead(before: before, after: &after)
        let content = WorkspaceContent()
        let outline = try content.load(rows)
        let positions = try editors.map { view in
            (view, Viewport(view), try remap(view, to: outline, rows: rows, after: after))
        }
        editor.sharedUndo.receive(before: before, after: after, boundary: boundary)
        for (view, viewport, selection) in positions {
            view.present(outline, at: selection, scrollToCaret: false, refreshing: content)
            viewport?.restore(in: view, remapIDs: true)
        }
    }

    private func remap(_ editor: OutlineEditor, to outline: Outline, rows: [WorkspaceRow],
                       after: [String: SyncTextPositions]) throws -> OutlineEditor.Selection {
        let point = editor.selection()
        if let id = editor.workspace?.ids[point.first], let boundary,
           let start = boundary.destination(row: id, column: point.start, before: before, after: after,
                                            preferNext: point.first == point.last && point.end > point.start),
           let index = rows.firstIndex(where: { $0.id == start.row }) {
            let row = outline.rows[index]
            let column = row.collaborationColumn(start.column)
            if !point.outline, point.first == point.last, point.additional.isEmpty, point.end > point.start,
               let end = boundary.destination(row: id, column: point.end, before: before, after: after),
               start.row == end.row, end.column == row.collaborationColumn(end.column),
               let original = editor.outline.rows.index(ofID: point.first),
               Self.unchangedSelection(point, in: editor.outline.rows[original].text,
                                       updated: row.text, start: column, end: end.column) {
                return .init(row.id, column, end: end.column, reversed: point.reversed)
            }
            return .init(row.id, column)
        }
        guard let workspace = editor.workspace, let id = workspace.ids[point.first],
              let target = rows.firstIndex(where: { $0.id == id }) else {
            let focus = editor.focusID.flatMap { editor.workspace?.ids[$0] }
            let fallback = rows.firstIndex { $0.id == focus } ?? 0
            return .init(outline.rows[fallback].id, 0)
        }
        let row = outline.rows[target]
        let caret = OutlineEditor.Selection(row.id, row.collaborationColumn(point.start))
        guard point.first == point.last, point.additional.isEmpty,
              let original = editor.outline.rows.index(ofID: point.first) else { return caret }

        // An outline selection also authorizes deleting hidden descendants. Recheck the entire branch.
        if point.outline {
            let old = try workspace.rows(editor.outline.rows[editor.branch(original)])
            let limit = outline.rows.boundary(from: target + 1, depth: row.depth)
            guard old.elementsEqual(rows[target..<limit], by: { $0.matchesExactly($1) }) else { return caret }
            return .init(row.id, point.start, end: point.end, outline: true, reversed: point.reversed)
        }
        return Self.textSelection(point, in: row, original: editor.outline.rows[original].text,
                                  old: before[id], current: after[id])
    }

    private static func textSelection(_ point: OutlineEditor.Selection, in row: Row, original: String,
                                      old: SyncTextPositions?, current: SyncTextPositions?) -> OutlineEditor.Selection {
        func offset(_ value: Int, right: Bool = false) -> Int {
            guard let old, let current else { return value }
            return current.offset(for: old.anchor(at: value, preferNext: right))
        }
        let start = row.collaborationColumn(offset(point.start, right: point.end > point.start))
        let caret = OutlineEditor.Selection(row.id, start)
        guard point.end > point.start else { return caret }
        let end = row.collaborationColumn(offset(point.end))
        guard unchangedSelection(point, in: original, updated: row.text, start: start, end: end) else { return caret }
        return .init(row.id, start, end: end, reversed: point.reversed)
    }

    private static func unchangedSelection(_ point: OutlineEditor.Selection, in original: String,
                                           updated: String, start: Int, end: Int) -> Bool {
        let prior = original as NSString
        let text = updated as NSString
        guard point.start >= 0, point.end <= prior.length, start >= 0, end <= text.length, end > start,
              end - start == point.end - point.start else { return false }
        let a = prior.substring(with: NSRange(location: point.start, length: point.end - point.start))
        let b = text.substring(with: NSRange(location: start, length: end - start))
        // Never let an unchanged local attachment token silently select a different attachment.
        return a.utf8.elementsEqual(b.utf8) && !a.unicodeScalars.contains { (0xe000...0xf8ff).contains($0.value) }
    }

    struct Viewport {
        let top: String
        let local: UInt64
        let delta: CGFloat
        let caretVisible: Bool

        @MainActor
        init?(_ editor: OutlineEditor) {
            guard let first = editor.visibleRows().first,
                  let id = editor.workspace?.ids[first.id],
                  let offset = editor.presenceCaret(at: editor.lines[first.index].start)?.minY else { return nil }
            top = id
            local = first.id
            delta = offset - editor.visibleRect.minY
            let cursor = editor.presenceCaret(at: editor.selectedRange().location)
            caretVisible = cursor?.intersects(editor.visibleRect) == true
        }

        @MainActor
        func restore(in editor: OutlineEditor, remapIDs: Bool = false) {
            let row = remapIDs ? editor.outline.rows.firstIndex { editor.workspace?.ids[$0.id] == top }
                : editor.outline.rows.index(ofID: local)
            if let row, let line = editor.lines.index(ofRow: row),
               let rect = editor.presenceCaret(at: editor.lines[line].start) {
                editor.scroll(NSPoint(x: editor.visibleRect.minX, y: max(0, rect.minY - delta)))
            }
            if caretVisible { editor.scrollRangeToVisible(editor.selectedRange()) }
        }
    }
}

extension WorkspaceWindow {
    func captureRemote(_ operation: SyncOperation, targets: Set<String>) throws -> [String: RemoteEdit] {
        let affected = panes.sessions.filter { targets.contains($0.id) && $0.editor.trackSharedEdits }
        guard !affected.isEmpty else { return [:] }
        let boundary = try store.syncRowBoundary(operation)
        var edits = [String: RemoteEdit]()
        for session in affected {
            var ids = session.editor.sharedUndo.tracked
            ids.formUnion(session.editors.compactMap(\.workspaceRowID))
            if operation.changes.count == 1, let change = operation.changes.first,
               change.id == session.id, change.removed.isEmpty, change.rows.count == 1,
               let row = change.rows.first, row.plainText != nil {
                ids.insert(row.id)
            }
            // A pending split may have moved the incoming join to a new row.
            var rows = Set(boundary?.ids ?? [])
            for change in operation.changes {
                for row in change.rows where ids.contains(row.id) { rows.insert(row.id) }
                for id in change.removed where ids.contains(id) { rows.insert(id) }
            }
            var before: [String: SyncTextPositions] = [:]
            for id in rows { before[id] = try store.syncTextPositions(in: session.id, row: id) }
            edits[session.id] = RemoteEdit(document: session.id, before: before, boundary: boundary)
        }
        return edits
    }
}

extension Row {
    func collaborationColumn(_ column: Int) -> Int {
        guard column > 0 else { return 0 }
        let value = text as NSString
        guard column < value.length else { return value.length }
        return value.rangeOfComposedCharacterSequence(at: column).location
    }
}

extension WorkspaceRow {
    func matchesExactly(_ other: Self) -> Bool {
        id == other.id && depth == other.depth && hasSameContent(as: other)
    }

    func hasSameContent(as other: Self) -> Bool {
        content.elementsEqual(other.content) { a, b in
            guard a == b else { return false }
            guard let a = a.text, let b = b.text else { return true }
            return a.utf8.elementsEqual(b.utf8)
        }
    }
}
