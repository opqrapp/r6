import AppKit

@MainActor
func checkCommentPlacement() throws {
    checkDiscussionReading()
    checkCommentComposerLayout()
    checkCommentMarginPlacement()
    checkPromptPlacement()
    let body = NSRect(x: 0, y: 0, width: 780, height: 620)
    let short = NSRect(x: 92, y: 540, width: 120, height: 24)
    let line = NSRect(x: 42, y: 540, width: 262, height: 24)
    let popup = CommentPlacement.frame(in: body, target: short, selection: short, line: line, height: 44)
    precondition(popup.height == 44 && popup.maxY < line.minY && popup.minX == short.minX)
    let low = NSRect(x: 0, y: 0, width: 780, height: 310)
    let inset = short.offsetBy(dx: 510, dy: -400)
    let left = CommentPlacement.frame(in: low, target: inset, selection: inset, line: inset, height: 2_000)
    precondition(low.contains(left) && left.maxX < inset.minX && left.width == CommentPanel.width)

    let wide = NSRect(x: 25, y: 355, width: 732, height: 120)
    let last = NSRect(x: 30, y: 355, width: 655, height: 24)
    let below = CommentPlacement.frame(in: body, target: last, selection: wide, line: last, height: 720)
    precondition(body.contains(below) && below.maxY < wide.minY && below.height >= 250)
    let bottom = wide.offsetBy(dx: 0, dy: -345)
    let above = CommentPlacement.frame(in: body, target: bottom, selection: bottom, line: bottom, height: 300)
    precondition(body.contains(above) && above.minY > bottom.maxY && above.height == 300)
    let full = CommentPlacement.frame(in: body, target: last, selection: body, line: last, height: 1_000)
    precondition(body.contains(full) && !full.intersects(last))

    let small = NSRect(x: 0, y: 0, width: 320, height: 297)
    let center = NSRect(x: 35, y: 136, width: 237, height: 24)
    let compact = CommentPlacement.frame(in: small, target: center, selection: center, line: center,
                                         height: 710, compactMinimum: 118)
    precondition(small.contains(compact) && !center.intersects(compact) && (118...121).contains(compact.height))

    for w: CGFloat in [320, 365, 560, 650, 1_100] {
        for h: CGFloat in [297, 480, 815] {
            let bounds = NSRect(x: 0, y: 0, width: w, height: h)
            for x: CGFloat in [0, w / 2, w - 40] {
                for y: CGFloat in [0, h / 2, h - 22] {
                    let mark = NSRect(x: x, y: y, width: 40, height: 22)
                    for size: CGFloat in [128, 219, 1_000] {
                        let card = CommentPlacement.frame(in: bounds, target: mark, selection: mark, line: mark,
                                                          height: size)
                        precondition(bounds.contains(card) && card.width >= 300 && card.height >= min(219, size))
                        if h >= 600 || w >= 900 { precondition(!card.intersects(mark)) }
                    }
                }
            }
        }
    }
    try checkFlatDiscussions()
    try checkCommentTracking()
    print("댓글 팝업 위치, 창 크기, 스크롤 추적, 바깥 클릭과 Esc 검사 통과")
}

@MainActor
private func checkPromptPlacement() {
    // A narrow split can start midway across the detail view.
    let pane = NSRect(x: 461, y: 76, width: 260, height: 360)
    let row = NSRect(x: 470, y: 261, width: 236, height: 116)
    let tag = NSRect(x: 583, y: 320, width: 60, height: 22)
    func prompt(_ area: NSRect, _ row: NSRect, _ tag: NSRect, height: CGFloat = 132) -> NSRect {
        CommentPlacement.frame(in: area, target: tag, selection: tag, line: row,
                               height: height, compactMinimum: 88, promptRow: row)
    }
    let below = prompt(pane, row, tag)
    precondition(pane.contains(below) && below.maxY < row.minY && below.height == 132)
    precondition(below.width == CommentPlacement.width(in: pane) && below.minX > pane.minX)
    let bottom = row.offsetBy(dx: 0, dy: -170)
    let above = prompt(pane, bottom, tag.offsetBy(dx: 0, dy: -170))
    precondition(pane.contains(above) && above.minY > bottom.maxY)
    let wide = NSRect(x: 430, y: 76, width: 720, height: 360)
    let aligned = prompt(wide, row, tag)
    precondition(aligned.minX == tag.minX && aligned.maxY < row.minY)
    let long = prompt(pane, row, tag, height: 223)
    precondition((88..<223).contains(long.height) && long.maxY < row.minY)
    let wrapped = prompt(pane, pane, tag)
    precondition(!wrapped.isEmpty && !wrapped.intersects(tag))
    let short = pane.insetBy(dx: 0, dy: 110)
    let middle = NSRect(x: 490, y: short.midY - 11, width: 72, height: 22)
    precondition(prompt(short, middle, middle).isEmpty)
}

