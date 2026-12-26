import AppKit

@MainActor
func checkOrganizationTree(_ owner: WorkspaceWindow, library: WorkspaceLibrary,
                           teams: [AccountOrganization]) async throws {
    let view = owner.panel.organizations
    let tree = view.tree
    guard let personal = view.groups.first(where: { $0.id == library.profile.personalOrganizationID }),
          let home = view.branch(for: personal), !tree.isExpandable(home), home.reading == nil,
          view.members(in: personal).isEmpty, !view.canChange(personal), view.menu(for: personal) == nil else {
        throw WorkspaceIssue("개인 조직에는 명단을 조회하거나 관리 작업을 표시하지 않아야 합니다.")
    }
    for team in teams {
        guard let branch = view.branch(for: team), tree.isItemExpanded(branch) else {
            throw WorkspaceIssue("조직 관리에 처음 들어갔을 때 모든 팀이 펼쳐지지 않았습니다.")
        }
        await branch.reading?.value
        let row = tree.row(forItem: branch)
        guard row >= 0, row + 1 < tree.numberOfRows, tree.level(forRow: row) == 0,
              tree.level(forRow: row + 1) == 1, view.members(in: team).count == 1,
              let header = tree.view(atColumn: 0, row: row, makeIfNecessary: true),
              header.toolTip == view.title(for: team) + " (1명)",
              let me = view.members(in: team).first, me.userID == library.api.userID,
              view.menu(for: team, member: me) == nil,
              let cell = tree.view(atColumn: 0, row: row + 1, makeIfNecessary: true),
              cell.toolTip?.contains("관리자") == true, cell.toolTip?.contains("나") == true else {
            throw WorkspaceIssue("조직 바로 아래에 내 계정과 관리자 표시가 없습니다.")
        }
    }
    try checkOrganizationLabels(view)

    // Both teams have the same account. Revoking one roster must not affect its other occurrence.
    guard teams.count == 2, let branch = view.branch(for: teams[0]),
          let me = view.members(in: teams[0]).first else { throw SyncFailure.invalid }
    let changed = OrganizationMember(userID: me.userID, email: me.email, role: "member")
    view.show([changed], in: teams[0].id, library: library)
    guard branch.notice.failed, view.members(in: teams[0]).isEmpty, view.menu(for: teams[0]) == nil,
          view.members(in: teams[1]) == [me], view.menu(for: teams[1]) != nil else {
        throw WorkspaceIssue("한 조직의 권한 변경을 다른 조직의 멤버나 메뉴에 적용했습니다.")
    }
    view.reloadMembers(of: teams[0], library: library)
    await branch.reading?.value
    guard view.members(in: teams[0]) == [me], view.canChange(teams[0]) else { throw SyncFailure.invalid }
}

@MainActor
func checkOrganizationLabels(_ view: NSView) throws {
    guard !view.isHidden else { return }
    let labels = [view.toolTip, view.accessibilityLabel(), (view as? NSButton)?.title,
                  (view as? NSTextField)?.stringValue]
    if labels.contains(where: { $0?.contains("워크스페이스") == true }) {
        throw WorkspaceIssue("조직 관리에 워크스페이스 안내가 남았습니다.")
    }
    for child in view.subviews { try checkOrganizationLabels(child) }
}

