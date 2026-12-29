import AppKit

// A window keeps this position only while the conversation is open. A document
// offset would drift after typing above the quote, and a point after reflow.
struct CommentPosition: Equatable {
    fileprivate let rowID: String
    fileprivate let offset: Int // UTF-16 relative to this row's quoted text.
}

struct CommentPiece {
    fileprivate let rowID: String
    fileprivate let origin: Int
    fileprivate let range: NSRange
    let rect: NSRect

    func position(at index: Int) -> CommentPosition {
        // Both ends of a soft wrap can report the same insertion index. Keep
        // the position inside the visual piece that actually received the click.
        let inside = min(max(index, range.location), NSMaxRange(range) - 1)
        return CommentPosition(rowID: rowID, offset: inside - origin)
    }

    fileprivate func contains(_ position: CommentPosition) -> Bool {
        rowID == position.rowID && (range.location - origin ..< NSMaxRange(range) - origin).contains(position.offset)
    }
}

extension OutlineEditor {
    func commentPosition(for anchor: CommentAnchor) -> CommentPosition? {
        let selection = selectedRange()
        var result: CommentPosition?
        visibleCommentPieces(for: anchor) { piece, _ in
            if result == nil { result = piece.position(at: piece.range.location) }
            guard selection.length == 0, !self.isOutlineMode else { return false }
            let end = NSMaxRange(piece.range)
            guard (piece.range.location...end).contains(selection.location) else { return true }
            result = piece.position(at: selection.location)
            return selection.location == end && self.selectionAffinity == .downstream
        }
        return result
    }

    func commentRects(for anchor: CommentAnchor, near position: CommentPosition?) ->
        (target: NSRect, selection: NSRect, line: NSRect, row: NSRect)? {
        var chosen: (NSRect, RowLayout)?
        var selection = NSRect.null
        visibleCommentPieces(for: anchor) { piece, row in
            if chosen == nil || position.map(piece.contains) == true { chosen = (piece.rect, row) }
            selection = selection.union(piece.rect)
            return true
        }
        guard let (target, row) = chosen else { return nil }
        assert(selection.contains(target))
        let paragraph = NSRect(x: visibleRect.minX, y: row.top, width: visibleRect.width, height: row.bottom - row.top)
        return (target, selection, commentLine(containing: target, in: row), paragraph.intersection(visibleRect))
    }

    // Leave the rest of the clicked visual line readable without laying out
    // paragraphs outside the viewport.
    private func commentLine(containing target: NSRect, in row: RowLayout) -> NSRect {
        let y = target.midY - row.origin.y
        guard let line = row.fragment?.textLineFragments.first(where: {
            let bounds = $0.typographicBounds
            return bounds.minY <= y && y < bounds.maxY
        }) else { return target }
        let bounds = line.typographicBounds.offsetBy(dx: row.origin.x, dy: row.origin.y)
        return target.union(bounds.intersection(visibleRect))
    }

    private func visibleCommentPieces(for source: CommentAnchor, _ visit: (CommentPiece, RowLayout) -> Bool) {
        let anchor = source.displayAnchor
        guard let workspace, !restoringTree, composition.pending == nil, !hasMarkedText(),
              anchor.isValid, anchor.emptyRow != true else { return }
        let clip = visibleRect
        for row in visibleRows() where row.bottom > clip.minY && row.top < clip.maxY {
            guard let id = workspace.ids[row.id], let part = anchor.segments.first(where: { $0.rowID == id }) else {
                continue
            }
            let line = lines[row.index]
            guard let local = part.range(in: workspace.commentText(outline.rows[line.row])) else { continue }
            let range = NSRange(location: line.start + local.location, length: local.length)
            var more = true
            enumerateCommentPieces(rowID: id, range: range) { piece in
                more = visit(piece, row)
                return more
            }
            if !more { break }
        }
    }

    func enumerateCommentPieces(rowID: String, range: NSRange, _ visit: (CommentPiece) -> Bool) {
        guard let manager = textLayoutManager else { return }
        let start = manager.documentRange.location
        let clip = visibleRect
        enumerateCommentSegments(for: range, options: []) { segment, rect in
            let shown = rect.intersection(clip)
            guard !shown.isEmpty, let segment else { return true }
            let offset = manager.offset(from: start, to: segment.location)
            let length = manager.offset(from: segment.location, to: segment.endLocation)
            let part = NSIntersectionRange(range, NSRange(location: offset, length: length))
            guard part.length > 0 else { return true }
            return visit(CommentPiece(rowID: rowID, origin: range.location, range: part, rect: shown))
        }
    }
}
