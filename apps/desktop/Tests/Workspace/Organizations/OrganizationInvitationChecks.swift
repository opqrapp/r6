import AppKit

@MainActor
func checkSentInvitations(_ app: WorkspaceApplication, view: OrganizationSidebar, window: NSWindow,
                          group: AccountOrganization, peer: WorkspaceLibrary?) async throws {
    guard let library = app.current, let branch = view.branch(for: group) else { throw SyncFailure.invalid }
    try await eventuallyShared("처음 보는 주소로 초대") {
        view.composing == nil && view.canChange(group) && branch.pending.count == 1
    }
    guard let pending = branch.pending.first,
          pending.invitation.email == "unknown@example.invalid", pending.invitation.mailStatus == "disabled",
          view.members(in: group).count == 1, try await library.api.organizationMembers(group.id).count == 1,
          pending.invitation.message == "워크숍 초대\n함께 준비해요.",
          pending.invitation.guidance.contains("워크숍 초대\n함께 준비해요."),
          pending.invitation.guidance.hasSuffix(InvitationLink().string), !view.hasInvitationDrafts,
          view.tree.row(forItem: pending) == view.tree.row(forItem: branch) + 1,
          let row = view.tree.view(atColumn: 0, row: view.tree.row(forItem: pending), makeIfNecessary: true),
          row.toolTip?.contains("수락 대기 · 메일 발송 미설정") == true,
          let menu = view.menu(for: group, invitation: pending.invitation),
          menu.item(withTitle: "초대 안내 복사") != nil else {
        throw WorkspaceIssue("미가입 주소가 멤버로 표시되거나 초대 상태를 확인할 수 없습니다.")
    }

    try performOrganizationAction(view.menu(for: group), "멤버 초대…")
    guard let start = view.composing, start.popover.emailField.stringValue.isEmpty,
          start.popover.messageField.string.isEmpty,
          view.tree.row(forItem: pending) == view.tree.row(forItem: start) + 1 else { throw SyncFailure.invalid }
    let editor = start.popover
    editor.emailField.stringValue = pending.invitation.email.uppercased()
    editor.sendButton.performClick(nil)
    guard editor.emailField.accessibilityHelp()?.contains("이미 초대") == true, app.operation == nil,
          branch.pending.count == 1 else { throw WorkspaceIssue("대기 중인 초대를 중복 발송했습니다.") }
    editor.emailField.stringValue = ""
    editor.closeButton.performClick(nil)
    guard view.composing == nil, !editor.isShown, view.tree.row(forItem: start) == -1,
          view.tree.row(forItem: pending) == view.tree.row(forItem: branch) + 1 else {
        throw WorkspaceIssue("초대 팝오버를 닫은 뒤 대기 중인 초대의 위치가 복원되지 않았습니다.")
    }

    try performOrganizationAction(menu, "초대 메일 다시 보내기")
    try await eventuallyShared("초대 메일 재전송") {
        view.canChange(group) && branch.pending.count == 1 && branch.pending.first?.invitation.id != pending.invitation.id
    }
    guard let next = branch.pending.first?.invitation, next.message == pending.invitation.message,
          view.menu(for: group, invitation: pending.invitation) == nil,
          try await library.api.organizationInvitations(group.id) == [next] else { throw SyncFailure.invalid }
    try performOrganizationAction(view.menu(for: group, invitation: next), "초대 취소…")
    try await answerOrganizationSheet(window, "초대 취소", account: next.email)
    try await eventuallyShared("대기 초대 취소") { view.canChange(group) && branch.pending.isEmpty }
    guard try await library.api.organizationInvitations(group.id).isEmpty else { throw SyncFailure.invalid }

    guard let peer else { return }
    try performOrganizationAction(view.menu(for: group), "멤버 초대…")
    guard let input = view.composing?.popover else { throw SyncFailure.invalid }
    input.emailField.stringValue = peer.profile.email
    input.sendButton.performClick(nil)
    try await eventuallyShared("기존 계정도 수락 대기") {
        !input.isShown && view.composing == nil && branch.pending.count == 1 && view.canChange(group)
    }
    guard view.members(in: group).count == 1,
          let invitation = try await peer.api.incomingInvitations().first(where: { $0.organizationID == group.id }),
          invitation.id == branch.pending.first?.invitation.id, invitation.message == nil else { throw SyncFailure.invalid }
    try await peer.api.acceptInvitation(invitation)
    view.refreshPending(in: library)
    await branch.reading?.value
    guard let person = view.members(in: group).first(where: { $0.role == "member" }),
          person.userID == peer.api.userID, branch.pending.isEmpty else {
        throw WorkspaceIssue("수락한 초대가 멤버로 바뀌지 않았습니다.")
    }
    try performOrganizationAction(view.menu(for: group, member: person), "내보내기…")
    try await answerOrganizationSheet(window, "내보내기")
    try await eventuallyShared("멤버 내보내기") { view.members(in: group).count == 1 && view.canChange(group) }
}

