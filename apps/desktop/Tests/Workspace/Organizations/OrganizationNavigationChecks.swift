import AppKit

@MainActor
func checkOrganizationHeader(_ owner: WorkspaceWindow) throws {
    let view = owner.panel.organizations
    owner.window?.contentView?.layoutSubtreeIfNeeded()
    guard let header = view.create.superview as? SidebarPanelHeader,
          header.superview === owner.panelHost(.organizations) else { throw SyncFailure.invalid }
    let originalSize = header.frame.size
    defer { header.setFrameSize(originalSize) }
    header.setFrameSize(NSSize(width: SidebarColumn.minimumWidth, height: SidebarColumn.headerHeight))
    header.layoutSubtreeIfNeeded()
    guard view.sidebarActions.allSatisfy({ $0.superview === header && header.bounds.contains($0.frame) }),
          let slot = view.refresh.superview, slot.superview === header,
          let progress = slot.subviews.compactMap({ $0 as? NSProgressIndicator }).first,
          header.grip.frame.maxX <= slot.frame.minX, slot.frame.maxX <= view.create.frame.minX,
          !view.refresh.isHiddenOrHasHiddenAncestor,
          !view.subviews.contains(where: { $0 is ExplorerHeader }) else {
        throw WorkspaceIssue("새로 고침과 새 조직 버튼이 조직 관리 제목 줄에 함께 표시되지 않습니다.")
    }
    let frame = view.create.frame
    view.setSaving(true)
    defer { view.setSaving(false) }
    header.layoutSubtreeIfNeeded()
    guard view.refresh.isHidden, !view.create.isEnabled, view.create.frame == frame,
          !progress.isHiddenOrHasHiddenAncestor, slot.bounds.contains(progress.frame) else {
        throw WorkspaceIssue("조직 저장 중 새로 고침 자리에 진행 표시가 나타나지 않습니다.")
    }
}

