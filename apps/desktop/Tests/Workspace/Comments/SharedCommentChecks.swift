import AppKit

@MainActor
func checkViewerComments(_ host: WorkspaceWindow, _ client: WorkspaceWindow,
                         document: String, row: String) async throws -> String {
    let from = host.syncUI.comments
    let to = client.syncUI.comments
    try await eventuallyShared("문서별 멘션 대상") {
        from.members.contains(where: { $0.userID == to.userID }) && !to.canPost
    }
    let anchor = CommentAnchor(segments: [
        CommentSegment(rowID: row, start: 0, quote: "회의", prefix: "", suffix: " 안건"),
    ])
    let id = try from.add(documentID: document, anchor: anchor, body: "검토 부탁합니다.", mentions: [to.userID])
    try await eventuallyShared("열람자의 선택 댓글 수신") {
        try to.threads(threadID: id).first?.unread == true && from.threads(threadID: id).first?.delivery == .sent
    }
    try to.markRead(id)
    do {
        try to.reply(to: id, body: "전송되면 안 되는 답글")
        throw WorkspaceIssue("보기 전용 문서에 답글이 저장됐습니다.")
    } catch AccountError.rejected(403) {}
    guard let thread = try to.threads(threadID: id).first, thread.messages.count == 1, !thread.unread,
          thread.anchor.quote == "회의" else { throw SyncFailure.invalid }
    return id
}

