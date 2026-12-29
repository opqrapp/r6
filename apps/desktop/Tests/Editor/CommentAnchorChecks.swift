import AppKit

@MainActor
func checkCommentAnchors() throws {
    try checkQuoteMatching()
    try checkInlineCommentFocus()
    let frame = NSRect(x: 0, y: 0, width: 480, height: 320)
    let window = CaretWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    let view = OutlineEditor(frame: frame)
    view.allowsMotion = false
    window.contentView = view.makeScrollView()
    window.makeFirstResponder(view)
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    try checkCommentPositions(in: view, window: window)

    func row(_ text: String, depth: Int = 0) -> WorkspaceRow {
        WorkspaceRow(depth: depth, content: [.init(type: .text, text: text)])
    }
    func range(_ text: String) -> NSRange {
        let result = (view.string as NSString).range(of: text, options: [.literal, .backwards])
        precondition(result.location != NSNotFound)
        return result
    }
    func marker(_ position: Int) -> NSColor? {
        let manager = view.textLayoutManager!
        let location = manager.location(manager.documentRange.location, offsetBy: position)!
        var result: NSColor?
        manager.enumerateRenderingAttributes(from: location, reverse: false) { _, attributes, span in
            if span.contains(location) { result = attributes[.backgroundColor] as? NSColor }
            return false
        }
        return result
    }
    let title = row("일정")
    let child = row("한글 👩🏽‍💻과 다음 일정", depth: 1)
    let tail = row("검토 요청")
    let here = NSRange(location: NSNotFound, length: 0)
    try view.loadWorkspace([title, child, tail])
    precondition(view.selectedCommentAnchor == nil && view.currentRowCommentAnchor?.quote == "일정")
    precondition(view.currentRowCommentAnchor?.withoutSelection == true)
    view.setSelectedRange(NSRange(location: 0, length: "일정".utf16.count))
    precondition(view.selectedCommentAnchor?.quote == "일정" && view.selectedCommentAnchor?.withoutSelection == nil)
    view.setSelectedRange(range("👩🏽‍💻과 다음 일정\n검토"))
    let multiple = view.selectedCommentAnchor!
    precondition(multiple.segments.map(\.rowID) == [child.id, tail.id])
    precondition(multiple.quote == "👩🏽‍💻과 다음 일정\n검토")
    precondition(view.hasCommentTarget(multiple, requireAll: true))
    precondition(view.currentRowCommentAnchor == nil)

    let phrase = range("일정")
    view.setSelectedRange(phrase)
    let anchor = view.selectedCommentAnchor!
    precondition(anchor.segments[0].start == "한글 👩🏽‍💻과 다음 ".utf16.count)
    let saved = try view.workspaceRows()
    view.setCommentHighlights(["a": multiple, "b": anchor], active: "b")
    precondition(view.selectedRange() == phrase && window.undoManager?.canUndo == false)
    precondition(marker(0) == nil && marker(range("검토").location) != nil)
    precondition(marker(phrase.location)!.alphaComponent > marker(range("👩🏽‍💻").location)!.alphaComponent)
    precondition(view.textStorage?.attribute(.backgroundColor, at: phrase.location, effectiveRange: nil) == nil)
    let afterMarking = try view.workspaceRows()
    precondition(afterMarking == saved)
    view.setSelectedRange(NSRange(location: 0, length: 0))
    window.displayIfNeeded()
    let box = view.commentRect(for: phrase)!
    let point = NSPoint(x: box.midX, y: box.midY)
    precondition(view.commentHighlights.thread(at: point, in: view)?.id == "b")
    view.setCommentHighlights(["a": multiple, "b": anchor], active: "a")
    precondition(view.commentHighlights.thread(at: point, in: view)?.id == "a")
    view.setCommentHighlights(["b": anchor, "a": anchor], active: "b")
    precondition(view.commentHighlights.thread(at: point, in: view)?.id == "b")
    view.setCommentHighlights(["a": anchor, "b": anchor])
    precondition(view.commentHighlights.thread(at: point, in: view)?.id == "a")
    view.setCommentHighlights(["a": multiple, "b": anchor])
    precondition(view.commentHighlights.thread(at: point, in: view)?.id == "b")
    let blank = NSPoint(x: box.maxX + 10, y: box.midY)
    precondition(view.commentHighlights.thread(at: blank, in: view) == nil)
    func click(_ type: NSEvent.EventType) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
                           modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                           clickCount: 1, pressure: 1)!
    }
    var opened: String?
    view.onOpenComment = { hit in opened = hit.overlaps ? hit.id : nil }
    window.pendingMouseUp = click(.leftMouseUp)
    view.mouseDown(with: click(.leftMouseDown))
    precondition(window.pendingMouseUp == nil && opened == "b")

    // Changing a previous row and then the target row must keep UTF-16 offsets in sync.
    view.setSelectedRange(NSRange(location: 0, length: 0))
    view.insertText("확정 ", replacementRange: here)
    precondition(marker(range("일정").location) != nil)
    view.setSelectedRange(NSRange(location: range("한글").location, length: 0))
    view.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    view.setCommentHighlights(["b": anchor])
    precondition(view.hasMarkedText() && view.currentRowCommentAnchor == nil && view.selectedCommentAnchor == nil)
    precondition(view.commentRects(for: anchor, near: nil) == nil)
    view.insertText("한 ", replacementRange: here)
    precondition(marker(range("일정").location) != nil && marker(range("검토").location) == nil)
    view.setSelectedRange(range("일정"))
    view.deleteBackward(nil)
    precondition(!view.hasCommentTarget(anchor) && !view.revealComment(anchor))
    view.undo(nil)
    precondition(view.hasCommentTarget(anchor) && marker(range("일정").location) != nil)

    try view.loadWorkspace([title, child, tail])
    view.collapseRow(nil)
    precondition(view.commentRects(for: anchor, near: nil) == nil)
    view.selectAll(nil)
    precondition(view.selectedCommentAnchor?.segments.map(\.rowID) == [title.id, tail.id])
    view.setSelectedRange(NSRange(location: 0, length: 0))
    view.moveRowDown(nil)
    precondition(view.string == "검토 요청\n일정" && view.hasCommentTarget(anchor))
    view.setSelectedRange(NSRange(location: 0, length: 0))
    view.focusInRow(nil)
    precondition(view.focusID != nil && view.revealComment(anchor))
    precondition(view.focusID == nil && view.workspaceRowID == child.id)
    precondition(marker(range("일정").location) != nil)
    let moved = try view.workspaceRows()
    try view.loadWorkspace(moved)
    view.setSelectedRange(NSRange(location: view.lines[1].start, length: 0))
    view.collapseRow(nil)
    precondition(!view.string.contains("한글") && view.hasCommentTarget(anchor))
    precondition(view.revealComment(anchor) && view.workspaceRowID == child.id)
    precondition(view.selectedRange() == NSRange(location: range("일정").location, length: 0))
    precondition(marker(range("일정").location) != nil)
    view.setCommentHighlights([:])
    precondition(marker(range("일정").location) == nil)
    try view.loadWorkspace([title, child])
    precondition(view.hasCommentTarget(multiple) && !view.hasCommentTarget(multiple, requireAll: true))
    try view.loadWorkspace([title, row("한글 👩🏽‍💻과 다음 일정")])
    precondition(!view.hasCommentTarget(anchor))

    // A code break stays inside a row. Never send a workspace's attachment token.
    let code = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code),
                                                 .init(type: .text, text: "let a\nlet b")])
    let media = WorkspaceRow(depth: 0, content: [.init(type: .file, assetID: "file", name: "제안.pdf"),
                                                  .init(type: .text, text: " 참고")])
    try view.loadWorkspace([code, media])
    view.selectAll(nil)
    let combined = view.selectedCommentAnchor!
    precondition(combined.segments.map(\.quote) == ["let a\nlet b", "\u{fffc} 참고"])
    view.setCommentHighlights(["c": combined])
    precondition(marker(range("참고").location) != nil && marker(range("let b").location) != nil)
    try view.loadWorkspace([row(""), row("검토")])
    precondition(view.currentRowCommentAnchor == nil)
    view.setSelectedRange(NSRange(location: 0, length: 1))
    precondition(view.selectedCommentAnchor == nil)
    var empty = row("")
    try view.loadWorkspace([empty])
    let placeholder = CommentAnchor.blank(rowID: empty.id)
    precondition(view.currentRowCommentAnchor == placeholder && view.hasCommentTarget(placeholder, requireAll: true))
    precondition(view.revealComment(placeholder) && view.commentPosition(for: placeholder) == nil)
    try view.loadWorkspace([row("")])
    precondition(!view.hasCommentTarget(placeholder))
    empty.content = [.init(type: .text, text: "빈 행")]
    try view.loadWorkspace([empty])
    view.setCommentHighlights(["blank": placeholder])
    precondition(!view.hasCommentTarget(placeholder) && marker(0) == nil)
    precondition(view.currentRowCommentAnchor?.emptyRow == nil && view.currentRowCommentAnchor?.quote == "빈 행")
    print("댓글 선택·한글 조합·첨부·겹침·클릭·행 이동·접기·실행 취소 검사 통과")
}

