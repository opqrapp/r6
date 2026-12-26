import AppKit

// Exercise the real rail, selection, sheets, network responses and return to the editor.
@MainActor
func checkOrganizationSidebar(_ app: WorkspaceApplication, owner: WorkspaceWindow,
                              peer: WorkspaceLibrary? = nil) async throws {
    await app.operation?.value
    await app.catalogRefresh?.value
    guard let window = owner.window, let library = app.current, let editor = owner.editor,
          let document = owner.currentID else { throw SyncFailure.invalid }
    let panel = owner.panel
    let view = panel.organizations
    let personal = library.profile.personalOrganizationID
    let text = editor.string
    let name = "사이드바 시험"

    owner.rail.organizations.performClick(nil)
    await view.reading?.value
    window.contentView?.layoutSubtreeIfNeeded()
    guard owner.visiblePanel == .organizations, owner.rail.organizations.state == .on,
          !view.isHidden, panel.tree.isHidden, panel.search.isHidden,
          view.selected?.id == personal, view.members.count == 1,
          view.add.isHidden, view.exit.isHidden, view.create.isEnabled, view.newSpace.isEnabled else {
        throw WorkspaceIssue("개인 조직의 멤버 목록이나 관리 버튼 상태가 잘못됐습니다.")
    }
    try checkOrganizationResize(owner, api: library.api)

    // A refresh can remove the previously selected organization while the creation sheet is open.
    view.create.performClick(nil)
    try await answerOrganizationSheet(window, "만들기", input: "삭제 예정")
    try await eventuallyShared("삭제할 조직 선택") { view.selected?.name == "삭제 예정" && view.canChange }
    guard let previous = view.selected else { throw SyncFailure.invalid }
    view.create.performClick(nil)
    try await eventuallyShared("새 조직 입력 중") { window.attachedSheet?.isVisible == true }
    try await library.api.deleteOrganization(previous.id)
    app.refreshExplorer(library)
    await app.catalogRefresh?.value
    guard view.personal else { throw SyncFailure.invalid }
    try await answerOrganizationSheet(window, "만들기", input: " \(name) ")
    try await eventuallyShared("새 조직 선택") { view.selected?.name == name && view.canChange }
    guard let group = view.selected, view.canManage, !view.add.isHidden, view.add.isEnabled,
          !view.exit.isHidden, view.exit.title == "조직 삭제…", view.newSpace.isEnabled,
          !view.spaces.frame.intersects(view.newSpace.frame), panel.organizationID == group.id,
          library.profile.managedOrganization(group.id) == group else { throw SyncFailure.invalid }

    view.add.performClick(nil)
    try await answerOrganizationSheet(window, "추가", input: "A@example.invalid")
    try await eventuallyShared("멤버 추가") { view.members.count == 2 && view.canChange }
    guard let home = view.groups.firstIndex(where: { $0.id == personal }),
          let team = view.groups.firstIndex(of: group) else { throw SyncFailure.invalid }
    view.directory.selectRowIndexes(IndexSet(integer: home), byExtendingSelection: false)
    let pending = view.reading
    view.directory.selectRowIndexes(IndexSet(integer: team), byExtendingSelection: false)
    await pending?.value
    await view.reading?.value
    guard view.selected == group, view.members.count == 2,
          let row = view.members.firstIndex(where: { $0.role == "member" }),
          let cell = view.roster.view(atColumn: 0, row: row, makeIfNecessary: true),
          let button = cell.subviews.compactMap({ $0 as? NSButton }).first, button.isEnabled else {
        throw WorkspaceIssue("조직을 전환한 뒤 멤버와 내보내기 버튼이 올바르게 표시되지 않습니다.")
    }
    button.performClick(nil)
    try await answerOrganizationSheet(window, "내보내기")
    try await eventuallyShared("멤버 내보내기") { view.members.count == 1 && view.canChange }

    view.spaces.performClick(nil)
    guard owner.visiblePanel == .pins, view.members.isEmpty, panel.organizationID == group.id,
          panel.organizationPicker.title == name else { throw SyncFailure.invalid }
    owner.rail.organizations.performClick(nil)
    await view.reading?.value
    owner.rail.organizations.performClick(nil)
    guard owner.visiblePanel == nil, view.members.isEmpty else { throw SyncFailure.invalid }
    owner.toggleNavigation(nil)
    await view.reading?.value
    guard view.selected == group, view.canChange else { throw SyncFailure.invalid }
    view.exit.performClick(nil)
    try await answerOrganizationSheet(window, "취소")
    guard view.selected == group, app.operation == nil else { throw SyncFailure.invalid }
    // A registration that never reached the server has no remote trash action.
    let url = try library.destination("등록 대기")
    let draft = try WorkspaceStore(url: url, create: true)
    try library.remember(WorkspaceCopy(name: draft.name, path: url.path, localID: draft.id,
                                       organizationID: group.id, requestID: UUID().uuidString))
    guard library.choices.contains(where: { $0.organizationID == group.id }) else { throw SyncFailure.invalid }
    view.exit.performClick(nil)
    try await answerOrganizationSheet(window, "조직 삭제")
    try await eventuallyShared("조직 삭제 후 개인 조직으로 복귀") { view.personal && view.canChange }
    guard !library.profile.organizations.contains(group), !view.groups.contains(group),
          FileManager.default.fileExists(atPath: url.path),
          try await !library.api.me().organizations.contains(group) else { throw SyncFailure.invalid }

    owner.quickMove(nil)
    guard owner.visiblePanel == .search, view.isHidden, view.members.isEmpty else { throw SyncFailure.invalid }
    owner.rail.explorer.performClick(nil)
    guard owner.visiblePanel == .pins, owner.editor === editor, owner.currentID == document,
          editor.string == text else { throw WorkspaceIssue("조직 관리 중 현재 문서가 바뀌었습니다.") }
    print("조직 사이드바에서 조직 생성·삭제, 멤버 추가·내보내기, 탐색기·검색 전환 통과")
    if let peer {
        owner.rail.organizations.performClick(nil)
        await view.reading?.value
        try await checkMembershipPanel(app, owner: owner, peer: peer)
    }
}