@MainActor
func checkReceivedInvitations(_ app: WorkspaceApplication, owner: WorkspaceWindow, peer: AccountAPI) async throws {
    guard let window = owner.window, let library = app.current else { throw SyncFailure.invalid }
    let view = owner.panel.organizations
    let group = try await peer.createOrganization(name: "받은 초대")
    let document = owner.currentID
    func invite() async throws -> ReceivedInvitation {
        let message = "다음 주 워크숍\n함께 정리해요."
        let sent = try await peer.inviteOrganizationMember(library.profile.email, message: message, to: group.id)
        app.refreshExplorer(library, background: true)
        await app.catalogRefresh?.value
        view.revealInvitations()
        guard let row = view.received.first(where: { $0.invitation.id == sent.id }),
              view.tree.row(forItem: row) == 0,
              view.tree.view(atColumn: 0, row: 0, makeIfNecessary: true) === row,
              !view.groups.contains(where: { $0.id == group.id }),
              owner.currentID == document, window.attachedSheet == nil else {
            throw WorkspaceIssue("받은 초대가 조직 위에 나타나지 않거나 확인 전에 조직에 참여했습니다.")
        }
        row.layoutSubtreeIfNeeded()
        guard let scroll = row.subviews.compactMap({ $0 as? NSScrollView }).first,
              let note = scroll.documentView as? NSTextView, !note.isEditable, note.string == message,
              scroll.frame.height > 25, scroll.frame.maxY < row.join.frame.minY,
              row.bounds.contains(row.join.frame), row.bounds.contains(row.decline.frame),
              owner.rail.organizations.accessibilityLabel()?.contains("받은 초대") == true else {
            throw WorkspaceIssue("조직 초대 표시나 참여·거절 버튼이 보이지 않습니다.")
        }
        return row
    }
    let rejected = try await invite()
    rejected.decline.performClick(nil)
    try await answerOrganizationSheet(window, "거절", account: rejected.invitation.inviterEmail)
    try await eventuallyShared("받은 초대 거절") { view.received.isEmpty && app.operation == nil }
    guard try await peer.organizationInvitations(group.id).isEmpty else { throw SyncFailure.invalid }
    let accepted = try await invite()
    rejected.join.performClick(nil)
    guard app.operation == nil else { throw WorkspaceIssue("이전 초대로 새 초대에 참여했습니다.") }
    accepted.join.performClick(nil)
    try await eventuallyShared("받은 초대 참여 후 탐색기로 이동") {
        app.operation == nil && owner.visiblePanel == .pins && library.invitations.isEmpty &&
            library.profile.organizationsByID[group.id]?.role == "member"
    }
    guard owner.currentID == document, try await peer.organizationMembers(group.id).count == 2 else {
        throw WorkspaceIssue("초대 수락 시 기존 문서가 바뀌거나 조직에 참여하지 못했습니다.")
    }
    try await peer.deleteOrganization(group.id)
    app.refreshExplorer(library)
    await app.catalogRefresh?.value
    owner.rail.organizations.performClick(nil)
    print("초대 대기와 재전송·취소, 받은 초대의 거절·수락 및 탐색기 전환 통과")
}

@MainActor
func checkJoiningFromSharedDocument(_ app: WorkspaceApplication, peer: AccountAPI, scope: ShareScope,
                                   group: String, home: String) async throws {
    guard let library = app.current, let owner = app.windows.first else { throw SyncFailure.invalid }
    _ = try await peer.share(scope, with: library.profile.email, as: .viewer)
    app.refreshExplorer(library)
    await app.catalogRefresh?.value
    guard let choice = library.choices.first(where: { $0.remote?.documentID == scope.document }) else {
        throw SyncFailure.invalid
    }
    owner.panel.onExplorerAction?(.open(choice))
    await app.operation?.value
    await app.catalogRefresh?.value
    guard app.windows.count == 1, owner.remoteID == choice.id, !owner.canEdit else { throw SyncFailure.invalid }
    let invited = try await peer.inviteOrganizationMember(library.profile.email, to: group)
    guard let url = URL(string: InvitationLink().string) else { throw SyncFailure.invalid }
    app.application(NSApp, open: [url])
    await app.catalogRefresh?.value
    let inbox = owner.panel.organizations
    guard owner.visiblePanel == .organizations, let row = inbox.received.first,
          row.invitation.id == invited.id, row.invitation.replacesShares, !owner.canEdit else {
        throw WorkspaceIssue("초대 링크가 기존 문서 권한을 바꾸거나 공유 교체를 알리지 않았습니다.")
    }
    row.join.performClick(nil)
    try await eventuallyShared("공유 문서 창에서 조직 참여 후 개인 공간으로 복귀") {
        app.operation == nil && app.windows.first?.remoteID == home &&
            library.profile.organizationsByID[group]?.role == "member" && library.invitations.isEmpty
    }
    await app.catalogRefresh?.value
    guard let window = app.windows.first, window.visiblePanel == .pins,
          window.sidebar.selectedOrganizationID == group,
          library.choices.contains(where: { $0.id == scope.workspace && $0.remote?.inherited == true }),
          !library.choices.contains(where: { $0.id == choice.id }) else {
        throw WorkspaceIssue("조직 참여 후 개별 공유가 남거나 탐색기에서 조직을 찾지 못했습니다.")
    }
    try await library.api.leaveOrganization(group)
    app.refreshExplorer(library)
    await app.catalogRefresh?.value
    print("초대 링크 열기, 수락 전 공유 유지와 수락 후 문서 전용 창 정리 통과")
}