private func checkQuoteMatching() throws {
    let id = UUID().uuidString
    func capture(_ text: String, _ target: String, last: Bool = true) -> CommentSegment {
        let range = (text as NSString).range(of: target, options: last ? [.literal, .backwards] : .literal)
        return CommentSegment.capture(rowID: id, text: text, range: range)!
    }
    let selected = capture("일정, 일정 확인", "일정")
    let shifted = "일정, 일정, 일정 확인"
    precondition(selected.range(in: shifted) == (shifted as NSString).range(of: "일정", options: .backwards))
    precondition(selected.range(in: "일정,  확인") == nil)
    precondition(capture("일정, 일정", "일정").range(in: "일정") == nil)
    precondition(capture("앞 일정 완료, 뒤 일정 완료", "일정").range(in: "앞 일정 완료") == nil)
    let kept = capture("일정, 일정", "일정", last: false)
    precondition(kept.range(in: "일정, ") == NSRange(location: 0, length: 2))
    precondition(kept.range(in: "일정") == nil)
    precondition(capture("일정, 일정", "일정").range(in: "일정, ") == nil)
    precondition(kept.range(in: ", 일정") == nil)
    precondition(capture("일정, 일정", "일정").range(in: ", 일정") == NSRange(location: 2, length: 2))
    precondition(capture("주간 회의 ", "회의").range(in: "주간  회의 ") == NSRange(location: 4, length: 2))
    let padding = String(repeating: " ", count: 16)
    let padded = capture("주간 회의" + padding, "회의")
    precondition(padded.range(in: "주간 " + padding + "회의" + padding) == NSRange(location: 19, length: 2))
    precondition(padded.range(in: "앞 주간 " + padding + "회의" + padding) == NSRange(location: 21, length: 2))
    let longEmoji = String(repeating: "👩‍", count: 20) + "👩"
    precondition(capture("한", "한").range(in: longEmoji + "한") == NSRange(location: longEmoji.utf16.count, length: 1))
    let gap = " · 🧑🏿‍🚀 긴 문서의 검토 사항을 기록합니다. 다음 항목 "
    let repeated = "일정 완료" + gap + "일정 완료"
    let second = capture(repeated, "일정")
    let first = capture(repeated, "완료", last: false)
    precondition(second.range(in: "일정 완료" + gap + " 완료") == nil)
    precondition(first.range(in: "일정 " + gap + "일정 완료") == nil)
    precondition(second.range(in: "앞 일정 완료" + gap + " 완료") == nil)
    precondition(first.range(in: "앞 일정 " + gap + "일정 완료") == nil)
    let tail = " 인용문을 확인하는 사례입니다"
    let intact = capture("앞 문장 대상" + tail, "대상")
    precondition(intact.range(in: "앞 문장 대상 유지. 앞 문장 " + tail) == NSRange(location: 5, length: 2))
    let edge = capture(gap + repeated, "완료")
    precondition(edge.range(in: gap + "일정 완료" + gap + "일정 ") == nil)
    let moved = "앞 " + repeated
    precondition(second.range(in: moved) == (moved as NSString).range(of: "일정", options: .backwards))
    precondition(capture("검토 일정 완료", "일정").range(in: "일정 완료입니다.") == NSRange(location: 0, length: 2))
    precondition(capture("a", "a").range(in: "a\u{301}") == nil)
    // A partial match inside an emoji cannot compete with the surviving whole quote.
    for (quote, joined) in [("👩", "👩‍💻"), ("👧", "👨‍👩‍👧"), ("🇰", "🇰🇷"), ("1", "1️⃣")] {
        let part = capture(quote, quote)
        let lead = joined + " 그림 / "
        let expected = NSRange(location: lead.utf16.count, length: quote.utf16.count)
        precondition(part.range(in: lead + quote) == expected)
        precondition(part.range(in: joined) == nil)
        precondition(part.range(in: lead + quote + " / " + quote) == nil)
        precondition(capture(joined + " " + quote, quote).range(in: lead + quote) == expected)
    }
    let context = capture("그 👩", "그")
    let inserted = "그 👩‍💻 그림 / "
    precondition(context.range(in: inserted + "그 👩") == NSRange(location: inserted.utf16.count, length: 1))
    // Tabs break before a combining mark. Both tabs are whole matches.
    precondition(capture("검토 \t", "\t").range(in: "\t\u{094D}\u{0306}a\t") == nil)
    let changed = "일정, 일요일 일정 확인"
    precondition(selected.range(in: changed) == (changed as NSString).range(of: "일정", options: .backwards))
    let ambiguous = capture("같음", "같음")
    precondition(ambiguous.range(in: "새로 같은 행 같음 또 같음") == nil)
    let edited = capture("앞의 검토 일정 확정", "검토 일정")
    precondition(edited.range(in: "앞의 검토 예정 일정 확정") == NSRange(location: 3, length: "검토 예정 일정".utf16.count))

    // Normalization can change the UTF-16 lengths of both the prefix and the quote.
    let prefix = "👨‍👩‍👧‍👦 회의 "
    let sentence = prefix + "한 건"
    let original = capture(sentence, "한")
    let decomposed = sentence.decomposedStringWithCanonicalMapping
    let syllable = "한".decomposedStringWithCanonicalMapping
    let expanded = (decomposed as NSString).range(of: syllable, options: .literal)
    precondition(original.range(in: decomposed + " / " + sentence) == expanded)
    precondition(original.range(in: "앞 " + decomposed + " / " + sentence) == nil)
    precondition(original.range(in: decomposed + " / 한") == expanded)
    let compact = capture(decomposed, syllable)
    precondition(compact.range(in: sentence) == NSRange(location: prefix.utf16.count, length: 1))
    precondition(compact.range(in: prefix + " 건") == nil)
    let bare = CommentSegment(rowID: id, start: 3, quote: "한", prefix: "", suffix: "")
    precondition(bare.range(in: "한, " + syllable + ", 한") == NSRange(location: 3, length: 3))
    precondition(capture("한한", "한한").range(in: "앞 " + syllable + "한한") == nil)
    let preceding = "한 건 abcdefghijkl한xyz"
    let removed = capture(preceding + "한 건", "한")
    precondition(removed.range(in: (preceding + " 건").decomposedStringWithCanonicalMapping) == nil)

    checkRecomposedCommentAnchors()

    // The next whole character can exceed 128 bytes before the 16-character limit.
    let contextLeft = "abcdefghijklm노트 "
    for trailing in [String(repeating: "🧑🏿‍🚀", count: 9), "앞" + String(repeating: syllable, count: 14)] {
        let lead = "일정" + trailing + " / " + contextLeft
        let part = capture(lead + "일정" + trailing, "일정")
        precondition(part.suffix.utf8.count == 120)
        precondition(part.range(in: lead + trailing) == nil)
        let composed = (lead + trailing).precomposedStringWithCanonicalMapping
        precondition(part.range(in: composed) == nil && part.range(in: "앞 " + composed) == nil)
        let other = contextLeft + "일정 먼저 / " + contextLeft
        precondition(capture(other + "일정" + trailing, "일정").range(in: "앞 " + other + trailing) == nil)
        let moved = "앞 " + lead + "일정" + trailing
        precondition(part.range(in: moved) == (moved as NSString).range(of: "일정", options: .backwards))
    }

    let short = "앞" + String(repeating: syllable, count: 13)
    let originalShort = capture(contextLeft + "일정" + short, "일정")
    let insertedShort = contextLeft + short + "확인 "
    precondition(originalShort.range(in: insertedShort + "일정" + short)?.location == insertedShort.utf16.count)

    let emoji = String(repeating: "👩🏽‍💻", count: 20)
    let bounded = capture(emoji + "보고서" + emoji, "보고서")
    precondition(bounded.prefix.utf8.count <= 128 && bounded.suffix.utf8.count <= 128)
    let anchor = CommentAnchor(segments: [bounded])
    let decoded = try JSONDecoder().decode(CommentAnchor.self, from: JSONEncoder().encode(anchor))
    precondition(anchor.isValid && anchor == decoded)
    precondition(!CommentAnchor(segments: [bounded, bounded]).isValid)
    for bad in ["", "\u{0}", "\r", String(repeating: "검", count: 6000)] {
        let part = CommentSegment(rowID: id, start: 0, quote: bad, prefix: "", suffix: "")
        precondition(!CommentAnchor(segments: [part]).isValid)
    }
    let overflow = CommentSegment(rowID: id, start: Int.max, quote: "원문", prefix: "", suffix: "")
    precondition(overflow.range(in: "원문") == nil)
}

