import AppKit

@MainActor
func checkDocumentCommentPanes() throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory, create: true)
    defer { clearNavigationHistory(store) }
    let comments = WorkspaceComments()
    comments.open(store)
    func document(_ name: String) throws -> (String, CommentAnchor) {
        let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: name)])
        let entry = try store.create(.document, name: name, parent: nil, rows: [row])
        let segment = CommentSegment(rowID: row.id, start: 0, quote: name, prefix: "", suffix: "")
        return (entry.id, CommentAnchor(segments: [segment]))
    }
    let (plan, planAnchor) = try document("계획")
    let (notes, notesAnchor) = try document("회의록")
    let (reference, _) = try document("참고")
    let schedule = try comments.add(documentID: plan, anchor: planAnchor, body: "일정 검토")
    try comments.reply(to: schedule, body: "일정 확인했습니다")
    let done = try comments.add(documentID: plan, anchor: planAnchor, body: "이미 해결한 일")
    try comments.resolve(done, resolved: true)
    let attendees = try comments.add(documentID: notes, anchor: notesAnchor, body: "참석자 확인")
    let topic = try comments.add(documentID: notes, anchor: notesAnchor, body: "논의 사항")

    let owner = WorkspaceWindow(store: store)
    let window = owner.window!
    defer { window.close() }
    window.setContentSize(NSSize(width: 1_140, height: 680))
    try owner.start()
    try owner.openDocument(plan)
    let root = window.contentView!
    root.layoutSubtreeIfNeeded()
    let ui = owner.commentUI
    let firstTab = owner.paneLayout.activeTab!.id
    let leftID = owner.paneLayout.activePane!
    let left = owner.paneView.tiles[leftID]!
    precondition(!left.commentButton.isHidden && left.commentButton.title == "1",
                 "답글과 해결된 대화는 진행 중인 대화 수에서 제외합니다.")
    left.commentButton.performClick(nil)
    precondition(ui.isDocumentOpen && ui.screen == .list && left.commentButton.isHidden)
    ui.open(schedule)
    let input = ui.panel.composer.input
    input.insertText("첫 문서 답글 초안", replacementRange: NSRange(location: NSNotFound, length: 0))
    try owner.openPaneTab(notes)
    let secondTab = owner.paneLayout.activeTab!.id
    precondition(owner.paneLayout.activePane == leftID && !left.isHidden)
    precondition(!ui.isDocumentOpen && !left.commentButton.isHidden && left.commentButton.title == "2")
    left.commentButton.performClick(nil)
    ui.open(attendees)
    precondition(ui.screen == .thread(attendees) && input.string.isEmpty)
    let list = ui.panel.selectedRow!.enclosingScrollView!.documentView as! NSStackView
    precondition(list.arrangedSubviews.contains { $0.identifier?.rawValue == "comment-" + topic })
    precondition(list.arrangedSubviews.contains { $0 === ui.panel.inlineReply })
    owner.performPaneAction(.selectTab(firstTab))
    precondition(ui.panel.superview === left.commentHost && ui.screen == .thread(schedule))
    precondition(input.string == "첫 문서 답글 초안")

    // The open conversation follows its document tab into the new pane.
    try owner.openInPane(notes, at: leftID, direction: .right)
    let right = owner.paneView.tiles[owner.paneLayout.activePane!]!
    root.layoutSubtreeIfNeeded()
    precondition(right !== left && owner.paneLayout.activeTab?.id == secondTab)
    precondition(ui.isDocumentOpen && !left.commentHost.isHidden && ui.panel.superview === right.commentHost)
    precondition(ui.screen == .thread(attendees))
    let preview = inactiveCommentList(in: left)
    let rows = preview.subviews.compactMap { $0 as? NSScrollView }.first!.documentView as! NSStackView
    let buttons = rows.arrangedSubviews.compactMap { $0 as? NSButton }
    let ids = rows.arrangedSubviews.compactMap { $0.identifier?.rawValue }
    precondition(!ids.contains("comment-" + attendees) && !ids.contains("comment-" + done))
    guard let reply = buttons.first(where: { $0.identifier?.rawValue == "reply-" + schedule }) else {
        preconditionFailure("비활성 패널에서 이 문서의 대화를 찾을 수 없습니다.")
    }
    preview.resolvedSection(count: 1).performClick(nil)
    precondition(preview.showsResolved)
    guard let refreshed = rows.arrangedSubviews.compactMap({ $0 as? NSButton }).first(where: {
        $0.identifier == reply.identifier
    }) else { preconditionFailure("해결된 댓글을 펼치면 진행 중인 대화도 남아야 합니다.") }
    refreshed.performClick(nil)
    precondition(ui.panel.showsResolved)
    precondition(owner.paneLayout.activePane == leftID && ui.screen == .thread(schedule))
    precondition(input.string == "첫 문서 답글 초안" && window.firstResponder === input)
    inactiveCommentList(in: right).close.performClick(nil)
    precondition(right.commentHost.isHidden && !left.commentHost.isHidden)
    precondition(!right.commentButton.isHidden && left.commentButton.isHidden)
    precondition(window.firstResponder === input && ui.panel.superview === left.commentHost)
    owner.performPaneAction(.selectTab(secondTab))
    precondition(!ui.isDocumentOpen && right.commentHost.isHidden && right.commentButton.title == "2")
    owner.performPaneAction(.selectTab(firstTab))
    precondition(ui.screen == .thread(schedule) && right.commentHost.isHidden && ui.panel.showsResolved)
    try checkShortCommentPane(owner, leftID, below: reference)
}

