import AppKit

struct CommentHit {
    let id: String
    let position: CommentPosition
    var overlaps = false
}

// Only rendering attributes reach TextKit. Editing, copying and undoing the
// underlying text must not copy or remove a conversation.
@MainActor
final class CommentHighlights {
    private typealias Mark = (thread: String, segment: CommentSegment)
    private typealias Hit = (thread: String, range: NSRange)

    private var anchors: [String: CommentAnchor] = [:]
    private var byRow: [String: [Mark]] = [:]
    private var localIDs: [String: UInt64] = [:]
    private var hits: [Int: [Hit]] = [:] // Row-local ranges don't shift when earlier rows change.
    private var active: String?
    private var deferred = false
    var onViewportDraw: (() -> Void)?
    var hoveredThread: String?

    func set(_ anchors: [String: CommentAnchor], active: String?, in editor: OutlineEditor) {
        guard !anchors.isEmpty || !byRow.isEmpty else { return }
        // Replies and delivery receipts don't change the ranges painted by TextKit.
        guard deferred || self.active != active || self.anchors != anchors else { return }
        self.anchors = anchors
        byRow.removeAll(keepingCapacity: true)
        self.active = active
        for (thread, anchor) in anchors where anchor.isValid && anchor.emptyRow != true {
            for part in anchor.segments {
                byRow[part.rowID, default: []].append((thread, part))
            }
        }
        for key in byRow.keys {
            // The active or most specific conversation owns an overlapping click.
            byRow[key]?.sort { a, b in
                if a.thread == active || b.thread == active { return a.thread != active }
                if a.segment.quote.utf16.count == b.segment.quote.utf16.count { return a.thread > b.thread }
                return a.segment.quote.utf16.count > b.segment.quote.utf16.count
            }
        }
        deferred = true
        refresh(in: editor)
    }

    private func indexRows(in editor: OutlineEditor, workspace: WorkspaceContent) {
        // Undo can recycle an outline ID. Check its workspace UUID before reuse.
        localIDs = localIDs.filter { byRow[$0.key] != nil && workspace.ids[$0.value] == $0.key }
        guard localIDs.count < byRow.count else { return }
        for row in editor.outline.rows {
            guard let key = workspace.ids[row.id], byRow[key] != nil else { continue }
            localIDs[key] = row.id
            if localIDs.count == byRow.count { break }
        }
        assert(localIDs.count <= byRow.count)
    }

    func target(for anchor: CommentAnchor, in editor: OutlineEditor,
                requireAll: Bool = false) -> (row: Int, range: NSRange)? {
        guard anchor.isValid, let workspace = editor.workspace else { return nil }
        let rows = editor.outline.rows
        var first: (row: Int, range: NSRange)?
        for part in anchor.segments {
            let index: Int?
            if let id = localIDs[part.rowID], workspace.ids[id] == part.rowID {
                index = rows.index(ofID: id)
            } else {
                // A resolved thread can be opened from history without a visible marker.
                index = rows.firstIndex { workspace.ids[$0.id] == part.rowID }
            }
            if anchor.emptyRow == true {
                guard let index, rows[index].text.isEmpty else { return nil }
                return (index, NSRange(location: 0, length: 0))
            }
            guard let index, let range = part.range(in: workspace.commentText(rows[index])) else {
                if requireAll { return nil }
                continue
            }
            if first == nil { first = (index, range) }
            if !requireAll { break }
        }
        return first
    }

    func refresh(in editor: OutlineEditor) {
        guard !byRow.isEmpty || deferred else { return }
        guard editor.composition.pending == nil, !editor.hasMarkedText(), let manager = editor.textLayoutManager else {
            deferred = true
            return
        }
        deferred = false
        hits.removeAll(keepingCapacity: true)
        manager.removeRenderingAttribute(.backgroundColor, for: manager.documentRange)
        editor.needsDisplay = true
        guard let workspace = editor.workspace else { return }
        indexRows(in: editor, workspace: workspace)
        for (key, id) in localIDs {
            guard let index = editor.visibleIndex(ofID: id), let marks = byRow[key] else { continue }
            paint(marks, on: editor.lines[index], in: editor, manager: manager, workspace: workspace)
        }
    }

    func committed(_ line: OutlineEditor.Line, in editor: OutlineEditor) {
        if deferred {
            refresh(in: editor)
            return
        }
        guard !byRow.isEmpty, let workspace = editor.workspace, let manager = editor.textLayoutManager else { return }
        let row = editor.outline.rows[line.row]
        guard let key = workspace.ids[row.id], let marks = byRow[key] else { return }
        hits[line.row] = nil
        if let start = manager.location(manager.documentRange.location, offsetBy: line.start),
           let end = manager.location(start, offsetBy: row.text.utf16.count),
           let range = NSTextRange(location: start, end: end) {
            manager.removeRenderingAttribute(.backgroundColor, for: range)
        }
        paint(marks, on: line, in: editor, manager: manager, workspace: workspace)
        editor.needsDisplay = true
    }