@MainActor
func checkSharedComments(owner: WorkspaceLibrary, invitee: WorkspaceLibrary) async throws {
    let api = owner.api
    let other = invitee.api
    let workspace = try await owner.create(name: "디자인 검토", organizationID: owner.profile.personalOrganizationID)
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "제안 내용")])
    let doc = try workspace.store.create(.document, name: "제안", parent: nil, rows: [row])
    let elsewhere = try workspace.store.create(.document, name: "다른 문서", parent: nil)
    let sender = try SyncEndpoint(api: api, binding: workspace.binding)
    try await WorkspaceSync(store: workspace.store, endpoint: sender).synchronize()
    let scope = ShareScope(workspace: workspace.binding.workspace, document: nil)
    let roster = try await api.share(scope, with: invitee.profile.email, as: .editor)
    guard let guest = roster.first(where: { $0.userID == other.userID }), guest.role == .editor else {
        throw SyncFailure.invalid
    }
    let first = try collaborationWindow(workspace, library: owner, document: doc.id)
    defer { first.close() }
    let from = first.syncUI.comments
    try await awaitComment { from.members.contains(where: { $0.userID == other.userID }) }
    try await invitee.refresh()
    guard let choice = invitee.choices.first(where: { $0.id == scope.workspace }),
          choice.copy == nil else { throw SyncFailure.invalid }
    let shared = try await invitee.openChoice(choice)
    let receiver = try SyncEndpoint(api: other, binding: shared.binding)
    let second = try collaborationWindow(shared, library: invitee, document: elsewhere.id)
    defer { second.close() }
    let to = second.syncUI.comments
    guard shared.store.id != workspace.store.id, try shared.store.load(doc.id).rows == [row] else {
        throw WorkspaceIssue("초대받은 사용자가 같은 문서를 볼 수 없습니다.")
    }

    let here = NSRange(location: NSNotFound, length: 0)
    try await checkBriefViewerRole(second, owner: api, scope: scope, guest: guest)
    let question = first.commentUI.panel.composer
    let selection = NSRange(location: 0, length: 2)
    first.editor?.setSelectedRange(selection)
    first.addComment(nil)
    precondition(first.commentUI.isPopupOpen && !first.commentUI.isDocumentOpen)
    question.input.insertText("@", replacementRange: here)
    guard question.hasSuggestions else { throw WorkspaceIssue("다른 멤버가 멘션 목록에 없습니다.") }
    question.input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(first.commentUI.isPopupOpen && !question.hasSuggestions)
    question.input.selectAll(nil)
    question.input.insertText("질문 @", replacementRange: here)
    question.confirm()
    question.input.insertText("검토 부탁드립니다.", replacementRange: here)
    guard question.draft.mentions == [other.userID] else { throw SyncFailure.invalid }
    let draft = question.input.string
    question.escape()
    precondition(first.commentUI.panel.isHidden)
    first.editor?.setSelectedRange(selection)
    first.addComment(nil)
    precondition(question.input.string == draft && question.draft.mentions == [other.userID])
    question.confirm()
    guard first.commentUI.isPopupOpen, case .thread(let id) = first.commentUI.screen,
          try from.threads().first?.anchor.quote == "제안" else { throw SyncFailure.invalid }
    question.escape()
    precondition(first.commentUI.panel.isHidden)
    try await awaitComment {
        try to.threads().first?.unread == true && from.threads().first?.delivery == .sent &&
            second.rail.comments.toolTip == "인박스 · 읽지 않은 대화 1개"
    }
    precondition(second.rail.comments.image != nil && second.currentID == elsewhere.id)
    let badge = second.rail.comments.subviews.first { $0 is CommentBadge }
    precondition(badge?.isHidden == false)
    let layout = second.paneLayout
    let original = second.editor
    second.quickMove(nil)
    let search = second.panel.search.input
    let results = second.panel.find.list
    search.insertText("검토 부탁드립니다", replacementRange: here)
    try await waitForFind { results.items.first?.item.id.target == .comment(thread: id, message: id) }
    guard results.selectedRow == 0, second.currentID == doc.id, second.commentUI.panel.isHidden,
          !second.detail.findComment.isHidden, second.detail.findComment.passage.stringValue.contains("검토 부탁드립니다"),
          badge?.isHidden == false, try to.threads().first?.unread == true else {
        throw WorkspaceIssue("댓글 검색 중에 원문과 댓글을 표시하지 못했거나 읽음 처리했습니다.")
    }
    search.doCommand(by: #selector(NSResponder.moveDown(_:)))
    guard second.visiblePanel == .search, second.currentID == doc.id, second.editor?.findRanges == [selection],
          second.window?.firstResponder === search, second.commentUI.panel.isHidden,
          badge?.isHidden == false, try to.threads().first?.unread == true else {
        throw WorkspaceIssue("댓글 결과를 훑는 동안 인용 위치를 놓치거나 대화를 읽음으로 표시했습니다.")
    }
    search.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    guard second.paneLayout == layout, second.editor === original, second.window?.firstResponder === original,
          second.detail.findComment.isHidden,
          try to.threads().first?.unread == true else {
        throw WorkspaceIssue("댓글 미리보기 취소 후 원래 탭이나 읽지 않은 상태를 잃었습니다.")
    }
    second.toggleInbox(nil)
    let inbox = second.commentUI.inbox
    precondition(!inbox.isHidden && !second.commentUI.isDocumentOpen && !second.commentUI.isPopupOpen)
    precondition(inbox.list.items.first?.threadID == id && inbox.list.items.first?.mention == true)
    inbox.list.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    guard second.currentID == elsewhere.id, badge?.isHidden == false, try to.threads().first?.unread == true else {
        throw WorkspaceIssue("인박스에서 대화를 열기 전에 문서나 읽음 상태가 바뀌었습니다.")
    }
    inbox.list.activate()
    precondition(!inbox.isHidden && second.commentUI.isPopupOpen && !second.commentUI.isDocumentOpen)
    guard second.currentID == doc.id, second.commentUI.screen == .thread(id), second.commentUI.panel.inboxMessage == id,
          try to.threads().first?.unread == false else { throw SyncFailure.invalid }
    try await awaitComment { badge?.isHidden == true && inbox.list.items.first?.unread == false }
    precondition(inbox.list.selectedRow == 0)
    second.commentUI.manage(.edit, messageID: id, in: id)
    precondition(second.commentUI.screen == .thread(id))
    try await checkOfflineMentionEdit(first, second, thread: id, document: doc.id, away: elsewhere.id)
    try await checkCommentComposition(first, second, thread: id, document: doc.id)
    let reply = second.commentUI.panel.composer
    second.syncUI.pause()
    reply.input.insertText("했습니다.", replacementRange: here)
    reply.confirm()
    guard try to.threads().first?.delivery == .pending,
          try from.threads().first?.messages.count == 1 else { throw SyncFailure.invalid }
    second.syncUI.retry()
    try await awaitComment { try from.threads().first?.unread == true && to.threads().first?.delivery == .sent }
    guard let received = try from.threads().first?.messages.last, received.authorID == other.userID,
          received.body == "검토했습니다." else { throw SyncFailure.invalid }
    try await checkFailedReplies(first, second, document: doc.id)

    // A workspace switch immediately after posting must finish in the old workspace.
    let outgoing = WorkspaceOutgoing()
    defer { outgoing.cancelAll() }
    try from.reply(to: id, body: "감사합니다.")
    try outgoing.leave(first.space) { _ in preconditionFailure("전환 중 권한 오류") }
    try await awaitComment {
        try to.threads().first?.messages.last?.body == "감사합니다." && from.threads().first?.delivery == .sent
    }
    print("공유 공간의 멘션과 답글·일시 정지 및 전환 중 전송 통과")
    second.syncUI.stop()
    try await checkShareRemoval(api, scope: scope, member: guest, library: invitee,
                                store: shared.store, endpoint: receiver)
}