@MainActor
func checkOrganizationTree(_ owner: WorkspaceWindow, library: WorkspaceLibrary,
                           teams: [AccountOrganization]) async throws {
    let view = owner.panel.organizations
    let tree = view.tree
    guard view.create.title.isEmpty, view.create.image != nil, view.create.imagePosition == .imageOnly,
          view.create.toolTip == "새 조직 만들기", view.create.accessibilityLabel() == view.create.toolTip,
          tree.style == .fullWidth, tree.rowHeight == SidebarLayout.rowHeight,
          tree.indentationPerLevel == SidebarLayout.indent else {
        throw WorkspaceIssue("새 조직 버튼이나 조직 명단의 배치가 탐색기와 다릅니다.")
    }
    guard let personal = view.groups.first(where: { $0.id == library.profile.personalOrganizationID }),
          let home = view.branch(for: personal), tree.isExpandable(home), home.reading == nil,
          home.childCount == 1, !home.notice.failed, !view.canManage(personal),
          !view.canChange(personal), view.menu(for: personal) == nil else {
        throw WorkspaceIssue("개인 조직은 내 계정 하나만 읽기 전용으로 표시해야 합니다.")
    }
    for team in [personal] + teams {
        guard let branch = view.branch(for: team), tree.isItemExpanded(branch) else {
            throw WorkspaceIssue("조직 관리에 처음 들어갔을 때 모든 팀이 펼쳐지지 않았습니다.")
        }
        await branch.reading?.value
        let row = tree.row(forItem: branch)
        let memberRow = row + 1
        guard row >= 0, memberRow < tree.numberOfRows, tree.level(forRow: row) == 0,
              tree.level(forRow: memberRow) == 1, tree.numberOfChildren(ofItem: branch) == 1,
              view.members(in: team).count == 1, view.composing == nil,
              let header = tree.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView,
              header.imageView?.image != nil, header.frame.minX == SidebarLayout.leading,
              header.toolTip == view.title(for: team) + " (1명)",
              let me = view.members(in: team).first, me.userID == library.api.userID,
              me.role == "admin", view.menu(for: team, member: me) == nil,
              let cell = tree.view(atColumn: 0, row: memberRow, makeIfNecessary: true) as? NSTableCellView,
              cell.imageView?.image != nil, cell.frame.minX == header.frame.minX + SidebarLayout.indent,
              cell.textField?.stringValue == library.profile.email,
              cell.toolTip?.contains("관리자 · 나") == true else {
            throw WorkspaceIssue("조직 바로 아래에 내 계정과 관리자 표시가 없습니다.")
        }
        for rowView in [header, cell] {
            rowView.layoutSubtreeIfNeeded()
            for case let label as NSTextField in rowView.subviews {
                if rowView === cell && label === cell.textField { continue }
                guard label.frame.width >= label.intrinsicContentSize.width + 4 else {
                    throw WorkspaceIssue("짧은 조직 이름이나 인원·역할 표시가 잘립니다.")
                }
            }
        }
    }
    try checkOrganizationLabels(view)
    try checkOrganizationHeader(owner)
    guard !tree.isHiddenOrHasHiddenAncestor, tree.isItemExpanded(home), view.create.isEnabled,
          !view.refresh.isHidden else {
        throw WorkspaceIssue("조직 저장 후 개인 조직의 명단이나 헤더 버튼이 사라졌습니다.")
    }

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
private func checkOrganizationKeyboard(_ tree: OrganizationTree, team: OrganizationBranch,
                                       home: OrganizationBranch) throws {
    guard let window = tree.window else { throw SyncFailure.invalid }
    let focus = window.firstResponder
    defer { window.makeFirstResponder(focus) }
    func key(_ code: UInt16, _ value: String) throws {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                          windowNumber: window.windowNumber, context: nil, characters: value,
                                          charactersIgnoringModifiers: value, isARepeat: false, keyCode: code)
        else { throw SyncFailure.invalid }
        tree.keyDown(with: event)
    }

    let row = tree.row(forItem: team)
    let personal = tree.row(forItem: home)
    guard row >= 0, personal >= 0, window.makeFirstResponder(tree) else { throw SyncFailure.invalid }
    tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    guard let cell = tree.view(atColumn: 0, row: row, makeIfNecessary: true),
          let menu = cell.subviews.compactMap({ $0 as? WorkspaceButton }).first, !menu.isHidden else {
        throw WorkspaceIssue("키보드로 선택한 팀의 작업 메뉴가 보이지 않습니다.")
    }
    try key(124, "\u{F703}")
    guard tree.selectedRow == row + 1, let first = team.people.first,
          tree.node(at: row + 1) as? OrganizationPerson === first else {
        throw WorkspaceIssue("오른쪽 방향키로 조직의 첫 멤버를 선택하지 못했습니다.")
    }
    try key(123, "\u{F702}")
    guard tree.selectedRow == row else { throw WorkspaceIssue("왼쪽 방향키로 소속 조직에 돌아오지 못했습니다.") }
    tree.activate(row: personal, by: .click)
    tree.activate(row: personal, by: .doubleClick)
    guard !tree.isItemExpanded(home) else { throw WorkspaceIssue("더블클릭으로 개인 조직이 두 번 전환됐습니다.") }
    tree.activate(row: personal, by: .click)
    tree.selectRowIndexes(IndexSet(integer: personal), byExtendingSelection: false)
    try key(125, "\u{F701}")
    guard tree.selectedRow == personal + 1 else { throw SyncFailure.invalid }
    try key(126, "\u{F700}")
    try key(36, "\r")
    guard !tree.isItemExpanded(home), tree.isItemExpanded(team) else {
        throw WorkspaceIssue("Return으로 개인 조직만 접지 못했습니다.")
    }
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
          let home = view.branches.first(where: { $0.personal }),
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
    try checkOrganizationKeyboard(tree, team: branch, home: home)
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
    guard !tree.isItemExpanded(home), let pending = view.branch(for: group)?.reading else { throw SyncFailure.invalid }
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
          let personal = view.branch(for: home.group), !tree.isItemExpanded(personal),
          let folded = view.branch(for: other), !tree.isItemExpanded(folded) else {
        throw WorkspaceIssue("패널을 다시 열자 조직별로 접어 둔 상태가 사라졌습니다.")
    }
    tree.expandItem(personal)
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
          let home = view.branch(for: groups[0]), !tree.isExpandable(home), home.people.isEmpty,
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

    // The account can have a valid session before a verified address is available.
    let unnamed = AccountProfile(userID: api.userID, email: "", personalOrganizationID: home.group.id,
                                 organizations: [home.group])
    let online = try WorkspaceLibrary(api: api, profile: unnamed, offline: false, applicationSupport: root)
    defer { withExtendedLifetime((library, online)) {} }
    panel.explorerLibrary = online
    view.configure()
    guard tree.numberOfRows == 2,
          let cell = tree.view(atColumn: 0, row: 1, makeIfNecessary: true) as? NSTableCellView,
          cell.textField?.stringValue == "사용자 \(api.userID.prefix(8))" else {
        throw WorkspaceIssue("이메일이 없는 개인 조직의 계정 이름을 확인하세요.")
    }
}