@MainActor
private func checkInlineCommentFocus() throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    try autoreleasepool { try checkInlineCommentFocus(in: directory) }
}

@MainActor
private func checkInlineCommentFocus(in directory: URL) throws {
    let store = try WorkspaceStore(url: directory.appendingPathComponent("댓글.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let text = "검토 요청할 내용입니다."
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: text)])
    let document = try store.create(.document, name: "질문", parent: nil, rows: [row])
    let span = (text as NSString).range(of: "요청할 내용")
    let anchor = CommentAnchor(segments: [CommentSegment.capture(rowID: row.id, text: text, range: span)!])
    let comments = WorkspaceComments()
    comments.open(store)
    let id = try comments.add(documentID: document.id, anchor: anchor, body: "어떻게 생각하세요?")
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    let window = owner.window!
    defer { window.close() }
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.orderBack(nil)
    window.setContentSize(NSSize(width: 1300, height: 600))
    window.contentView?.layoutSubtreeIfNeeded()
    // Commit the window frame before AppKit converts the queued mouse-up to screen coordinates.
    CATransaction.flush()
    let view = owner.editor!
    view.allowsMotion = false
    let width = owner.detail.body.frame.width
    func click(_ offset: Int) {
        window.displayIfNeeded()
        view.textLayoutManager?.textViewportLayoutController.layoutViewport()
        let rect = view.commentRect(for: NSRange(location: offset, length: 1))!
        let point = NSPoint(x: rect.minX + rect.width / 4, y: rect.midY)
        let expected = view.characterIndexForInsertion(at: point)
        precondition(expected == offset)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        let down = event(.leftMouseDown)
        window.postEvent(event(.leftMouseUp), atStart: true)
        view.mouseDown(with: down)
        precondition(view.selectedRange() == NSRange(location: offset, length: 0))
        precondition(owner.commentUI.screen == .thread(id) && owner.commentUI.isPopupOpen)
        precondition(!owner.commentUI.isDocumentOpen && owner.detail.body.frame.width == width)
        let sentence = view.commentRect(for: view.textRange(0...0))!
        let line = owner.detail.convert(sentence, from: view)
        precondition(owner.commentUI.panel.frame.minX > line.maxX)
        precondition(window.firstResponder === view)
    }
    click(4)
    let input = owner.commentUI.panel.composer.input
    input.string = "답글 초안"
    click(7)
    view.insertText("새 ", replacementRange: NSRange(location: NSNotFound, length: 0))
    precondition(view.string == "검토 요청할 새 내용입니다." && input.string == "답글 초안")
    owner.toggleComments(nil)
    owner.commentUI.open(id)
    precondition(owner.commentUI.isDocumentOpen && !owner.commentUI.isPopupOpen)
    precondition(window.firstResponder !== input && view.selectedRange().location == span.location)
    try owner.saveCurrent()
}