@MainActor
private func checkOrganizationResize(_ owner: WorkspaceWindow, api: AccountAPI) throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let groups = (0..<12).map { AccountOrganization(id: UUID().uuidString, name: "팀 \($0)", role: "admin") }
    let profile = AccountProfile(userID: api.userID, email: "test@example.invalid",
                                 personalOrganizationID: groups[0].id, organizations: groups)
    let library = try WorkspaceLibrary(api: api, profile: profile, offline: true, applicationSupport: root)
    let panel = NavigationSidebar(name: "창 크기")
    panel.controller = owner
    panel.explorerLibrary = library
    panel.organizationID = groups.last?.id
    panel.show(.organizations)
    let table = panel.organizations.directory
    func resize(_ height: CGFloat) {
        panel.setFrameSize(NSSize(width: 220, height: height))
        panel.layoutSubtreeIfNeeded()
    }
    resize(840)
    let row = groups.count - 1
    table.scrollRowToVisible(row)
    resize(340)
    guard table.selectedRow == row, table.visibleRect.intersects(table.rect(ofRow: row)) else {
        throw WorkspaceIssue("창을 줄이자 관리 중인 조직이 화면에서 사라졌습니다.")
    }
    resize(840)
    table.scrollRowToVisible(0)
    resize(340)
    guard table.selectedRow == row, table.visibleRect.intersects(table.rect(ofRow: 0)) else {
        throw WorkspaceIssue("다른 조직을 둘러보던 위치가 창 크기에 따라 바뀌었습니다.")
    }
}

