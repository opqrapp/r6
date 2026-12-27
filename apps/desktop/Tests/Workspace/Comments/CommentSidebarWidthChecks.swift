import AppKit

@MainActor
private final class CommentFilterSelection: NSObject {
    var selected: CommentFilter?

    @objc func choose(_ control: NSSegmentedControl) {
        selected = CommentFilter(rawValue: control.selectedSegment)
    }
}

@MainActor
func checkCommentSidebarWidth() {
    let panel = CommentPanel()
    panel.isHidden = false
    let selection = CommentFilterSelection()
    panel.filters.target = selection
    panel.filters.action = #selector(CommentFilterSelection.choose(_:))
    let menu = panel.filterPicker.picker
    func resize(_ width: CGFloat) {
        panel.setFrameSize(NSSize(width: width, height: 278))
        panel.layoutSubtreeIfNeeded()
    }

    panel.show("댓글", filter: .inbox, unread: 12, resolved: nil, canEdit: true, error: nil, content: [])
    resize(180)
    precondition(panel.filters.isHidden && !menu.isHiddenOrHasHiddenAncestor)
    precondition(menu.titleOfSelectedItem == "받은 댓글 12" && menu.fittingSize.width <= menu.frame.width)
    menu.selectItem(at: CommentFilter.resolved.rawValue)
    menu.sendAction(menu.action, to: menu.target)
    precondition(selection.selected == .resolved)
    resize(268)
    precondition(menu.isHidden && !panel.filters.isHiddenOrHasHiddenAncestor)
    precondition(panel.filters.selectedSegment == CommentFilter.resolved.rawValue)
    panel.show("댓글", filter: .inbox, unread: 0, resolved: nil, canEdit: true, error: nil, content: [])
    resize(180)
    precondition(menu.titleOfSelectedItem == "받은 댓글")

    panel.show("해결된 댓글", filter: nil, unread: 0, resolved: true, canEdit: true, error: nil, content: [])
    precondition(panel.filterPicker.isHidden && panel.resolve.imagePosition == .imageOnly)
    precondition(panel.resolve.toolTip == "댓글 다시 열기" && panel.composer.isHidden)
    for width: CGFloat in [180, 240, 250, 268, 400] {
        resize(width)
        guard let title = panel.subviews.compactMap({ $0 as? NSTextField }).first(where: {
            $0.stringValue == "해결된 댓글"
        }) else { preconditionFailure("대화 제목을 찾지 못했습니다.") }
        precondition(title.frame.width >= title.fittingSize.width)
        precondition(!title.isHidden && panel.close.isHidden && panel.bounds.contains(panel.resolve.frame))
        precondition(title.frame.maxX <= panel.resolve.frame.minX)
    }
    precondition(panel.resolve.imagePosition == .imageLeading)

    let member = CommentMember(userID: UUID().uuidString, email: "helper", agentRevision: "1")
    let mention = CommentMention(member: member, token: "@helper")
    let draft = CommentDraft(body: "@helper ", recipients: [mention])
    let composer = panel.composer
    composer.restore(draft, reply: true)
    let rows = CommentRows(userID: member.userID, members: [member])
    let replies = (0..<6).map { rows.note("답글 \($0)", "이번 주 목요일 오전은 어떠세요? 금요일도 가능합니다.") }
    panel.show("댓글", filter: nil, unread: 0, resolved: false, canEdit: true, error: nil, content: replies,
               scrollToEnd: true)
    precondition(panel.atEnd)
    resize(180)
    precondition(panel.atEnd, "사이드바를 좁혀 줄 수가 늘면 마지막 답글이 계속 보여야 합니다.")
    guard let hint = composer.subviews.compactMap({ $0 as? NSTextField }).first(where: {
        $0.stringValue == "⇧Return 줄바꿈"
    }) else { preconditionFailure("에이전트 멘션 후 기본 입력 안내가 바뀌었습니다.") }
    precondition(composer.hintRowHeight(for: composer.bounds.width) == 0)
    composer.restore(draft, reply: true, editing: true)
    panel.layoutSubtreeIfNeeded()
    precondition(hint.stringValue == "AI 호출은 새 답글에서만 가능합니다")
    precondition(hint.frame.height >= 28 && hint.frame.maxY <= composer.send.frame.minY)
    precondition(panel.bounds.contains(composer.frame) && composer.bounds.contains(composer.send.frame))
    resize(400)
    precondition(composer.input.string == "@helper " && hint.frame.maxX <= composer.send.frame.minX)

    let peer = CommentMember(userID: UUID().uuidString, email: "other@example.invalid")
    composer.setMembers([member, peer], userID: "local", local: false)
    composer.input.insertText("@", replacementRange: NSRange(location: NSNotFound, length: 0))
    panel.show("댓글", filter: nil, unread: 0, resolved: false, canEdit: true, error: "전송 실패", content: replies)
    panel.setFrameSize(NSSize(width: 180, height: 216))
    panel.layoutSubtreeIfNeeded()
    let field = composer.input.enclosingScrollView!.frame
    precondition(composer.hasSuggestions && field.height >= 24)
    let choices = composer.mentionChoices
    precondition(!choices.isEmpty && choices.allSatisfy { $0.frame.height > 0 && $0.frame.maxY <= field.minY })
    precondition(composer.bounds.contains(composer.send.frame))
}

@MainActor
func checkMovedCommentDraft(_ owner: WorkspaceWindow) {
    let key = SidebarLayoutModel.defaultsKey
    let saved = UserDefaults.standard.object(forKey: key)
    defer { UserDefaults.standard.set(saved, forKey: key) }
    let panel = owner.commentUI.panel
    let input = panel.composer.input
    let screen = owner.commentUI.screen
    let draft = input.string
    let selection = input.selectedRange()
    let layout = owner.paneLayout
    for side in [SidebarSide.left, .right] {
        owner.movePanel(.comments, to: .full(side))
        owner.window?.contentView?.layoutSubtreeIfNeeded()
        precondition(owner.sidebarLayout.side(of: .comments) == side && panel.superview === owner.panelHost(.comments))
        precondition(!panel.isHidden && owner.commentUI.screen == screen && owner.paneLayout == layout)
        precondition(input.string == draft)
        precondition(input.selectedRange() == selection)
        precondition(owner.window?.firstResponder === input)
    }
}