@MainActor
private func inactiveCommentList(in tile: PaneTile) -> CommentPanel {
    let visible = tile.commentHost.subviews.compactMap { $0 as? CommentPanel }.filter { !$0.isHiddenOrHasHiddenAncestor }
    precondition(visible.count == 1 && visible[0].composer.isHidden)
    precondition(!visible[0].close.isHidden && visible[0].frame == tile.commentHost.bounds)
    return visible[0]
}

@MainActor
private func checkShortCommentPane(_ owner: WorkspaceWindow, _ id: UUID, below document: String) throws {
    let window = owner.window!
    let tile = owner.paneView.tiles[id]!
    let editor = owner.paneScroll(owner.paneLayout.group(id)!.active)!
    try owner.openInPane(document, at: id, direction: .down)
    precondition(owner.paneLayout.groups.count == 3 && owner.currentID == document)
    let empty = owner.paneView.tiles[owner.paneLayout.activePane!]!
    precondition(empty.commentButton.isHidden && !empty.star.isHiddenOrHasHiddenAncestor)
    if owner.anySidebarVisible { owner.toggleNavigation(nil) }
    owner.performPaneAction(.activate(id))
    window.setContentSize(NSSize(width: 780, height: 400))
    window.contentView?.layoutSubtreeIfNeeded()
    let panel = owner.commentUI.panel
    let replies = panel.subviews.compactMap { $0 as? NSScrollView }.first!
    precondition(!panel.isHiddenOrHasHiddenAncestor && tile.commentHost.frame.height < 180)
    let detail = "패널 높이 \(panel.bounds.height), 대화 높이 \(replies.frame.height), " +
        "입력 가시 높이 \(panel.composer.input.visibleRect.height), 입력 전체 높이 \(panel.composer.frame.height)"
    precondition(replies.frame.height >= 20 && panel.composer.input.visibleRect.height >= 20, detail)
    precondition(editor.isHidden && tile.header.isHidden && panel.frame == tile.commentHost.bounds)
    let chrome = 400 - owner.paneView.paneBounds.height
    window.setContentSize(NSSize(width: 780, height: chrome + owner.paneLayout.tree!.minimumSize.height))
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(tile.frame.height == PaneLayout.minimumSize.height)
    precondition(replies.frame.height >= 20 && replies.frame.maxY <= panel.composer.frame.minY)
    precondition(panel.composer.input.visibleRect.height >= 20 && panel.bounds.contains(panel.composer.frame))
    panel.close.performClick(nil)
    precondition(!editor.isHidden && !tile.header.isHidden && tile.commentHost.isHidden)
    precondition(!tile.commentButton.isHidden && tile.commentButton.title == "1")
}