@MainActor
func checkCommentSyntax() async throws {
    let view = OutlineEditor(frame: NSRect(x: 0, y: 0, width: 500, height: 320))
    let row = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code, language: "swift"),
                                               .init(type: .text, text: "let value = 7")])
    try view.loadWorkspace([row])
    view.setSelectedRange(NSRange(location: 0, length: 3))
    let manager = view.textLayoutManager!
    func attributes() -> [NSAttributedString.Key: Any] {
        var result: [NSAttributedString.Key: Any] = [:]
        manager.enumerateRenderingAttributes(from: manager.documentRange.location, reverse: false) { _, attrs, _ in
            result = attrs
            return false
        }
        return result
    }

    // Mark the keyword before syntax analysis completes. Both layers must survive.
    view.setCommentHighlights(["swift": view.selectedCommentAnchor!])
    for _ in 0..<100 {
        if attributes()[.foregroundColor] != nil { break }
        try await Task.sleep(for: .milliseconds(20))
    }
    let marked = attributes()
    guard let token = marked[.foregroundColor] as? NSColor, marked[.backgroundColor] != nil else {
        preconditionFailure("댓글 강조와 코드 색상이 함께 표시되지 않음")
    }
    view.setCommentHighlights([:])
    let cleared = attributes()
    precondition(cleared[.foregroundColor] as? NSColor == token && cleared[.backgroundColor] == nil)
    let stored = try view.workspaceRows()
    precondition(stored == [row])
}