    private func paint(_ marks: [Mark], on line: OutlineEditor.Line, in editor: OutlineEditor,
                       manager: NSTextLayoutManager, workspace: WorkspaceContent) {
        let text = workspace.commentText(editor.outline.rows[line.row])
        guard let origin = manager.location(manager.documentRange.location, offsetBy: line.start) else { return }
        for mark in marks {
            guard let range = mark.segment.range(in: text),
                  let start = manager.location(origin, offsetBy: range.location),
                  let end = manager.location(start, offsetBy: range.length),
                  let span = NSTextRange(location: start, end: end) else { continue }
            let background = NSColor.systemYellow.withAlphaComponent(mark.thread == active ? 0.30 : 0.07)
            manager.addRenderingAttribute(.backgroundColor, value: background, for: span)
            hits[line.row, default: []].append((mark.thread, range))
        }
    }

    // Reuse ranges already validated against the live text. Never search the
    // entire document or lay out offscreen rows just to display a preview.
    func visibleMarks(in editor: OutlineEditor, rows: [RowLayout], limit: Int) -> [(id: String, rect: NSRect)] {
        guard !deferred, !hits.isEmpty, editor.canFollow, limit > 0 else { return [] }
        var visible = [(id: String, rect: NSRect)]()
        var seen = Set<String>()
        for row in rows {
            let line = editor.lines[row.index]
            guard let matches = hits[line.row] else { continue }
            for mark in matches.reversed().prefix(limit) where !seen.contains(mark.thread) {
                let (start, overflow) = line.start.addingReportingOverflow(mark.range.location)
                guard !overflow, let rect = editor.commentRect(for: NSRange(location: start, length: mark.range.length))
                else { continue }
                visible.append((mark.thread, rect))
                seen.insert(mark.thread)
                if visible.count == limit { return visible }
            }
        }
        return visible
    }

    // TextKit 2 ignores temporary underline styles on some macOS versions.
    func drawUnderlines(in dirty: NSRect, editor: OutlineEditor) {
        onViewportDraw?()
        guard !hits.isEmpty, !editor.restoringTree, let manager = editor.textLayoutManager else { return }
        for row in editor.visibleRows() where row.bottom > dirty.minY && row.top < dirty.maxY {
            let index = editor.lines[row.index].row
            guard let matches = hits[index], let fragment = row.fragment else { continue }
            // Composing text can shift the following rows before the outline changes.
            if let pending = editor.composition.pending, (pending.line.row...pending.lastRow).contains(index) { continue }
            let origin = manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location)
            for hit in matches {
                let range = NSRange(location: origin + hit.range.location, length: hit.range.length)
                let hovered = hit.thread == hoveredThread
                let color = NSColor.systemOrange.withAlphaComponent(hit.thread == active || hovered ? 0.95 : 0.68)
                editor.enumerateCommentRects(for: range) { rect in
                    if hovered {
                        NSColor.systemYellow.withAlphaComponent(0.18).setFill()
                        rect.intersection(dirty).fill()
                    }
                    color.setFill()
                    NSRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1).intersection(dirty).fill()
                    return true
                }
            }
        }
    }

    func thread(at point: NSPoint, in editor: OutlineEditor) -> CommentHit? {
        guard !hits.isEmpty, !deferred, editor.composition.pending == nil, !editor.hasMarkedText() else { return nil }
        let index = editor.characterIndexForInsertion(at: point)
        let line = editor.lines[editor.line(at: index)]
        guard let matches = hits[line.row], let id = editor.workspace?.ids[editor.outline.rows[line.row].id] else {
            return nil
        }
        var first: CommentHit?
        for hit in matches.reversed() {
            let range = NSRange(location: line.start + hit.range.location, length: hit.range.length)
            guard (range.location...NSMaxRange(range)).contains(index) else { continue }
            var position: CommentPosition?
            editor.enumerateCommentPieces(rowID: id, range: range) { piece in
                guard piece.rect.contains(point) else { return true }
                position = piece.position(at: index)
                return false
            }
            guard let position else { continue }
            if first == nil { first = CommentHit(id: hit.thread, position: position) }
            else if hit.thread != first?.id {
                first?.overlaps = true
                break
            }
        }
        return first
    }
}