@MainActor
private func checkCommentTracking() throws {
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    let store = try fixture.store("스크롤")
    defer { clearNavigationHistory(store) }
    let text = "금요일 오전에 의견을 모읍니다."
    let rows = (0..<90).map { _ in WorkspaceRow(depth: 0, content: [.init(type: .text, text: text)]) }
    _ = try store.create(.document, name: "댓글 이동", parent: nil, rows: rows)
    let owner = WorkspaceWindow(store: store)
    let window = owner.window!
    defer { window.close() }
    try owner.start()
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.setContentSize(NSSize(width: 1_300, height: 740))
    window.orderBack(nil)
    let editor = owner.editor!
    editor.allowsMotion = false
    let ui = owner.commentUI
    let input = ui.panel.composer.input
    let selected = NSRange(location: editor.lines[8].start, length: 6)
    func layout() {
        window.contentView?.layoutSubtreeIfNeeded()
        editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
        window.displayIfNeeded()
    }
    func waitFor(_ condition: () -> Bool, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(2)
        while !condition(), Date() < deadline {
            _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        precondition(condition(), "댓글 위치가 갱신되지 않았습니다.", line: line)
    }
    editor.setSelectedRange(selected)
    layout()
    let anchor = ui.anchor!
    owner.addComment(nil)
    layout()
    let first = ui.panel.frame
    let source = owner.detail.convert(editor.commentRects(for: anchor, near: nil)!.line, from: editor)
    precondition(first.minX > source.maxX && first.height == ui.panel.preferredPopupHeight)
    input.insertText("검토할 내용", replacementRange: NSRange(location: NSNotFound, length: 0))
    editor.scroll(NSPoint(x: 0, y: 60))
    layout()
    waitFor { ui.panel.frame.minY > first.minY + 50 }
    precondition(ui.isPopupOpen && window.firstResponder === input)
    window.setContentSize(NSSize(width: 630, height: 520))
    layout()
    waitFor { owner.detail.body.frame.contains(ui.panel.frame) }
    precondition(ui.isPopupOpen && editor.commentRects(for: anchor, near: nil) != nil)
    editor.scroll(NSPoint(x: 0, y: 900))
    layout()
    waitFor { ui.panel.isHidden }
    precondition(ui.screen == .list && window.firstResponder === editor)
    // A keyboard command still refers to the selection left offscreen.
    editor.scroll(NSPoint(x: 0, y: 920))
    layout()
    precondition(editor.selectedRange() == selected && editor.commentRects(for: anchor, near: nil) == nil)
    owner.addComment(nil)
    layout()
    waitFor { editor.commentRects(for: anchor, near: nil) != nil }
    precondition(ui.isPopupOpen && input.string == "검토할 내용")
    let event = NSEvent.mouseEvent(with: .otherMouseDown, location: NSPoint(x: 20, y: 20), modifierFlags: [],
                                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                   context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    NSApp.sendEvent(event)
    precondition(ui.panel.isHidden && window.firstResponder === editor)
    editor.setSelectedRange(selected)
    owner.addComment(nil)
    precondition(ui.isPopupOpen && input.string == "검토할 내용")
    window.makeFirstResponder(editor)
    let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                  windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                  charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
    NSApp.sendEvent(escape)
    precondition(ui.panel.isHidden && !editor.isOutlineMode)

    window.setContentSize(NSSize(width: 630, height: 340))
    editor.setSelectedRange(selected)
    layout()
    editor.scrollRangeToVisible(selected)
    layout()
    let mark = editor.commentRects(for: anchor, near: nil)!.target
    editor.scroll(NSPoint(x: 0, y: mark.midY - editor.visibleRect.height / 2))
    layout()
    owner.addComment(nil)
    ui.panel.composer.confirm()
    layout()
    let sourceLine = owner.detail.convert(editor.commentRects(for: anchor, near: nil)!.target, from: editor)
    precondition(ui.isPopupOpen && !ui.panel.frame.intersects(sourceLine),
                 "popup \(ui.panel.frame), line \(sourceLine), body \(owner.detail.body.frame), compact \(ui.panel.compactPopupHeight ?? 0)")
    precondition(ui.panel.composer.frame.height == ui.panel.composer.compactPopupHeight)
    precondition(window.firstResponder === editor && ui.panel.composer.focusReply())
    (window.firstResponder as! CommentReplyButton).performClick(nil)
    layout()
    precondition(input.visibleRect.height >= 22 && window.firstResponder === input)

    guard case .thread(let id) = ui.screen else { throw SyncFailure.invalid }
    let comments = owner.syncUI.comments
    let scroll = ui.panel.subviews.compactMap { $0 as? NSScrollView }.first!
    for index in 1...45 { try comments.reply(to: id, body: "검토 의견 " + String(index)) }
    waitFor { scroll.documentView!.frame.height > 1_800 && ui.panel.atEnd }
    precondition(!ui.panel.frame.intersects(sourceLine) && ui.panel.limit == 40)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: 360))
    scroll.reflectScrolledClipView(scroll.contentView)
    precondition(!ui.panel.atEnd)
    let multiline = (1...30).map { "새로운 의견 \($0)" }.joined(separator: "\n")
    try comments.reply(to: id, body: multiline)
    waitFor { ui.panel.limit == 41 }
    precondition(scroll.contentView.bounds.minY == 360)
    let stack = ui.panel.list
    let previous = stack.arrangedSubviews.first { row in
        row.identifier?.rawValue.hasPrefix("comment-") == true && !row.visibleRect.isEmpty
    }!.identifier
    owner.toggleComments(nil)
    layout()
    precondition(ui.isDocumentOpen && ui.panel.back.isHidden)
    precondition(stack.arrangedSubviews.contains { $0.identifier == previous && !$0.visibleRect.isEmpty })
    // Transferring a popup reveals its target but does not advance the saved prefix.
    ui.panel.close.performClick(nil)
    owner.toggleComments(nil)
    layout()
    func count() -> Int {
        stack.arrangedSubviews.filter { $0.identifier?.rawValue.hasPrefix("comment-") == true }.count
    }
    precondition(count() == 3)
    for expected in stride(from: 8, through: 48, by: 5) {
        let more = stack.arrangedSubviews.first { $0.identifier?.rawValue == "more-" + id } as! NSButton
        more.performClick(nil)
        layout()
        precondition(count() == min(expected, 47))
    }
    ui.open(id)
    layout()
    ui.panel.restorePosition(360)
    window.setContentSize(NSSize(width: 630, height: 620))
    layout()
    let reading = scroll.contentView.bounds.minY
    let tab = owner.paneLayout.activeTab!.id
    let other = try store.create(.document, name: "비교 문서", parent: nil)
    try owner.openDocument(other.id)
    precondition(owner.currentID == other.id && !ui.isDocumentOpen)
    owner.performPaneAction(.selectTab(tab))
    layout()
    precondition(ui.isDocumentOpen && ui.screen == .thread(id) && count() == 47)
    precondition(abs(scroll.contentView.bounds.minY - reading) < 2, "다른 탭에서 돌아오면 읽던 답글을 보여야 합니다.")
    window.setContentSize(NSSize(width: 630, height: 490))
    layout()
    guard !ui.panel.atEnd, scroll.contentView.bounds.minY == reading else {
        throw WorkspaceIssue("댓글창을 줄였을 때 읽고 있던 이전 답글이 이동했습니다.")
    }
    let end = scroll.documentView!.bounds.height - scroll.contentView.bounds.height
    scroll.contentView.scroll(to: NSPoint(x: 0, y: end))
    scroll.reflectScrolledClipView(scroll.contentView)
    precondition(ui.panel.atEnd)
    window.setContentSize(NSSize(width: 630, height: 340))
    layout()
    let followed = ui.panel.atEnd
    let document = scroll.documentView!
    guard let body = commentLabel(in: document, lines: 0, text: multiline), body.frame.height > 300 else {
        throw WorkspaceIssue("열린 대화의 여러 줄 답글이 잘렸습니다.")
    }

    editor.setSelectedRange(NSRange(location: 0, length: editor.lines[24].start))
    owner.addComment(nil)
    layout()
    if ui.isPopupOpen {
        precondition(ui.isDocumentOpen)
        owner.toggleComments(nil)
        layout()
    }
    guard case .new(let quote, nil) = ui.screen, quote.segments.count == 24,
          let citation = commentLabel(in: document, lines: 4, text: quote.quote) else { throw SyncFailure.invalid }
    let citationFits = fitsPreview(citation)
    input.insertText(multiline, replacementRange: NSRange(location: NSNotFound, length: 0))
    ui.panel.composer.confirm()
    layout()
    let singleLine = quote.quote.replacingOccurrences(of: "\n", with: " ")
    guard ui.panel.back.isHidden, let body = commentLabel(in: document, lines: 0, text: multiline),
          let excerpt = commentLabel(in: document, lines: 1, text: singleLine) else { throw SyncFailure.invalid }
    guard followed, citationFits, body.frame.height > 300, fitsPreview(excerpt) else {
        throw WorkspaceIssue("댓글창 축소 후 마지막 답글 표시 \(followed), 인용·댓글·발췌 높이 " +
                             "\(citation.frame.height)·\(body.frame.height)·\(excerpt.frame.height)")
    }
    print("화면 밖 선택 복구, 최소 크기 팝업과 긴 대화의 읽기 위치 유지, 여러 줄 댓글 미리보기 통과")
}

@MainActor
private func commentLabel(in view: NSView, lines: Int, text: String) -> NSTextField? {
    if let field = view as? NSTextField, field.maximumNumberOfLines == lines,
       field.stringValue.contains(text) { return field }
    for child in view.subviews {
        if let result = commentLabel(in: child, lines: lines, text: text) { return result }
    }
    return nil
}

@MainActor
private func fitsPreview(_ field: NSTextField) -> Bool {
    guard let font = field.font else { return false }
    let line = NSLayoutManager().defaultLineHeight(for: font)
    return field.frame.height > 0 && field.frame.height <= CGFloat(field.maximumNumberOfLines) * ceil(line) + 4
}
