import AppKit

@MainActor
func checkCommentSidebarWidth() {
    let panel = CommentPanel()
    panel.isHidden = false
    func resize(_ width: CGFloat) {
        panel.setFrameSize(NSSize(width: width, height: 278))
        panel.layoutSubtreeIfNeeded()
    }

    panel.show("문서 댓글", listing: true, resolved: nil, canEdit: true, error: nil, content: [])
    resize(180)
    precondition(panel.back.isHidden && !panel.close.isHidden && panel.composer.isHidden)
    let section = panel.resolvedSection(count: 12)
    precondition(!panel.showsResolved)
    section.performClick(nil)
    precondition(panel.showsResolved)
    section.performClick(nil)
    precondition(!panel.showsResolved)

    panel.show("해결된 댓글", resolved: true, canEdit: true, error: nil, content: [])
    precondition(panel.resolve.imagePosition == .imageOnly)
    precondition(panel.resolve.toolTip == "토의 다시 열기" && panel.composer.isHidden)
    for width: CGFloat in [180, 240, 250, 268, 400] {
        resize(width)
        guard let title = panel.subviews.compactMap({ $0 as? NSTextField }).first(where: {
            $0.stringValue == "해결된 댓글"
        }) else { preconditionFailure("대화 제목을 찾지 못했습니다.") }
        precondition(title.frame.width >= min(65, title.fittingSize.width))
        precondition(!title.isHidden && !panel.close.isHidden && panel.bounds.contains(panel.resolve.frame))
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
    panel.show("댓글", resolved: false, canEdit: true, error: nil, content: replies,
               scrollToEnd: true)
    precondition(panel.atEnd)
    resize(180)
    precondition(panel.atEnd, "사이드바를 좁혀 줄 수가 늘면 마지막 답글이 계속 보여야 합니다.")
    guard let hint = composer.subviews.compactMap({ $0 as? NSTextField }).first(where: {
        $0.stringValue == "AI 변경 제안은 확인 후 적용"
    }) else { preconditionFailure("에이전트 멘션 후 제안 확인 안내가 없습니다.") }
    precondition(composer.hintRowHeight(for: composer.bounds.width) > 0)
    composer.restore(draft, reply: true, editing: true)
    panel.layoutSubtreeIfNeeded()
    precondition(hint.stringValue == "AI 호출은 새 답글에서만 가능합니다")
    precondition(hint.frame.height >= 28 && hint.frame.maxY <= composer.send.frame.minY)
    precondition(panel.bounds.contains(composer.frame) && composer.bounds.contains(composer.send.frame))
    resize(400)
    precondition(composer.input.string == "@helper " && hint.frame.maxX <= composer.send.frame.minX)
    checkProposalScroll(panel, rows: rows, replies: replies)

    let peer = CommentMember(userID: UUID().uuidString, email: "other@example.invalid")
    composer.setMembers([member, peer], userID: "local", local: false)
    composer.input.insertText("@", replacementRange: NSRange(location: NSNotFound, length: 0))
    panel.show("댓글", resolved: false, canEdit: true, error: "전송 실패", content: replies)
    panel.setFrameSize(NSSize(width: 180, height: 216))
    panel.layoutSubtreeIfNeeded()
    let field = composer.input.enclosingScrollView!.frame
    precondition(composer.hasSuggestions && field.height >= 24)
    let choices = composer.mentionChoices
    precondition(!choices.isEmpty && choices.allSatisfy { $0.frame.height > 0 && $0.frame.maxY <= field.minY })
    precondition(composer.bounds.contains(composer.send.frame))
}

@MainActor
private func checkProposalScroll(_ panel: CommentPanel, rows: CommentRows, replies: [NSView]) {
    func show(_ id: String, follow: Bool) -> NSView {
        let proposal = CommentAgentProposal(id: id, messageID: UUID().uuidString, agentID: rows.userID,
                                            name: "helper", preview: String(repeating: "계획 추가\n", count: 40),
                                            destructive: false, base: UUID().uuidString)
        let review = rows.proposal(proposal, controls: WorkspaceButton(), issue: nil)
        panel.show("댓글", resolved: false, canEdit: true, error: nil, content: replies + [review],
                   scrollToEnd: follow)
        return review
    }
    let id = UUID().uuidString
    let review = show(id, follow: true)
    guard let list = review.enclosingScrollView?.documentView else { preconditionFailure() }
    let top = list.convert(review.bounds, from: review).minY
    precondition(!panel.atEnd && abs(panel.readingPosition - top) <= 16, "새 제안의 제목을 건너뛰었습니다.")
    panel.restorePosition(.greatestFiniteMagnitude)
    _ = show(id, follow: panel.atEnd)
    precondition(panel.atEnd, "같은 제안의 상태 갱신으로 제목까지 되돌아갔습니다.")
    panel.restorePosition(10)
    _ = show(UUID().uuidString, follow: panel.atEnd)
    precondition(abs(panel.readingPosition - 10) < 1, "제안 도착으로 이전 댓글을 읽던 위치가 바뀌었습니다.")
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
    owner.showPanel(.comments)
    for side in [SidebarSide.left, .right] {
        owner.movePanel(.comments, to: .full(side))
        owner.window?.contentView?.layoutSubtreeIfNeeded()
        precondition(owner.sidebarLayout.side(of: .comments) == side && owner.commentUI.inbox.superview === owner.panelHost(.comments))
        precondition(panel.superview === owner.paneView.tiles[layout.activePane!]!.commentHost)
        precondition(!panel.isHidden && owner.commentUI.screen == screen && owner.paneLayout == layout)
        precondition(input.string == draft)
        precondition(input.selectedRange() == selection)
        precondition(owner.window?.firstResponder === input)
    }
}
