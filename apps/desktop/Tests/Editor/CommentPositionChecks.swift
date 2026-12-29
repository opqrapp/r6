import AppKit

@MainActor
func checkCommentPositions(in view: OutlineEditor, window: CaretWindow) throws {
    func layout() {
        window.contentView?.layoutSubtreeIfNeeded()
        view.textLayoutManager?.textViewportLayoutController.layoutViewport()
        window.displayIfNeeded()
    }
    func character(at offset: Int) -> NSRect {
        view.commentRect(for: NSRange(location: offset, length: 1))!
    }

    // The first synthetic mouse clicks can switch overlay scrollers to legacy
    // and rewrap the paragraph between measuring the two sides and clicking them.
    view.enclosingScrollView?.scrollerStyle = .legacy
    let original = window.contentView!.frame.size
    defer { window.setContentSize(original) }
    let text = String(repeating: "가나다라마바사아자차카타파하", count: 5)
    let rows = ["첫 번째 문장", text, "마지막 문장"] + Array(repeating: "아래쪽 내용", count: 20)
    try view.loadWorkspace(rows.map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: $0)]) })
    let middle = view.lines[1].start
    let last = view.lines[2].start
    view.setSelectedRange(NSRange(location: 2, length: 2))
    layout()
    let phrase = view.commentRects(for: view.selectedCommentAnchor!, near: nil)!
    precondition(phrase.target == phrase.selection)
    precondition(phrase.line.minX < phrase.target.minX && phrase.line.maxX > phrase.target.maxX)
    precondition(phrase.line.minX == character(at: 0).minX)
    precondition(abs(phrase.line.maxX - character(at: middle - 2).maxX) < 0.01)
    view.setSelectedRange(NSRange(location: 2, length: last + 1))
    layout()
    let anchor = view.selectedCommentAnchor!
    let initial = view.commentPosition(for: anchor)!
    let first = view.commentRects(for: anchor, near: initial)!
    precondition(first.target.minX == character(at: 2).minX && first.target.midY == character(at: 2).midY)
    precondition(first.selection.maxY == character(at: last).maxY && first.selection.minY == first.target.minY)
    view.setCommentHighlights(["thread": anchor])
    view.setSelectedRange(NSRange(location: middle, length: 0))
    view.moveToEndOfLine(nil)
    let wrap = view.selectedRange()
    let left = character(at: wrap.location - 1)
    let right = character(at: wrap.location)
    precondition(left.midY < right.midY)

    // At the same text offset the caret can occupy either side of the wrap.
    for (affinity, rect) in [(NSSelectionAffinity.upstream, left), (.downstream, right)] {
        view.setSelectedRange(wrap, affinity: affinity, stillSelecting: false)
        let row = view.currentRowCommentAnchor!
        let position = view.commentPosition(for: row)!
        precondition(view.commentRects(for: row, near: position)?.target.midY == rect.midY)
    }

    func click(_ point: NSPoint) -> CommentPosition {
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        var result: CommentPosition?
        view.onOpenComment = { hit in
            precondition(hit.id == "thread" && !hit.overlaps)
            result = hit.position
        }
        // Start each click away from the wrap. Reusing the caret at the same offset
        // on the other visual line can make AppKit extend a selection instead.
        view.setSelectedRange(NSRange(location: middle, length: 0))
        let down = event(.leftMouseDown)
        window.pendingMouseUp = event(.leftMouseUp)
        view.mouseDown(with: down)
        view.onOpenComment = nil
        precondition(window.pendingMouseUp == nil)
        precondition(view.selectedRange() == wrap)
        guard let result else { preconditionFailure("줄바꿈 경계에서 댓글을 열지 못함") }
        return result
    }

    let end = click(NSPoint(x: left.maxX - 0.5, y: left.midY))
    let start = click(NSPoint(x: right.minX + 0.5, y: right.midY))
    precondition(end != start && view.commentRects(for: anchor, near: end)?.target.midY == left.midY)
    let wrapped = view.commentRects(for: anchor, near: start)!
    precondition(wrapped.target.midY == right.midY && wrapped.selection == first.selection)
    view.setSelectedRange(NSRange(location: wrap.location + 1, length: 2))
    let inner = view.commentRects(for: view.selectedCommentAnchor!, near: nil)!
    precondition(inner.line.midY == right.midY && inner.line.height == right.height)
    precondition(inner.line.minX == right.minX && abs(inner.line.maxX - wrapped.target.maxX) < 0.01)
    precondition(inner.line.minX < inner.target.minX && inner.line.maxX > inner.target.maxX)

    view.scroll(NSPoint(x: 0, y: wrapped.target.midY))
    layout()
    let partial = view.commentRects(for: anchor, near: start)!
    precondition(partial.target.minY == view.visibleRect.minY && partial.target.maxY == right.maxY)
    precondition(partial.line.minY == view.visibleRect.minY && partial.line.maxY == right.maxY)
    view.scroll(NSPoint(x: 0, y: right.maxY + 1))
    layout()
    let next = view.commentRects(for: anchor, near: start)!
    precondition(next.target.minY > right.maxY && view.visibleRect.contains(next.selection))
    view.scroll(NSPoint(x: 0, y: first.selection.maxY + 1))
    layout()
    precondition(view.commentRects(for: anchor, near: start) == nil)

    // Reflow and a row move must follow the same text, even with a new prefix.
    view.scroll(.zero)
    window.setContentSize(NSSize(width: 720, height: original.height))
    layout()
    let wide = view.commentRects(for: anchor, near: start)!
    precondition(wide.target.midY == character(at: wrap.location).midY && wide.target.midY < right.midY)
    view.setSelectedRange(NSRange(location: middle, length: 0))
    view.insertText("앞에 ", replacementRange: NSRange(location: NSNotFound, length: 0))
    view.moveRowDown(nil)
    layout()
    let shifted = view.lines[2].start + "앞에 ".utf16.count + wrap.location - middle
    let moved = view.commentRects(for: anchor, near: start)!
    precondition(moved.target.midY == character(at: shifted).midY && moved.target.midY > wide.target.midY)
    view.setCommentHighlights([:])

    let prefix = "제품 출시 일정 "
    let tag = "@에디터"
    let tagged = prefix + tag + " " + text
    try view.loadWorkspace([WorkspaceRow(depth: 0, content: [.init(type: .text, text: tagged)])])
    view.setSelectedRange(NSRange(location: 0, length: tagged.utf16.count))
    layout()
    var request = view.selectedCommentAnchor!
    let tagRange = NSRange(location: prefix.utf16.count, length: tag.utf16.count)
    request.rowMention = tagRange
    let prompt = view.commentRects(for: request, near: nil)!
    precondition(prompt.target.minX == character(at: tagRange.location).minX)
    precondition(prompt.selection.maxX == character(at: NSMaxRange(tagRange) - 1).maxX)
    precondition(prompt.row.maxY > prompt.selection.maxY)
    print("댓글 팝업의 여러 행·줄바꿈·클릭·커서·스크롤·창 크기·행 이동 검사 통과")
}