@MainActor
private func checkBriefViewerRole(_ client: WorkspaceWindow, owner: AccountAPI, scope: ShareScope,
                                  guest: ShareMember) async throws {
    let comments = client.syncUI.comments
    func directoryRole() -> CollaborationRole? {
        comments.members.first { $0.userID == guest.userID }?.role
    }
    try await awaitComment { directoryRole() == .editor }
    // Only the comment directory observes the short-lived downgrade between presence polls.
    client.collaboration.disconnect()
    _ = try await owner.share(scope, with: guest.email, as: .viewer, existing: guest.userID)
    comments.refreshMembers()
    try await awaitComment { !comments.canPost && directoryRole() == .viewer }
    guard client.canEdit else { throw SyncFailure.invalid }

    _ = try await owner.share(scope, with: guest.email, as: .editor, existing: guest.userID)
    client.collaboration.start()
    try await awaitComment { client.canComment && directoryRole() == .editor }
    print("두 접속 확인 사이에 열람자로 바뀌었다 돌아온 편집자의 댓글 권한 복구 통과")
}

@MainActor
private func checkOfflineMentionEdit(_ first: WorkspaceWindow, _ second: WorkspaceWindow,
                                     thread: String, document: String, away: String) async throws {
    let comments = first.syncUI.comments
    let receiver = second.syncUI.comments
    first.syncUI.pause()
    try checkUncachedMentionEdit(first.store, thread: thread, document: document, away: away)
    try first.openDocument(away)
    try first.openDocument(document)
    guard comments.members.isEmpty else { throw SyncFailure.invalid }
    do {
        try comments.reply(to: thread, body: "새 멘션", mentions: [receiver.userID])
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}

    let ui = first.commentUI
    let composer = ui.panel.composer
    ui.open(thread)
    ui.manage(.edit, messageID: thread, in: thread)
    guard ui.screen == .edit(thread: thread, message: thread), composer.draft.mentions == [receiver.userID] else {
        throw WorkspaceIssue("오프라인에서 문서를 오간 뒤 기존 멘션이 사라졌습니다.")
    }
    composer.input.insertText(" 정정", replacementRange: NSRange(location: NSNotFound, length: 0))
    composer.confirm()
    guard try comments.threads().first?.delivery == .pending else { throw SyncFailure.invalid }
    ui.panel.close.performClick(nil)
    first.syncUI.retry()
    try await awaitComment {
        try comments.threads().first?.delivery == .sent && receiver.threads().first?.messages.first?.edited == true
    }
    guard let message = try receiver.threads().first?.messages.first,
          message.mentions == [receiver.userID], message.body.hasSuffix(" 정정") else {
        throw WorkspaceIssue("오프라인 수정 후 전달된 멘션이나 본문이 다릅니다.")
    }
    print("문서 전환 뒤 오프라인 댓글 수정 시 기존 멘션 유지와 새 멘션 제한 통과")
}

