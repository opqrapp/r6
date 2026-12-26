import AppKit

@MainActor
func checkTeamComments(owner: WorkspaceLibrary, invitee: WorkspaceLibrary) async throws {
    let api = owner.api
    let other = invitee.api
    let privateID = owner.profile.personalOrganizationID
    let request = UUID().uuidString
    let team = try await api.createOrganization(name: "  공동 편집  ", requestID: request)
    let repeated = try await api.createOrganization(name: team.name, requestID: request)
    guard repeated == team, team.id != privateID, team.name == "공동 편집" else { throw SyncFailure.invalid }
    do {
        _ = try await api.invite(organizationID: privateID)
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
    let invite = try await api.invite(organizationID: team.id)
    let preview = try await other.previewOrganization(code: invite.code)
    guard preview.name == team.name, preview.id == team.id, preview.inviterEmail == owner.profile.email,
          !invitee.profile.organizations.contains(where: { $0.id == team.id }) else { throw SyncFailure.invalid }
    let joined = try await other.joinOrganization(code: invite.code)
    guard joined.id == team.id, joined.name == team.name, joined.canManageMembers != true,
          team.canManageMembers == true else { throw SyncFailure.invalid }
    do {
        _ = try await other.previewOrganization(code: invite.code)
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
    try await owner.refresh()
    try await invitee.refresh()
    guard owner.profile.organizations.contains(team), invitee.profile.organizations.contains(joined),
          !invitee.profile.organizations.contains(where: { $0.id == privateID }) else { throw SyncFailure.invalid }
    let members = try await api.organizationMembers(organizationID: team.id)
    guard Set(members.map(\.userID)) == [api.userID, other.userID] else { throw SyncFailure.invalid }
    do {
        _ = try await other.invite(organizationID: team.id)
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
    do {
        try await other.removeMember(userID: api.userID, organizationID: team.id)
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}

    let workspace = try await owner.create(name: "디자인 검토", organizationID: team.id)
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "제안 내용")])
    let doc = try workspace.store.create(.document, name: "제안", parent: nil, rows: [row])
    let elsewhere = try workspace.store.create(.document, name: "다른 문서", parent: nil)
    let sender = try SyncEndpoint(api: api, binding: workspace.binding)
    let first = WorkspaceWindow(store: workspace.store)
    defer { first.close() }
    first.lease = workspace.lease
    try first.start()
    try first.syncUI.authorize(sender)
    try first.openDocument(doc.id)
    let from = first.syncUI.comments
    try await awaitComment {
        try from.members.contains(where: { $0.userID == other.userID }) && workspace.store.pendingSync() == nil
    }
    try await invitee.refresh()
    guard let choice = invitee.choices.first(where: { $0.organizationID == team.id }),
          choice.id == workspace.binding.workspace, choice.copy == nil else { throw SyncFailure.invalid }
    let shared = try await invitee.openChoice(choice)
    let receiver = try SyncEndpoint(api: other, binding: shared.binding)
    let second = WorkspaceWindow(store: shared.store)
    defer { second.close() }
    second.lease = shared.lease
    try second.start()
    try second.syncUI.authorize(receiver)
    try second.openDocument(elsewhere.id)
    let to = second.syncUI.comments
    guard shared.store.id != workspace.store.id, try shared.store.load(doc.id).rows == [row] else {
        throw WorkspaceIssue("공동 조직의 다른 사용자에게 같은 문서가 표시되지 않았습니다.")
    }

    let here = NSRange(location: NSNotFound, length: 0)
    let question = first.commentUI.panel.composer
    let selection = NSRange(location: 0, length: 2)
    first.editor?.setSelectedRange(selection)
    first.addComment(nil)
    precondition(first.commentUI.isPopupOpen && !first.commentUI.isSidebarOpen)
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
    first.commentUI.panel.close.performClick(nil)
    precondition(first.commentUI.panel.isHidden)
    try await awaitComment {
        try to.threads().first?.unread == true && from.threads().first?.delivery == .sent &&
            second.detail.comments.toolTip?.hasSuffix("답글 1개") == true
    }
    precondition(second.detail.comments.image != nil && second.currentID == elsewhere.id)
    let badge = second.detail.comments.subviews.first { $0 is CommentBadge }
    precondition(badge?.isHidden == false)
    second.toggleComments(nil)
    precondition(second.commentUI.isSidebarOpen && !second.commentUI.isPopupOpen)
    precondition(second.commentUI.panel.filters.selectedSegment == CommentFilter.inbox.rawValue)
    second.commentUI.open(id)
    precondition(second.commentUI.isSidebarOpen && !second.commentUI.isPopupOpen)
    guard second.currentID == doc.id, second.commentUI.screen == .thread(id),
          try to.threads().first?.unread == false else { throw SyncFailure.invalid }
    try await awaitComment { badge?.isHidden == true }
    second.commentUI.manage(.edit, messageID: id, in: id)
    precondition(second.commentUI.screen == .thread(id))
    second.syncUI.pause()
    let reply = second.commentUI.panel.composer
    reply.input.insertText("검토했습니다.", replacementRange: here)
    reply.confirm()
    guard try to.threads().first?.delivery == .pending,
          try from.threads().first?.messages.count == 1 else { throw SyncFailure.invalid }
    second.syncUI.retry()
    try await awaitComment { try from.threads().first?.unread == true && to.threads().first?.delivery == .sent }
    guard let received = try from.threads().first?.messages.last, received.authorID == other.userID,
          received.body == "검토했습니다." else { throw SyncFailure.invalid }

    // A workspace switch immediately after posting must finish in the old workspace.
    let outgoing = WorkspaceOutgoing()
    defer { outgoing.cancelAll() }
    try from.reply(to: id, body: "감사합니다.")
    try outgoing.leave(first) { _ in preconditionFailure("전환 중 권한 오류") }
    try await awaitComment {
        try to.threads().first?.messages.last?.body == "감사합니다." && from.threads().first?.delivery == .sent
    }
    print("공동 조직 생성·일회용 초대·공유 공간 수신·멘션과 답글·일시 정지 및 전환 중 전송 통과")
    second.syncUI.stop()
    try await checkTeamRemoval(api: api, team: team.id, guest: invitee, store: shared.store, endpoint: receiver)
}

@MainActor
private func checkTeamRemoval(api: AccountAPI, team: String, guest: WorkspaceLibrary,
                              store: WorkspaceStore, endpoint: SyncEndpoint) async throws {
    let document = WorkspaceSync(store: store, endpoint: endpoint)
    let comments = WorkspaceComments()
    let invite = try await api.invite(organizationID: team)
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

    try await api.removeMember(userID: guest.api.userID, organizationID: team)
    try await awaitComment { documentRevoked && commentsRevoked }
    try await api.removeMember(userID: guest.api.userID, organizationID: team)
    do {
        _ = try await guest.api.previewOrganization(code: invite.code)
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
    do {
        _ = try await endpoint.commentMembers()
        throw SyncFailure.invalid
    } catch SyncFailure.rejected(404) {}
    try await guest.refresh()
    let members = try await api.organizationMembers(organizationID: team)
    guard members.map(\.userID) == [api.userID], comments.members.isEmpty,
          !guest.choices.contains(where: { $0.organizationID == team }),
          !guest.copies.contains(where: { $0.organizationID == team }) else { throw SyncFailure.invalid }
    print("멤버 제외 후 댓글·본문 대기 요청 종료, 미사용 초대 폐기, 공유 사본 숨김 통과")
}