@MainActor
private func checkMembershipPanel(_ app: WorkspaceApplication, owner: WorkspaceWindow,
                                  peer: WorkspaceLibrary) async throws {
    guard let window = owner.window, let library = app.current else { throw SyncFailure.invalid }
    let group = try await peer.api.createOrganization(name: "함께 쓰는 조직")
    let view = owner.panel.organizations
    var shared: AccountWorkspace?
    if WorktreeProfile.current?.isSync == true {
        try await peer.refresh()
        let space = try await peer.create(name: "공동 노트", organizationID: group.id)
        let endpoint = try SyncEndpoint(api: peer.api, binding: space.binding)
        try await WorkspaceSync(store: space.store, endpoint: endpoint).synchronize()
        let scope = ShareScope(workspace: space.binding.workspace, document: nil)
        _ = try await peer.api.share(scope, with: library.profile.email, as: .viewer)
        shared = try await peer.api.workspace(scope.workspace)
        view.refresh.performClick(nil)
        await app.catalogRefresh?.value
        guard !view.groups.contains(where: { $0.id == group.id }),
              library.profile.organizations.contains(where: { $0.id == group.id && $0.role == "guest" }) else {
            throw WorkspaceIssue("공간만 공유받은 조직이 조직 관리에 나타납니다.")
        }
        try await checkPausedGrant(app, library: library, owner: peer.api, scope: scope, group: group.id)
        window.makeKeyAndOrderFront(nil)
    } else {
        _ = try await peer.api.addOrganizationMember(library.profile.email, to: group.id)
    }
    view.refresh.performClick(nil)
    await app.catalogRefresh?.value
    guard let row = view.groups.firstIndex(where: { $0.id == group.id }) else { throw SyncFailure.invalid }
    view.directory.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    await view.reading?.value
    guard view.members.count == 2, !view.canManage, view.add.isHidden, view.newSpace.isHidden,
          !view.exit.isHidden, view.exit.isEnabled, view.exit.title == "조직 나가기…",
          owner.panel.explorerAddMenu().items.suffix(2).allSatisfy({ !$0.isEnabled }) else {
        throw WorkspaceIssue("관리자가 아닌 멤버에게 조직 관리 권한이 표시됩니다.")
    }
    if let shared {
        guard let choice = library.choices.first(where: { $0.id == shared.id }) else { throw SyncFailure.invalid }
        try await app.present(library.openChoice(choice), library: library)
        await app.catalogRefresh?.value
        guard let second = app.windows.first(where: { $0.remoteID == shared.id }), second.canEdit,
              second.collaboration.access?.inherited == true else { throw SyncFailure.invalid }
        // No presence or change-stream callback can close this window on our behalf.
        second.syncUI.pause()
        try await checkRosterConflict(app, first: owner, second: second, peer: peer.api)
        window.makeKeyAndOrderFront(nil)
    }
    view.exit.performClick(nil)
    try await answerOrganizationSheet(window, "나가기")
    try await eventuallyShared("조직 탈퇴") { view.personal && view.canChange }
    guard !view.groups.contains(where: { $0.id == group.id }), app.windows.count == 1,
          app.windows.first === owner, !library.choices.contains(where: { $0.organizationID == group.id }),
          try await peer.api.organizationMembers(group.id).count == 1 else { throw SyncFailure.invalid }
    if let shared {
        try await checkMembershipRemoval(app, owner: owner, space: shared, peer: peer.api)
        _ = try await peer.api.updateWorkspace(shared, deleted: true)
    }
    try await peer.api.deleteOrganization(group.id)
    try await peer.refresh()
    print("멤버의 관리 권한 제한과 조직 나가기 통과")
}

@MainActor
private func checkPausedGrant(_ app: WorkspaceApplication, library: WorkspaceLibrary,
                              owner: AccountAPI, scope: ShareScope, group: String) async throws {
    guard let choice = library.choices.first(where: { $0.id == scope.workspace }) else { throw SyncFailure.invalid }
    try await app.present(library.openChoice(choice), library: library)
    await app.catalogRefresh?.value
    guard let guest = app.windows.first(where: { $0.remoteID == choice.id }), !guest.canEdit else {
        throw SyncFailure.invalid
    }
    defer { guest.close() }
    guest.syncUI.pause()
    for role in [CollaborationRole.editor, .viewer] {
        _ = try await owner.share(scope, with: library.profile.email, as: role, existing: library.api.userID)
        if role == .editor {
            _ = try await library.verifiedWorkspace(choice.id)
        } else {
            // The server confirmed a downgrade, but the background refresh cannot write its index.
            let root = guest.store.url.deletingLastPathComponent().deletingLastPathComponent()
            let link = root.appending(component: "백그라운드 목록 저장 실패")
            try FileManager.default.linkItem(at: root.appending(component: "copies.json"), to: link)
            app.refreshExplorer(library, background: true)
            await app.catalogRefresh?.value
            try FileManager.default.removeItem(at: link)
        }
        let allowed = role == .editor
        guard guest.syncUI.paused, guest.editor?.isEditable == allowed, guest.syncUI.comments.canPost == allowed else {
            throw WorkspaceIssue("다른 창에서 확인한 권한이 일시 정지한 창에 반영되지 않았습니다.")
        }
    }
    // Open the same workspace before a catalog refresh has replaced the guest profile.
    _ = try await owner.addOrganizationMember(library.profile.email, to: group)
    let remote = try await library.verifiedWorkspace(choice.id)
    let offline = try WorkspaceLibrary(api: library.api, profile: library.profile, offline: true)
    guard remote.inherited == true, library.profile.organizationsByID[group]?.role == "member",
          guest.syncUI.paused, guest.canEdit, guest.syncUI.comments.canPost,
          offline.choices.first(where: { $0.id == choice.id })?.copy?.access == remote.access else {
        throw WorkspaceIssue("조직 참여 직후 기존 공유 공간에서 편집할 수 없습니다.")
    }
    print("일시 정지한 편집 창의 문서·댓글 권한 변경과 조직 참여 직후 편집 통과")
}