@MainActor
private func checkUncachedMentionEdit(_ store: WorkspaceStore, thread: String, document: String, away: String) throws {
    let fresh = WorkspaceWindow(store: store)
    defer { fresh.close() }
    try fresh.start()
    try fresh.openDocument(document)
    let ui = fresh.commentUI
    ui.open(thread)
    guard ui.screen == .thread(thread), ui.panel.retry.isHidden else { throw SyncFailure.invalid }
    ui.manage(.edit, messageID: thread, in: thread)
    guard ui.screen == .thread(thread), !ui.panel.retry.isHidden else {
        throw WorkspaceIssue("멤버 정보가 없는 새 창에서 멘션을 잃을 수 있는 수정을 허용했습니다.")
    }
    try fresh.openDocument(away)
    guard ui.screen == .list, ui.panel.retry.isHidden else {
        throw WorkspaceIssue("멘션을 확인하라는 안내가 다른 문서에 남았습니다.")
    }
}

@MainActor
private func checkCommentComposition(_ first: WorkspaceWindow, _ second: WorkspaceWindow,
                                     thread: String, document: String) async throws {
    guard let window = second.window, let editor = second.editor else { throw SyncFailure.invalid }
    let reply = second.commentUI.panel.composer
    let here = NSRange(location: NSNotFound, length: 0)
    let caret = NSRange(location: 1, length: 0)
    window.makeFirstResponder(reply.input)
    reply.input.setMarkedText("검", selectedRange: caret, replacementRange: here)
    precondition(reply.input.hasMarkedText() && !second.canApplyRemote([document]))
    try first.syncUI.comments.resolve(thread, resolved: true)
    try await awaitComment { reply.isHidden }
    guard !reply.input.hasMarkedText(), second.canApplyRemote([document]) else {
        throw WorkspaceIssue("상대가 대화를 해결한 후 숨겨진 답글의 한글 조합이 본문 동기화를 막았습니다.")
    }
    try first.syncUI.comments.resolve(thread, resolved: false)
    try await awaitComment { !reply.isHidden }
    precondition(reply.input.string == "검")

    window.makeFirstResponder(reply.input)
    reply.input.setSelectedRange(caret)
    reply.input.setMarkedText("토", selectedRange: caret, replacementRange: here)
    precondition(reply.input.hasMarkedText())
    window.makeFirstResponder(editor)
    guard !reply.input.hasMarkedText(), reply.input.string == "검토", second.canApplyRemote([document]) else {
        throw WorkspaceIssue("본문으로 돌아온 뒤 답글 초안이나 본문 동기화 상태가 잘못됐습니다.")
    }

    let text = editor.string
    editor.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
    editor.setMarkedText("중", selectedRange: caret, replacementRange: here)
    precondition(editor.hasMarkedText())
    window.makeFirstResponder(reply.input)
    guard !editor.hasMarkedText(), editor.canFollow, reply.input.string == "검토" else {
        throw WorkspaceIssue("답글로 돌아온 뒤 본문의 한글 조합이 끝나지 않았습니다.")
    }
    try second.saveCurrent()
    try await awaitComment { first.editor?.string == text + "중" }
    reply.input.setSelectedRange(NSRange(location: 2, length: 0))
}

@MainActor
private func checkShareRemoval(_ api: AccountAPI, scope: ShareScope, member: ShareMember,
                               library: WorkspaceLibrary, store: WorkspaceStore, endpoint: SyncEndpoint) async throws {
    let document = WorkspaceSync(store: store, endpoint: endpoint)
    let comments = WorkspaceComments()
    var synchronized = false
    var documentRevoked = false
    var commentsRevoked = false
    document.onStatus = { if $0 == .synced { synchronized = true } }
    document.onAccessFailure = { if case .rejected(404) = $0 { documentRevoked = true } }
    document.start()
    comments.open(store)
    comments.start(endpoint) { if case .rejected(404) = $0 { commentsRevoked = true } }
    defer { document.stop(); comments.stop() }
    try await awaitComment { synchronized && comments.members.count == 2 }

    let members = try await api.remove(member, from: scope)
    try await awaitComment { documentRevoked && commentsRevoked }
    do {
        _ = try await endpoint.commentMembers()
        throw SyncFailure.invalid
    } catch SyncFailure.rejected(404) {}
    try await library.refresh()
    guard members.map(\.userID) == [api.userID], comments.members.isEmpty,
          !library.choices.contains(where: { $0.id == scope.workspace }),
          !library.copies.contains(where: { $0.remoteID == scope.workspace }) else { throw SyncFailure.invalid }
    print("공유 해제 후 댓글·본문 대기 요청 종료와 공유 사본 숨김 통과")
}
