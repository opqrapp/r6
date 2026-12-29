import AppKit

@MainActor
func checkCommentPanel() throws {
    checkCommentSidebarWidth()
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    let store = try fixture.store("댓글 패널")
    defer { clearNavigationHistory(store) }
    let document = try store.create(.document, name: "가", parent: nil)
    let other = try store.create(.document, name: "나", parent: nil)
    let owner = WorkspaceWindow(store: store)
    let window = owner.window!
    defer { window.close() }
    try owner.start()
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.orderBack(nil)
    let editor = owner.editor!
    editor.allowsMotion = false
    let text = "검토할 내용은 목요일 일정입니다."
    let here = NSRange(location: NSNotFound, length: 0)
    let selection = (text as NSString).range(of: "목요일 일정")
    let ui = owner.commentUI
    let panel = ui.panel
    let input = panel.composer.input
    checkAppFont(panel.resolve.font, size: 12, hangul: "NanumSquareNeo-cBd")
    checkAppFont(panel.more("댓글 더 보기").font, size: NSFont.systemFontSize, hangul: "NanumSquareNeo-bRg")
    let log = owner.syncUI.comments
    let command = WorkspaceMenuCommand.addComment.menuItem()
    window.makeFirstResponder(editor)
    precondition(ui.panel.isHidden && owner.validateMenuItem(command))
    editor.insertText(text, replacementRange: here)
    editor.setSelectedRange(selection)
    window.displayIfNeeded()
    editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
    ui.shortcut.reposition()
    precondition(!ui.shortcut.isHidden && owner.validateMenuItem(command))
    try checkAddCommentCommand(owner, menuItem: command, selection: selection)
    guard let anchor = ui.anchor, anchor.quote == "목요일 일정" else { throw SyncFailure.invalid }
    checkNewCommentPopup(owner, selection: selection, anchor: anchor)
    precondition(window.firstResponder === input && !owner.validateMenuItem(command))
    precondition(input.undoManager !== editor.undoManager)
    input.selectAll(nil)
    input.insertText("   ", replacementRange: here)
    precondition(!panel.composer.send.isEnabled)
    input.selectAll(nil)
    input.setMarkedText("값", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(input.hasMarkedText() && !owner.canApplyRemote([document.id]))
    let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                 windowNumber: window.windowNumber, context: nil, characters: "\r",
                                 charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
    input.keyDown(with: enter)
    guard !input.hasMarkedText(), input.string == "값", try log.threads().isEmpty else {
        throw WorkspaceIssue("조합 중인 댓글이 전송되었습니다.")
    }
    input.selectAll(nil)
    input.insertText("목요일에 검토할까요?", replacementRange: here)
    let font = input.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
    checkAppFont(font, size: 14, hangul: "NanumSquareNeo-bRg")
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    guard let thread = try log.threads().first, thread.anchor == anchor,
          thread.messages.map(\.body) == ["목요일에 검토할까요?"], ui.screen == .thread(thread.id),
          let original = try store.load(document.id).rows.first, original.content.first?.text == text else {
        throw WorkspaceIssue("아직 저장하지 않은 문장에 댓글을 달지 못했습니다.")
    }
    precondition(input.string.isEmpty && !panel.composer.send.isEnabled && editor.string == text)
    precondition(ui.isPopupOpen && !ui.isDocumentOpen)
    precondition(panel.back.superview === panel && panel.resolve.superview === panel)
    let tile = owner.paneView.tiles[owner.paneLayout.activePane!]!
    precondition(!tile.commentButton.isHidden && tile.commentButton.title == "1")
    precondition(window.firstResponder === editor && panel.composer.focusReply())
    (window.firstResponder as! CommentReplyButton).performClick(nil)
    precondition(window.firstResponder === input)
    input.insertText("아직 쓰는 답글", replacementRange: here)
    try owner.openDocument(other.id)
    precondition(ui.screen == .list && panel.isHidden && !ui.isPopupOpen && !ui.isDocumentOpen)
    guard let blank = ui.anchor, blank.emptyRow == true else { throw SyncFailure.invalid }
    ui.compose()
    precondition(ui.screen == .new(blank) && ui.isDocumentOpen && !ui.isPopupOpen && window.firstResponder === input)
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    panel.close.performClick(nil)
    try owner.openDocument(document.id)
    precondition(panel.isHidden)
    ui.open(thread.id, fromText: true)
    precondition(ui.isPopupOpen && ui.screen == .thread(thread.id) && input.string == "아직 쓰는 답글")
    // Direct activation skips the popup's outside-click monitor.
    tile.commentButton.performClick(nil)
    precondition(ui.isDocumentOpen && !ui.isPopupOpen && ui.screen == .list && tile.commentButton.isHidden)
    panel.close.performClick(nil)
    precondition(!tile.commentButton.isHidden)
    ui.open(thread.id, fromText: true)
    precondition(ui.isPopupOpen && input.string == "아직 쓰는 답글")
    window.makeFirstResponder(input)
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(ui.isPopupOpen && window.firstResponder is CommentReplyButton)
    panel.composer.escape()
    precondition(panel.isHidden && ui.screen == .list && !ui.isDocumentOpen)
    ui.open(thread.id, fromText: true)
    precondition(ui.isPopupOpen && input.string == "아직 쓰는 답글")
    window.makeFirstResponder(input)
    let caret = NSRange(location: 2, length: 0)
    input.setSelectedRange(caret)
    var updated = original
    updated.content = [.init(type: .text, text: "중요 · " + text)]
    let snapshot = try store.load(document.id)
    _ = try store.save(document.id, revision: snapshot.revision, rows: [updated])
    try owner.refreshRemote([document.id])
    precondition(owner.editor !== editor && input.string == "아직 쓰는 답글" && window.firstResponder === input)
    precondition(ui.isPopupOpen && ui.screen == .thread(thread.id) && input.selectedRange() == caret)
    input.selectAll(nil)
    input.insertText("네, 내일 확인합니다.", replacementRange: here)
    panel.composer.send.performClick(nil)
    guard try log.threads().first?.messages.last?.body == "네, 내일 확인합니다." else { throw SyncFailure.invalid }
    precondition(window.firstResponder !== input)
    window.makeFirstResponder(input)
    input.insertText("보존할 초안", replacementRange: here)
    ui.manage(.edit, messageID: thread.id, in: thread.id)
    precondition(ui.isPopupOpen && ui.screen == .edit(thread: thread.id, message: thread.id))
    precondition(panel.back.toolTip == "수정 취소")
    precondition(input.string == thread.messages.first?.body && !panel.composer.isHidden && panel.resolve.isHidden)
    input.selectAll(nil)
    input.insertText("금요일에 검토할까요?", replacementRange: here)
    panel.composer.confirm()
    guard let edited = try log.threads().first?.messages.first, edited.edited, edited.body == "금요일에 검토할까요?",
          ui.screen == .thread(thread.id), input.string == "보존할 초안" else { throw SyncFailure.invalid }
    ui.manage(.edit, messageID: thread.id, in: thread.id)
    input.insertText(" 취소할 내용", replacementRange: here)
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(ui.isPopupOpen && ui.screen == .thread(thread.id) && input.string == "보존할 초안")
    guard let saved = try log.threads().first, !saved.received,
          saved.messages.first == edited else { throw SyncFailure.invalid }
    panel.resolve.performClick(nil)
    guard ui.screen == .list, panel.isHidden, !ui.isPopupOpen, !ui.isDocumentOpen,
          try log.threads().first?.resolved == true else {
        throw WorkspaceIssue("해결한 대화의 팝업이 닫히지 않았습니다.")
    }
    checkDocumentButtons(in: tile, visibleCount: 0)
    owner.toggleComments(nil)
    precondition(ui.isDocumentOpen && ui.screen == .list && panel.composer.isHidden)
    panel.resolvedSection(count: 1).performClick(nil)
    precondition(panel.showsResolved)
    ui.open(thread.id)
    precondition(panel.composer.isHidden)
    toggleDiscussion(panel, resolved: true)
    precondition(!panel.composer.isHidden && ui.screen == .thread(thread.id))
    try owner.openDocument(other.id)
    precondition(!ui.isDocumentOpen && ui.screen == .list && panel.isHidden)
    try owner.openDocument(document.id)
    precondition(ui.isDocumentOpen && ui.screen == .thread(thread.id) && !panel.isHidden)
    precondition(panel.showsResolved && input.string == "보존할 초안")
    ui.open(thread.id, fromText: true)
    precondition(ui.isDocumentOpen && !ui.isPopupOpen && ui.screen == .thread(thread.id))
    precondition(panel.back.isHidden)
    ui.showList()
    precondition(ui.isDocumentOpen && ui.screen == .list)
    ui.open(thread.id, fromText: true)
    precondition(ui.isDocumentOpen && !ui.isPopupOpen && ui.screen == .thread(thread.id))
    precondition(panel.resolve.superview === panel && panel.back.superview === panel)
    precondition(input.string == "보존할 초안")
    owner.showPanel(.pins)
    precondition(owner.visiblePanel == .pins && ui.screen == .thread(thread.id) && !panel.isHidden && ui.hasDrafts)
    owner.showPanel(.comments)
    precondition(ui.screen == .thread(thread.id) && !panel.isHidden && owner.visiblePanel == .comments)
    ui.open(thread.id)
    precondition(input.string == "보존할 초안" && window.firstResponder !== input)
    precondition(panel.composer.superview === panel.inlineReply)
    precondition(panel.composer.focusReply())
    let button = window.firstResponder as! CommentReplyButton
    button.performClick(nil)
    precondition(window.firstResponder === input)
    input.setSelectedRange(caret)
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(window.firstResponder === button && ui.screen == .thread(thread.id))
    button.performClick(nil)
    precondition(input.selectedRange() == caret && input.string == "보존할 초안")
    toggleDiscussion(panel, resolved: false)
    precondition(ui.isDocumentOpen && ui.screen == .list && panel.composer.isHidden)
    ui.open(thread.id)
    toggleDiscussion(panel, resolved: true)
    window.setContentSize(NSSize(width: 630, height: 340))
    window.contentView?.layoutSubtreeIfNeeded()
    // Keep the document narrow even when the sidebar starts at its minimum width.
    let split = (window.contentViewController!.children[0] as! NSSplitViewController).splitView
    split.setPosition(390, ofDividerAt: 1)
    window.contentView?.layoutSubtreeIfNeeded()
    checkDocumentHost(owner)
    let field = panel.convert(panel.composer.bounds, from: panel.composer)
    precondition(field.maxY <= panel.bounds.height && field.minY > 34)
    precondition(owner.editor?.isHiddenOrHasHiddenAncestor == true)
    ui.reveal(anchor)
    precondition(!ui.isDocumentOpen && panel.isHidden && ui.hasDrafts)
    checkDocumentButtons(in: tile, visibleCount: 1)
    precondition(owner.editor?.isHiddenOrHasHiddenAncestor == false && window.firstResponder === owner.editor)
    guard let restored = try log.threads().first, !restored.resolved,
          try store.load(document.id).revision == snapshot.revision + 1 else { throw SyncFailure.invalid }
    try checkLiveQuote(owner, thread: thread.id, anchor: anchor)
    try checkMentionInput(panel.composer)
    checkMentionHistory(panel.composer)
    try checkSentMentionSelection(panel.composer)
    try checkCommentAgentSelection(panel.composer)
    checkMemberSelection(panel.composer)
    print("댓글 팝업·패널 전환, 미저장 본문, 한글 조합, 초안과 원격 갱신, 답글, 수정·취소, 해결·재개, 멘션 선택 통과")
}

@MainActor
private func toggleDiscussion(_ panel: CommentPanel, resolved: Bool) {
    func find(_ view: NSView) -> CommentResolveButton? {
        if let button = view as? CommentResolveButton { return button }
        for child in view.subviews {
            if let button = find(child) { return button }
        }
        return nil
    }
    guard let row = panel.selectedRow, let button = find(row) else { preconditionFailure() }
    precondition(button.reopens == resolved && panel.resolve.isHidden)
    button.performClick(nil)
}

@MainActor
private func checkDocumentHost(_ owner: WorkspaceWindow) {
    let comments = owner.commentUI.panel
    let tile = owner.paneView.tiles[owner.paneLayout.activePane!]!
    precondition(comments.superview === tile.commentHost && !comments.close.isHidden)
    precondition(comments.frame == tile.commentHost.bounds && comments.frame.width >= 180)
    precondition(!tile.commentHost.isHidden && tile.commentButton.isHidden)
    precondition(owner.detail.body.frame == owner.detail.bounds)
}

@MainActor
private func checkNewCommentPopup(_ owner: WorkspaceWindow, selection: NSRange, anchor: CommentAnchor) {
    let ui = owner.commentUI
    let panel = ui.panel
    let input = panel.composer.input
    let body = owner.detail.body
    let width = body.frame.width
    let menu = NSMenuItem(title: "", action: #selector(owner.toggleComments(_:)), keyEquivalent: "")
    precondition(owner.validateMenuItem(menu))
    let openTitle = menu.title

    owner.addComment(nil)
    owner.window?.contentView?.layoutSubtreeIfNeeded()
    precondition(ui.isPopupOpen && !ui.isDocumentOpen && ui.screen == .new(anchor))
    precondition(!panel.isHidden && ui.shortcut.isHidden && panel.frame.intersects(body.frame))
    precondition(body.frame.width == width && owner.validateMenuItem(menu) && menu.title == openTitle)
    precondition(panel.preferredPopupHeight == 44 && panel.close.isHidden && panel.expand.isHidden)
    input.insertText("처음 쓰는 초안", replacementRange: NSRange(location: NSNotFound, length: 0))
    let savedRange = NSRange(location: 2, length: 1)
    input.setSelectedRange(savedRange)
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(panel.isHidden && ui.screen == .list && owner.window?.firstResponder === owner.editor)
    precondition(owner.editor?.selectedRange() == selection)
    let tile = owner.paneView.tiles[owner.paneLayout.activePane!]!
    checkDocumentButtons(in: tile, visibleCount: 0)
    owner.addComment(nil)
    precondition(ui.isPopupOpen && input.string == "처음 쓰는 초안" && input.selectedRange() == savedRange)

    owner.rail.comments.performClick(nil)
    owner.window?.contentView?.layoutSubtreeIfNeeded()
    precondition(!ui.isDocumentOpen && ui.isPopupOpen && owner.isPanelVisible(.comments))
    precondition(input.string == "처음 쓰는 초안" && ui.screen == .new(anchor))
    owner.toggleComments(nil)
    owner.window?.contentView?.layoutSubtreeIfNeeded()
    precondition(body.frame.width == width && owner.validateMenuItem(menu) && menu.title != openTitle)
    checkDocumentHost(owner)
    owner.editor?.setSelectedRange(selection)
    owner.addComment(nil)
    precondition(ui.isDocumentOpen && !ui.isPopupOpen && ui.screen == .new(anchor))
    precondition(input.string == "처음 쓰는 초안")
    owner.toggleComments(nil)
    owner.window?.contentView?.layoutSubtreeIfNeeded()
    precondition(panel.isHidden && ui.screen == .list && body.frame.width == width)
    owner.editor?.setSelectedRange(selection)
    owner.addComment(nil)
    precondition(ui.isPopupOpen && input.string == "처음 쓰는 초안")

    let selectedWords = NSRange(location: 3, length: 2)
    input.setSelectedRange(selectedWords)
    precondition(panel.expand.isHidden && panel.close.isHidden && owner.window?.firstResponder === input)
    owner.toggleComments(nil)
    owner.window?.contentView?.layoutSubtreeIfNeeded()
    precondition(ui.isDocumentOpen && !ui.isPopupOpen && ui.screen == .new(anchor))
    precondition(panel.expand.isHidden)
    checkDocumentHost(owner)
    precondition(input.string == "처음 쓰는 초안" && input.selectedRange() == selectedWords)
    precondition(owner.window?.firstResponder === input)
    checkMovedCommentDraft(owner)
    panel.close.performClick(nil)
    precondition(panel.isHidden && ui.screen == .list && !ui.isDocumentOpen)
    owner.editor?.setSelectedRange(selection)
    owner.addComment(nil)
    precondition(ui.isPopupOpen && panel.expand.isHidden && ui.screen == .new(anchor))
    precondition(input.string == "처음 쓰는 초안" && owner.window?.firstResponder === input)
}

@MainActor
private func checkMentionInput(_ composer: CommentComposer) throws {
    let me = CommentMember(userID: UUID().uuidString, email: "me@example.invalid")
    let a = CommentMember(userID: UUID().uuidString, email: "jane@example.invalid")
    let b = CommentMember(userID: UUID().uuidString, email: "min@example.invalid")
    let c = CommentMember(userID: UUID().uuidString, email: "min@other.invalid")
    let everyone = [me, a, b, c]
    composer.restore(CommentDraft(), reply: false)
    composer.setMembers(everyone, userID: me.userID, local: false)
    let here = NSRange(location: NSNotFound, length: 0)
    let input = composer.input
    input.insertText("받는 사람 abc@example.invalid ", replacementRange: here)
    precondition(!composer.hasSuggestions && composer.draft.mentions.isEmpty)
    input.insertText("@ja", replacementRange: here)
    precondition(composer.hasSuggestions && !composer.send.isEnabled)
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(input.string.hasSuffix("@jane ") && composer.draft.mentions == [a.userID])
    precondition(composer.send.isEnabled)
    input.insertText("@min", replacementRange: here)
    composer.step(1)
    composer.setMembers(everyone, userID: me.userID, local: false)
    composer.pick()
    precondition(input.string.hasSuffix("@min@other.invalid ") && composer.draft.mentions == [a.userID, c.userID])
    input.insertText("도와주세요 @", replacementRange: here)
    composer.escape()
    precondition(!composer.hasSuggestions)
    input.selectAll(nil)
    input.insertText("@janet @min", replacementRange: here)
    precondition(composer.draft.mentions.isEmpty)
    input.insertText("x", replacementRange: here)
    precondition(!composer.hasSuggestions && !composer.send.isEnabled)
    composer.escape()
    precondition(composer.send.isEnabled && composer.draft.mentions.isEmpty)

    // The same name can appear both as plain text and as a selected recipient.
    input.selectAll(nil)
    input.insertText("@jane", replacementRange: here)
    composer.escape()
    precondition(composer.draft.mentions.isEmpty)
    input.insertText(" @ja", replacementRange: here)
    composer.pick()
    let mixed = composer.draft
    precondition(mixed.body == "@jane @jane " && mixed.mentions == [a.userID])
    composer.restore(mixed, reply: true)
    input.insertText("", replacementRange: NSRange(location: 6, length: 6))
    precondition(input.string == "@jane " && composer.draft.mentions.isEmpty)
    input.undoManager?.undo()
    precondition(input.string == mixed.body && composer.draft.mentions == [a.userID])
    input.undoManager?.redo()
    precondition(input.string == "@jane " && composer.draft.mentions.isEmpty)

    composer.restore(CommentDraft(), reply: true)
    input.insertText("@ja", replacementRange: here)
    composer.pick()
    input.insertText("@jane", replacementRange: here)
    composer.escape()
    let leading = composer.draft
    let first = NSRange(location: 0, length: 5)
    precondition(leading.mentions == [a.userID] && leading.marks.map(\.range) == [first])
    composer.restore(leading, reply: true)
    precondition(composer.draft.marks.map(\.range) == [first])
    input.insertText("", replacementRange: NSRange(location: 0, length: 6))
    precondition(input.string == "@jane" && composer.draft.mentions.isEmpty)
    input.undoManager?.undo()
    precondition(input.string == leading.body && composer.draft.marks.map(\.range) == [first])
    input.undoManager?.redo()
    precondition(input.string == "@jane" && composer.draft.mentions.isEmpty)
}