@MainActor
private func checkMembershipRemoval(_ app: WorkspaceApplication, owner: WorkspaceWindow,
                                    space: AccountWorkspace, peer: AccountAPI) async throws {
    guard let library = app.current, let home = owner.remoteID, let window = owner.window else {
        throw SyncFailure.invalid
    }
    func join() async throws -> WorkspaceChoice {
        _ = try await peer.addOrganizationMember(library.profile.email, to: space.organizationID)
        app.refreshExplorer(library)
        await app.catalogRefresh?.value
        guard let choice = library.choices.first(where: { $0.id == space.id }) else { throw SyncFailure.invalid }
        return choice
    }

    let first = try await join()
    try await app.present(library.openChoice(first), library: library)
    await app.catalogRefresh?.value
    guard let target = app.windows.first(where: { $0.remoteID == space.id }) else { throw SyncFailure.invalid }
    // Simulate the interval between starting a file copy and inserting it into the document.
    target.importing = true
    _ = try await peer.removeOrganizationMember(library.api.userID, from: space.organizationID)
    app.refreshExplorer(library)
    await app.catalogRefresh?.value
    guard target.window?.isVisible == false, target.lease != nil, !target.finishAssetImport(),
          target.lease == nil, app.windows.count == 1, app.windows.first === owner else {
        throw WorkspaceIssue("파일 복사 도중 권한이 회수된 창이 닫히지 않았습니다.")
    }

    let next = try await join()
    owner.panel.onExplorerAction?(.open(next))
    await app.operation?.value
    await app.catalogRefresh?.value
    if owner.syncUI.paused { owner.syncUI.retry() }
    if owner.visiblePanel != .organizations { owner.rail.organizations.performClick(nil) }
    let view = owner.panel.organizations
    await view.reading?.value
    guard owner.remoteID == space.id, view.selected?.id == space.organizationID,
          view.exit.isEnabled, !owner.syncUI.paused else { throw SyncFailure.invalid }
    view.exit.performClick(nil)
    try await answerOrganizationSheet(window, "나가기")
    try await eventuallyShared("마지막 창에서 탈퇴 후 개인 공간 열기") {
        app.operation == nil && app.windows.count == 1 && app.windows.first?.remoteID == home
    }
    await app.catalogRefresh?.value
    let saved = try await AuthKeychain(server: library.api.server).read(library.api.userID)
    guard saved?.profile.organizations.contains(where: { $0.id == space.organizationID }) == false,
          try await peer.organizationMembers(space.organizationID).count == 1 else { throw SyncFailure.invalid }
    print("첨부 중 멤버 제거와 마지막 동기화 창에서 탈퇴 후 개인 공간 복귀 통과")
}

@MainActor
private func answerOrganizationSheet(_ window: NSWindow, _ title: String, input: String? = nil) async throws {
    try await eventuallyShared("조직 확인 창 열기 · " + title) { window.attachedSheet?.isVisible == true }
    guard let sheet = window.attachedSheet, let content = sheet.contentView else { throw SyncFailure.invalid }
    func controls(_ view: NSView) -> [NSControl] {
        view.subviews.compactMap { $0 as? NSControl } + view.subviews.flatMap { controls($0) }
    }
    let items = controls(content)
    if let input {
        guard let field = items.compactMap({ $0 as? NSTextField }).first(where: { $0.isEditable }) else {
            throw WorkspaceIssue("조직 입력란을 찾지 못했습니다.")
        }
        field.stringValue = input
    }
    guard let button = items.compactMap({ $0 as? NSButton }).first(where: { $0.title == title }) else {
        throw WorkspaceIssue("조직 확인 버튼을 찾지 못했습니다. " + title)
    }
    button.performClick(nil)
    try await eventuallyShared("조직 확인 창 닫기 · " + title) { window.attachedSheet == nil }
}
