import AppKit

extension OutlineEditor {
    private var canAnchorComment: Bool {
        workspace != nil && !restoringTree && composition.pending == nil && !hasMarkedText()
            && selectedRanges.count == 1 && selectedRange().location != NSNotFound
    }

    var selectedCommentAnchor: CommentAnchor? {
        guard canAnchorComment, !isOutlineMode, selectedRange().length > 0 else { return nil }
        return commentAnchor(for: selectedRange())
    }

    var currentRowCommentAnchor: CommentAnchor? {
        guard canAnchorComment, selectedRange().length == 0 || isOutlineMode,
              selectedLines.count == 1 else { return nil }
        if outline.rows.count == 1, let row = outline.rows.first, row.text.isEmpty,
           let id = workspace?.ids[row.id] {
            let blank = CommentAnchor.blank(rowID: id)
            return blank.isValid ? blank : nil
        }
        var anchor = commentAnchor(for: textRange(selectedLines))
        anchor?.withoutSelection = true
        return anchor
    }

    private func commentAnchor(for range: NSRange) -> CommentAnchor? {
        guard let workspace, range.length <= CommentAnchor.maxBytes + CommentAnchor.maxSegments else { return nil }
        let touched = lineRange(range)
        guard touched.count <= CommentAnchor.maxSegments else { return nil }
        var parts = [CommentSegment]()
        for line in lines[touched] {
            let row = outline.rows[line.row]
            let span = NSRange(location: line.start, length: row.text.utf16.count)
            let overlap = NSIntersectionRange(range, span)
            guard overlap.length > 0 else { continue }
            let local = NSRange(location: overlap.location - line.start, length: overlap.length)
            guard let id = workspace.ids[row.id],
                  let part = CommentSegment.capture(rowID: id, text: workspace.commentText(row), range: local) else {
                return nil
            }
            parts.append(part)
        }
        let anchor = CommentAnchor(segments: parts)
        return anchor.isValid ? anchor : nil
    }

    func setCommentHighlights(_ anchors: [String: CommentAnchor], active: String? = nil) {
        commentHighlights.set(anchors, active: active, in: self)
    }

    func hasCommentTarget(_ anchor: CommentAnchor, requireAll: Bool = false) -> Bool {
        commentHighlights.target(for: anchor, in: self, requireAll: requireAll) != nil
    }

    @discardableResult
    func revealComment(_ anchor: CommentAnchor) -> Bool {
        finishComposition()
        guard let target = commentHighlights.target(for: anchor.displayAnchor, in: self) else { return false }
        showCompletedTarget(at: target.row)
        let caret = Selection(outline.rows[target.row].id, target.range.location)
        stopMotion()
        if visibleIndex(ofID: caret.first) == nil {
            // Use normal navigation so folds and focused branches stay consistent.
            present(outline, at: caret, reuse: .matching)
        } else {
            restore(caret)
            scrollRangeToVisible(selectedRange())
        }
        return true
    }

    // The selector floats over the first visible piece, even on a wrapped line.
    func commentRect(for range: NSRange) -> NSRect? {
        var result: NSRect?
        enumerateCommentRects(for: range) { rect in
            guard self.visibleRect.intersects(rect) else { return true }
            result = rect
            return false
        }
        return result
    }

    func enumerateCommentRects(for range: NSRange, _ visit: (NSRect) -> Bool) {
        enumerateCommentSegments(for: range, options: .rangeNotRequired) { _, rect in visit(rect) }
    }

    func enumerateCommentSegments(for range: NSRange, options: NSTextLayoutManager.SegmentOptions,
                                  _ visit: (NSTextRange?, NSRect) -> Bool) {
        guard let manager = textLayoutManager, let length = textStorage?.length,
              (0..<length).contains(range.location), (1...(length - range.location)).contains(range.length),
              let start = manager.location(manager.documentRange.location, offsetBy: range.location),
              let end = manager.location(start, offsetBy: range.length),
              let span = NSTextRange(location: start, end: end) else { return }
        manager.enumerateTextSegments(in: span, type: .standard, options: options) { part, rect, _, _ in
            visit(part, rect.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y))
        }
    }
}

extension WorkspaceContent {
    // Local attachment tokens are process-specific. Quotes use the same single
    // object replacement character as TextKit and keep code line breaks as LF.
    func commentText(_ row: Row) -> String {
        let parts = parts(in: row.storedText)
        if parts.count == 1, parts[0].type == .text, let text = parts[0].text { return text }
        return parts.map { $0.type == .text ? ($0.text ?? "") : "\u{fffc}" }.joined()
    }
}
