import AppKit

struct PresencePoint: Equatable {
    let rowID: String
    let offset: Int
}

extension OutlineEditor {
    var canFollow: Bool {
        !restoringTree && composition.depth == 0 && composition.pending == nil && !hasMarkedText() && rowDrag == nil
    }

    func location(clientID: String, documentID: String, activity: PresenceActivity,
                  pointer: PresencePoint?) -> PresenceLocation? {
        guard let workspace, !restoringTree, composition.depth == 0 else { return nil }
        let selected = composition.pending?.before ?? selection()
        guard let first = workspace.ids[selected.first], let last = workspace.ids[selected.last] else { return nil }
        let rows = visibleRows()
        let visible = visibleRect
        let current = rows.first { $0.id == selected.last }
        var viewport: String?
        if current.map({ $0.bottom > visible.minY && $0.top < visible.maxY }) != true,
           let center = rows.first(where: { $0.bottom >= visible.midY }) ?? rows.last {
            viewport = workspace.ids[center.id]
        }
        let result = PresenceLocation(clientID: clientID, documentID: documentID,
                                      rowID: first, offset: selected.start,
                                      endRowID: last, endOffset: selected.end, outline: selected.outline,
                                      viewport: viewport, activity: activity,
                                      pointerRowID: pointer?.rowID, pointerOffset: pointer?.offset)
        return result.valid ? result : nil
    }

    func presencePointer() -> PresencePoint? {
        guard let window, composition.pending == nil else { return nil }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard visibleRect.contains(point), let row = visibleRows().first(where: {
            $0.top <= point.y && point.y <= $0.bottom
        }), let id = workspace?.ids[row.id] else { return nil }
        let position = characterIndexForInsertion(at: point)
        let line = lines[row.index]
        let width = outline.rows[line.row].text.utf16.count
        guard position != NSNotFound else { return nil }
        return PresencePoint(rowID: id, offset: min(width, max(position, line.start) - line.start))
    }

    // Peer updates can lead or trail local edits. Never ask TextKit to split an extended grapheme.
    func presencePosition(line index: Int, offset: Int) -> Int? {
        guard lines.indices.contains(index), let storage = textStorage else { return nil }
        let line = lines[index]
        let unit = outline.rows[line.row].collaborationColumn(max(0, offset))
        var start = line.start
        // Only the composed rows are ambiguous. The unchanged suffix follows the temporary mark.
        if let pending = composition.pending, line.row >= pending.line.row {
            guard line.row > pending.lastRow, let last = lines.last else { return nil }
            let original = last.start + outline.rows[last.row].text.utf16.count
            start += storage.length - original
        }
        let (position, overflow) = start.addingReportingOverflow(unit)
        return overflow || !(0...storage.length).contains(position) ? nil : position
    }

    func presenceCaret(at position: Int) -> NSRect? {
        guard let manager = textLayoutManager, let storage = textStorage, (0...storage.length).contains(position),
              let anchor = manager.location(manager.documentRange.location, offsetBy: position) else { return nil }
        var result: NSRect?
        manager.enumerateTextSegments(in: NSTextRange(location: anchor), type: .selection,
                                      options: .rangeNotRequired) { _, rect, _, _ in
            var caret = rect.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y)
            caret.size.width = max(1, caret.width)
            result = caret
            return false
        }
        return result
    }

    // Following changes only the viewport. Keep the local insertion point and undo history intact.
    func revealPeer(at row: Int, offset: Int, center: Bool) {
        guard canFollow, outline.rows.indices.contains(row) else { return }
        let id = outline.rows[row].id
        if visibleIndex(ofID: id) == nil {
            let local = selection()
            _ = scope(containing: Selection(id, 0))
            reveal(id)
            present(outline, at: local, scrollToCaret: false, reuse: .matching)
        }
        guard let index = visibleIndex(ofID: id), let target = presencePosition(line: index, offset: offset) else { return }
        scrollRangeToVisible(NSRange(location: target, length: 0))
        guard center else { return }
        layoutSubtreeIfNeeded()
        guard let caret = presenceCaret(at: target) else { return }
        scroll(NSPoint(x: visibleRect.minX, y: max(0, caret.midY - visibleRect.height / 2)))
    }
}