@MainActor
func checkOrganizationNavigation(_ app: WorkspaceApplication, owner: WorkspaceWindow,
                                 group: AccountOrganization, other: AccountOrganization) async throws {
    let panel = owner.panel
    let view = panel.organizations
    let tree = view.tree
    guard let window = owner.window, let library = app.current, let original = panel.organizationID,
          let branch = view.branch(for: group), let second = view.branch(for: other) else { throw SyncFailure.invalid }
    panel.onExplorerAction?(.organization(other.id))
    defer { panel.onExplorerAction?(.organization(original)) }
    let document = NSMenuItem(title: "새 문서", action: #selector(WorkspaceApplication.newDocumentHere(_:)),
                              keyEquivalent: "n")
    let folder = NSMenuItem(title: "새 폴더", action: #selector(WorkspaceWindow.newWorkspaceFolder(_:)),
                            keyEquivalent: "n")
    guard !owner.validateMenuItem(folder), NSApp.mainWindow !== window || !app.validateMenuItem(document) else {
        throw WorkspaceIssue("다른 조직을 둘러볼 때 현재 공간의 새 문서·폴더 명령이 활성화됐습니다.")
    }
    let row = tree.row(forItem: branch)
    let previous = view.members(in: group)
    guard row >= 0, !previous.isEmpty else { throw SyncFailure.invalid }
    tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    tree.collapseItem(second)
    guard !tree.isItemExpanded(second), tree.isItemExpanded(branch), view.members(in: group) == previous,
          panel.organizationID == other.id else {
        throw WorkspaceIssue("한 조직을 접거나 선택하자 다른 조직의 명단이나 탐색기가 바뀌었습니다.")
    }

    func escape() throws {
        guard let input = panel.search.currentEditor() as? NSTextView else { throw SyncFailure.invalid }
        input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    }
    view.configure(reload: true)
    guard let pending = view.branch(for: group)?.reading else { throw SyncFailure.invalid }
    owner.quickMove(nil)
    owner.quickMove(nil)
    view.show(previous, in: group.id, library: library)
    await pending.value
    guard pending.isCancelled, view.members(in: group).isEmpty else {
        throw WorkspaceIssue("조직 관리를 떠난 뒤 늦게 도착한 명단이 다시 표시됐습니다.")
    }
    try escape()
    await view.branch(for: group)?.reading?.value
    guard owner.visiblePanel == .organizations, view.canChange(group), panel.organizationID == other.id,
          let restored = view.branch(for: other), !tree.isItemExpanded(restored),
          window.firstResponder === owner.editor else {
        throw WorkspaceIssue("빠른 이동을 취소한 뒤 접은 조직과 편집 위치로 돌아오지 못했습니다.")
    }

    owner.toggleNavigation(nil)
    owner.quickMove(nil)
    try escape()
    guard owner.visiblePanel == nil, !owner.temporarilyRevealed, view.members(in: group).isEmpty else {
        throw WorkspaceIssue("접힌 조직 패널에서 잠깐 검색한 뒤 패널이 펼쳐진 채로 남았습니다.")
    }
    owner.toggleNavigation(nil)
    await view.branch(for: group)?.reading?.value
    guard owner.visiblePanel == .organizations, view.canChange(group),
          let folded = view.branch(for: other), !tree.isItemExpanded(folded) else {
        throw WorkspaceIssue("패널을 다시 열자 조직별로 접어 둔 상태가 사라졌습니다.")
    }
    tree.expandItem(folded)
    await folded.reading?.value
    guard view.canChange(other), view.members(in: group) == previous, panel.organizationID == other.id else {
        throw WorkspaceIssue("팀을 다시 펼치자 다른 팀의 명단이나 탐색기가 바뀌었습니다.")
    }
}

@MainActor
func checkOrganizationResize(_ owner: WorkspaceWindow, api: AccountAPI) throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let groups = (0..<32).map { AccountOrganization(id: UUID().uuidString, name: "팀 \($0)", role: "admin") }
    let profile = AccountProfile(userID: api.userID, email: "test@example.invalid",
                                 personalOrganizationID: groups[0].id, organizations: groups)
    let library = try WorkspaceLibrary(api: api, profile: profile, offline: true, applicationSupport: root)
    let panel = NavigationSidebar(name: "창 크기")
    panel.controller = owner
    panel.explorerLibrary = library
    panel.show(.organizations)
    let view = panel.organizations
    let tree = view.tree
    func resize(_ height: CGFloat) {
        panel.setFrameSize(NSSize(width: 220, height: height))
        panel.layoutSubtreeIfNeeded()
    }
    resize(620)
    guard let team = groups.last, let branch = view.branch(for: team),
          !view.create.isEnabled, view.menu(for: team) == nil, branch.reading == nil else {
        throw WorkspaceIssue("오프라인에서 조직 작업이 활성화됐습니다.")
    }
    let row = tree.row(forItem: branch)
    guard row >= 0 else { throw SyncFailure.invalid }
    tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    tree.scrollRowToVisible(row)
    resize(340)
    guard tree.selectedRow == row, tree.visibleRect.intersects(tree.rect(ofRow: row)) else {
        throw WorkspaceIssue("창을 줄이자 관리 중인 조직이 화면에서 사라졌습니다.")
    }
    resize(620)
    tree.scrollRowToVisible(0)
    resize(340)
    guard tree.selectedRow == row, tree.visibleRect.intersects(tree.rect(ofRow: 0)) else {
        throw WorkspaceIssue("다른 조직을 둘러보던 위치가 창 크기에 따라 바뀌었습니다.")
    }
}
