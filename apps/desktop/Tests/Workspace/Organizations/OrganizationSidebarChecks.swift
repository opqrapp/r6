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
    guard let original = panel.organizationID else { throw SyncFailure.invalid }
    let text = editor.string
    let name = "사이드바 시험"
    let previous = try await library.api.createOrganization(name: "삭제 예정")
    let other = try await library.api.createOrganization(name: "다른 조직")
    app.refreshExplorer(library)
    await app.catalogRefresh?.value
    owner.rail.organizations.performClick(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    guard owner.visiblePanel == .organizations, owner.rail.organizations.state == .on,
          !view.isHidden, panel.tree.isHiddenOrHasHiddenAncestor, panel.search.isHidden, view.create.isEnabled else {
        throw WorkspaceIssue("조직 관리 패널이 열리지 않았습니다.")
    }
    try await checkOrganizationTree(owner, library: library, teams: [previous, other])
    try checkOrganizationResize(owner, api: library.api)

    // A refresh can remove another organization while the creation sheet is open.
    view.create.performClick(nil)
    try await eventuallyShared("새 조직 입력 중") { window.attachedSheet?.isVisible == true }
    let stale = view.members(in: previous)
    try await library.api.deleteOrganization(previous.id)
    app.refreshExplorer(library)
    await app.catalogRefresh?.value
    view.show(stale, in: previous.id, library: library)
    guard view.branch(for: previous) == nil, view.members(in: previous).isEmpty,
          view.canChange(other) else { throw SyncFailure.invalid }
    try await answerOrganizationSheet(window, "만들기", input: " \(name) ")
    try await eventuallyShared("새 조직 펼치기") {
        view.groups.contains { $0.name == name && view.canChange($0) }
    }
    guard let group = view.groups.first(where: { $0.name == name }), view.canManage(group),
          let branch = view.branch(for: group), view.tree.isItemExpanded(branch),
          view.menu(for: group)?.items.filter({ !$0.isSeparatorItem }).map(\.title) == ["멤버 추가…", "에이전트 추가…", "조직 삭제…"],
          panel.organizationID == original, library.profile.managedOrganization(group.id) == group else {
        throw WorkspaceIssue("새 팀이 펼쳐지지 않았거나 관리자 메뉴와 탐색기 선택이 잘못됐습니다.")
    }

    try await checkOrganizationNavigation(app, owner: owner, group: group, other: other)
    try await library.api.deleteOrganization(other.id)
    app.refreshExplorer(library)
    await app.catalogRefresh?.value
    try await checkDuplicateAddresses(view, window: window, group: group, library: library)
    try checkRosterPosition(panel, group: group, library: library)
    if WorktreeProfile.current != nil {
        try await checkOrganizationAgents(view, window: window, group: group, library: library)
    }
    try performOrganizationAction(view.menu(for: group), "멤버 추가…")
    try await answerOrganizationSheet(window, "추가", input: "A@example.invalid")
    try await eventuallyShared("멤버 추가") { view.members(in: group).count == 2 && view.canChange(group) }
    guard let person = view.members(in: group).first(where: { $0.role == "member" }) else {
        throw WorkspaceIssue("추가한 멤버가 해당 조직에 표시되지 않습니다.")
    }
    try performOrganizationAction(view.menu(for: group, member: person), "내보내기…")
    try await answerOrganizationSheet(window, "내보내기")
    try await eventuallyShared("멤버 내보내기") { view.members(in: group).count == 1 && view.canChange(group) }

    owner.rail.explorer.performClick(nil)
    guard owner.visiblePanel == .pins, view.members(in: group).isEmpty, panel.organizationID == original else {
        throw WorkspaceIssue("조직 관리에서 탐색기로 돌아오자 조직 선택이 달라졌습니다.")
    }
    owner.rail.organizations.performClick(nil)
    await view.branch(for: group)?.reading?.value
    owner.rail.organizations.performClick(nil)
    guard owner.visiblePanel == nil, view.members(in: group).isEmpty else { throw SyncFailure.invalid }
    owner.toggleNavigation(nil)
    await view.branch(for: group)?.reading?.value
    try performOrganizationAction(view.menu(for: group), "조직 삭제…")
    try await answerOrganizationSheet(window, "취소")
    guard view.canChange(group), app.operation == nil else { throw SyncFailure.invalid }
    // A registration that never reached the server has no remote trash action.
    let url = try library.destination("등록 대기")
    let draft = try WorkspaceStore(url: url, create: true)
    try library.remember(WorkspaceCopy(name: draft.name, path: url.path, localID: draft.id,
                                       organizationID: group.id, requestID: UUID().uuidString))
    guard library.choices.contains(where: { $0.organizationID == group.id }) else { throw SyncFailure.invalid }
    try performOrganizationAction(view.menu(for: group), "조직 삭제…")
    try await answerOrganizationSheet(window, "조직 삭제")
    try await eventuallyShared("조직 삭제") { view.branch(for: group) == nil && app.operation == nil }
    guard !library.profile.organizations.contains(group), !view.groups.contains(group),
          FileManager.default.fileExists(atPath: url.path),
          try await !library.api.me().organizations.contains(group) else { throw SyncFailure.invalid }

    owner.quickMove(nil)
    guard owner.visiblePanel == .search, view.isHidden, view.groups.isEmpty else { throw SyncFailure.invalid }
    owner.rail.explorer.performClick(nil)
    guard owner.visiblePanel == .pins, owner.editor === editor, owner.currentID == document,
          editor.string == text else { throw WorkspaceIssue("조직 관리 중 현재 문서가 바뀌었습니다.") }
    print("조직 사이드바에서 조직 생성·삭제, 멤버 추가·내보내기, 탐색기·검색 전환 통과")
    if let peer {
        owner.rail.organizations.performClick(nil)
        try await checkMembershipPanel(app, owner: owner, peer: peer)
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
        try await checkPausedGrant(app, library: library, peer: peer, scope: scope, group: group.id)
        window.makeKeyAndOrderFront(nil)
    } else {
        _ = try await peer.api.addOrganizationMember(library.profile.email, to: group.id)
    }
    view.refresh.performClick(nil)
    await app.catalogRefresh?.value
    guard let joined = view.groups.first(where: { $0.id == group.id }) else { throw SyncFailure.invalid }
    await view.branch(for: joined)?.reading?.value
    guard view.members(in: joined).count == 2, !view.canManage(joined),
          view.menu(for: joined)?.items.map(\.title) == ["조직 나가기…"],
          view.members(in: joined).allSatisfy({ view.menu(for: joined, member: $0) == nil }) else {
        throw WorkspaceIssue("관리자가 아닌 멤버에게 조직 관리 권한이 표시됩니다.")
    }
    if let shared {
        guard let choice = library.choices.first(where: { $0.id == shared.id }) else { throw SyncFailure.invalid }
        try await app.present(library.openChoice(choice), library: library)
        await app.catalogRefresh?.value
        guard let second = app.windows.first(where: { $0.remoteID == shared.id }), second.canEdit,
              second.collaboration.access?.inherited == true,
              second.panel.organizationMenu(for: group.id).items.isEmpty else { throw SyncFailure.invalid }
        // No presence or change-stream callback can close this window on our behalf.
        second.syncUI.pause()
        try await checkRosterConflict(app, first: owner, second: second, peer: peer.api)
        window.makeKeyAndOrderFront(nil)
    }
    try performOrganizationAction(view.menu(for: joined), "조직 나가기…")
    try await answerOrganizationSheet(window, "나가기")
    try await eventuallyShared("조직 탈퇴") { view.branch(for: joined) == nil && app.operation == nil }
    guard !view.groups.contains(where: { $0.id == group.id }), app.windows.count == 1,
          app.windows.first === owner, !library.choices.contains(where: { $0.organizationID == group.id }),
          try await peer.api.organizationMembers(group.id).count == 1 else { throw SyncFailure.invalid }
    if let shared {
        try await checkMembershipRemoval(app, owner: owner, space: shared, peer: peer.api)
        try await checkReinvitedLink(app, space: shared, peer: peer.api)
        _ = try await peer.api.updateWorkspace(shared, deleted: true)
    }
    try await peer.api.deleteOrganization(group.id)
    try await peer.refresh()
    print("멤버의 관리 권한 제한과 조직 나가기 통과")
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
    guard let joined = view.groups.first(where: { $0.id == space.organizationID }) else { throw SyncFailure.invalid }
    await view.branch(for: joined)?.reading?.value
    guard owner.remoteID == space.id, !owner.syncUI.paused else { throw SyncFailure.invalid }
    try performOrganizationAction(view.menu(for: joined), "조직 나가기…")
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
func performOrganizationAction(_ menu: NSMenu?, _ title: String) throws {
    guard let menu, let item = menu.item(withTitle: title), item.isEnabled,
          !menu.items.contains(where: { $0.title.contains("워크스페이스") }) else {
        throw WorkspaceIssue("조직 메뉴를 확인하세요. " + title)
    }
    menu.performActionForItem(at: menu.index(of: item))
}

@MainActor
func answerOrganizationSheet(_ window: NSWindow, _ title: String, input: String? = nil,
                             account: String? = nil) async throws {
    try await eventuallyShared("조직 확인 창 열기 · " + title) { window.attachedSheet?.isVisible == true }
    guard let sheet = window.attachedSheet, let content = sheet.contentView else { throw SyncFailure.invalid }
    func controls(_ view: NSView) -> [NSControl] {
        view.subviews.compactMap { $0 as? NSControl } + view.subviews.flatMap { controls($0) }
    }
    try checkOrganizationLabels(content)
    let items = controls(content)
    if let account, !items.compactMap({ $0 as? NSTextField }).contains(where: { $0.stringValue.contains(account) }) {
        throw WorkspaceIssue("내보내기 확인창에서 같은 이메일을 쓰는 멤버를 구분할 수 없습니다.")
    }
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
