import AppKit

@MainActor
func checkSeededComments(seed: UInt64) throws {
    var random = EditRandom(state: seed)
    let panel = CommentPanel()
    let window = NSWindow(contentRect: panel.frame, styleMask: .titled, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.contentView = panel
    panel.isHidden = false
    let composer = panel.composer
    let drafts = CommentDrafts(composer: composer)
    let other = CommentComposer()
    let destination = CommentDrafts(composer: other)
    let me = UUID().uuidString
    let members = [CommentMember(userID: UUID().uuidString, email: "min@a.example.invalid"),
                   CommentMember(userID: UUID().uuidString, email: "min@b.example.invalid"),
                   CommentMember(userID: UUID().uuidString, email: "검토 봇", agentRevision: UUID().uuidString)]
    let here = NSRange(location: NSNotFound, length: 0)
    let workspace = UUID().uuidString
    try checkSeededInbox(seed: seed)
    try checkAgentSuggestionRefresh(composer, seed: seed)
    for trial in 1...48 {
        let document = UUID().uuidString
        let thread = UUID().uuidString
        let edit = random.pick([true, false])
        let screen = edit ? CommentScreen.edit(thread: thread, message: thread) : .thread(thread)
        let prefix = random.pick(["  안건 ", "📚 ", "e\u{301} ", "한\n"])
        let index = random.pick([0, 1, 2])
        let person = members[index]
        let context = "시드 \(seed) 댓글 \(trial)"
        drafts.visit(workspace: workspace, document: document)
        drafts.show(screen, initial: CommentDraft(body: prefix))
        let size = random.pick([NSSize(width: 260, height: 88), NSSize(width: 268, height: 118),
                                NSSize(width: 334, height: 142), NSSize(width: 180, height: 216),
                                NSSize(width: 249, height: 285), NSSize(width: 400, height: 540)])
        let warning: String? = random.pick([nil, "전송 실패"])
        panel.show("댓글", resolved: false, canEdit: true, error: warning, content: [], editing: edit)
        window.makeFirstResponder(composer.input)
        composer.setMembers(members, userID: me, local: false)
        composer.input.insertText("@", replacementRange: here)
        for _ in 0..<index { composer.step(1) }
        panel.setFrameSize(size)
        panel.layoutSubtreeIfNeeded()
        let input = composer.input.enclosingScrollView!
        let visible = composer.input.visibleRect.height
        let font = composer.input.font ?? .r6Font(ofSize: 14)
        let line = ceil(NSLayoutManager().defaultLineHeight(for: font))
        guard visible >= line, panel.bounds.contains(composer.frame),
              composer.bounds.contains(input.frame), panel.retry.isHidden || !panel.retry.frame.intersects(composer.frame),
              composer.mentionChoices.contains(where: { $0.tag == index && $0.frame.maxY <= input.frame.minY }) else {
            throw WorkspaceIssue("\(context) 댓글창 \(size) 멘션 후보나 입력란이 가려졌습니다 (가시 높이 \(visible), 한 줄 \(line)).")
        }
        composer.setMembers(members.reversed(), userID: me, local: false)
        composer.confirm()
        let draft = composer.draft
        let token = person.isAgent ? "@검토-봇" : "@" + person.email
        guard draft.body.utf8.elementsEqual((prefix + token + " ").utf8), draft.mentions == [person.userID],
              draft.marks.map(\.range) == [NSRange(location: prefix.utf16.count, length: token.utf16.count)] else {
            throw WorkspaceIssue("\(context) 목록 갱신 뒤 멘션 대상이나 위치가 바뀌었습니다.")
        }
        func showsWarning() -> Bool {
            composer.subviews.contains { ($0 as? NSTextField)?.stringValue == "AI 호출은 새 답글에서만 가능합니다" }
        }
        guard showsWarning() == (edit && person.isAgent) else {
            throw WorkspaceIssue("\(context) 에이전트 선택 직후 수정 안내가 잘못됐습니다.")
        }
        composer.input.undoManager?.undo()
        guard composer.draft.mentions.isEmpty, !showsWarning() else {
            throw WorkspaceIssue("\(context) 실행 취소 후 멘션이나 안내가 남았습니다.")
        }
        composer.input.undoManager?.redo()
        guard composer.send.isEnabled, showsWarning() == (edit && person.isAgent) else {
            throw WorkspaceIssue("\(context) 다시 실행 후 전송 버튼이나 멘션 안내가 잘못됐습니다.")
        }
        drafts.visit(workspace: workspace, document: UUID().uuidString)
        destination.visit(workspace: workspace, document: document)
        destination.show(screen)
        guard drafts.transfer(to: destination, document: (workspace, document)), !drafts.hasUnsubmittedChanges,
              other.draft.body.utf8.elementsEqual(draft.body.utf8), other.draft.mentions == draft.mentions,
              other.draft.submittedRanges == draft.submittedRanges,
              try other.draft.selectedAgents() == draft.selectedAgents() else {
            throw WorkspaceIssue("\(context) 창 사이 문서 이동 후 멘션 초안이 바뀌었습니다.")
        }
        destination.show(.list, discardCurrent: true)
    }
    composer.restore(CommentDraft(), reply: true)
    composer.input.insertText("검토 요청", replacementRange: here)
    composer.input.undoManager?.undo()
    guard composer.input.string.isEmpty, !composer.send.isEnabled else {
        throw WorkspaceIssue("\(seed) 실행 취소로 빈 답글이 됐는데 전송 버튼이 켜져 있습니다.")
    }
    print("시드 \(seed) 댓글 수정·답글·멘션·초안 이동 48회 통과")
}
