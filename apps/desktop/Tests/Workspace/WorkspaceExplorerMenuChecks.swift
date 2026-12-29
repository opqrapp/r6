import AppKit

@MainActor
func checkWorkspaceExplorerMenus() throws {
    let base = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let personal = AccountOrganization(id: UUID().uuidString, name: "개인", role: "admin")
    let team = AccountOrganization(id: UUID().uuidString, name: "제작팀", role: "admin")
    let profile = AccountProfile(userID: UUID().uuidString, email: "test@example.invalid",
                                 personalOrganizationID: personal.id, organizations: [personal, team])
    let api = AccountAPI(server: "localhost", userID: profile.userID, sessionToken: "test")
    let another = AccountOrganization(id: UUID().uuidString, name: team.name, role: "member")
    let duplicate = AccountProfile(userID: profile.userID, email: profile.email,
                                   personalOrganizationID: personal.id, organizations: [personal, team, another])
    precondition(duplicate.organizationTitle(team) != duplicate.organizationTitle(another))
    precondition(duplicate.organizationTitle(personal) == personal.name)
    try checkOrganizationTitles(profile, personal: personal)
    let library = try WorkspaceLibrary(api: api, profile: profile, offline: false, applicationSupport: base)
    for (mark, count) in [("\u{0344}", 16), ("\u{0301}", 32)] {
        let title = "나" + String(repeating: mark, count: count)
        let path = try library.destination(title)
        precondition(WorkspaceLibrary.isValidName(title) && path.lastPathComponent == "워크스페이스.r6workspace")
        _ = try WorkspaceStore(url: path, create: true)
        let shorter = try library.destination(String(title.unicodeScalars.dropLast()))
        precondition(shorter.lastPathComponent != path.lastPathComponent)
    }
    let space = AccountWorkspace(id: UUID().uuidString, organizationID: team.id, name: "자료", published: true,
                                 canMigrateLocalV2: false, revision: 0, deleted: false, isDefault: true, canManage: true)
    let url = try library.destination(space.name)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    let copy = WorkspaceCopy(name: space.name, path: url.path, localID: UUID().uuidString,
                             organizationID: team.id, requestID: UUID().uuidString, remoteID: space.id)
    try library.remember(copy)
    let choice = WorkspaceChoice(id: space.id, name: space.name, organizationID: team.id,
                                 remote: space, copy: copy, isDefault: true)
    let panel = NavigationSidebar(name: space.name)
    panel.configureExplorer(library: library, currentID: space.id)
    panel.updateName("바뀐 이름")
    precondition(panel.organizationID == team.id && panel.activeOrganizationID == team.id)
    precondition(!panel.subviews.contains { $0 is NSPopUpButton || $0.toolTip == "항목 추가" })
    precondition(panel.tree.superview === panel && !panel.refresh.isHidden && panel.locate.image != nil)
    precondition(panel.validationMessage(for: space.name, organization: team.id, excluding: nil) != nil)
    precondition(panel.validationMessage(for: space.name, organization: personal.id, excluding: nil) == nil)
    for title in [".\u{301}팀", "작업:\u{20DD}기록", "날짜/\u{301}항목", "문서\\\u{FE0F}팀"] {
        precondition((try? AccountAPI.organizationName(title)) == nil)
        precondition(panel.validationMessage(for: title, organization: team.id, excluding: nil) != nil)
        let destination = try library.destination(title)
        precondition(destination.lastPathComponent == "워크스페이스.r6workspace")
    }
    let composed = try AccountAPI.organizationName("  기록. Cafe\u{301}  ")
    precondition(composed.utf8.elementsEqual("기록. Café".utf8))
    for count in [31, 32, 45] {
        let exact = try AccountAPI.organizationName("A" + String(repeating: "\u{0344}", count: count))
        let expected = "Ä\u{301}" + String(repeating: "\u{308}\u{301}", count: count - 1)
        precondition(exact.utf8.elementsEqual(expected.utf8))
    }
    let tooLong = "A" + String(repeating: "\u{0344}", count: 46)
    precondition((try? AccountAPI.organizationName(tooLong)) == nil)
    precondition(panel.validationMessage(for: composed, organization: team.id, excluding: nil) == nil)
    let pending = WorkspaceCopy(name: "초안", path: url.path, localID: UUID().uuidString,
                                organizationID: team.id, requestID: UUID().uuidString, remoteID: nil)
    let draft = WorkspaceChoice(id: pending.requestID, name: pending.name, organizationID: team.id,
                                remote: nil, copy: pending, isDefault: false)
    panel.tree.configure(profile: profile, choices: [draft, choice], currentID: space.id, offline: false)
    let tree = panel.tree.tree
    // An empty organization's menu must ignore the active workspace and the organization panel's selection.
    guard let home = (0..<tree.numberOfRows).first(where: {
        (tree.item(atRow: $0) as? SidebarOrganization)?.id == personal.id
    }) else { throw WorkspaceIssue("빈 조직을 탐색기에서 찾을 수 없습니다.") }
    let actions = panel.tree.contextMenu(row: home).items
    precondition(actions.map(\.title) == ["새 워크스페이스…", "휴지통…"])
    precondition(actions.allSatisfy { $0.isEnabled && $0.representedObject as? String == personal.id })
    precondition(panel.organizationID == team.id && panel.tree.activeSpaceID == space.id)
    let retry = panel.workspaceMenu(for: draft).items
    precondition(retry.first?.title == "등록 다시 시도" && retry.map(\.isEnabled) == [true, false, false])
    let menu = panel.workspaceMenu(for: choice)
    precondition(menu.items.map(\.isEnabled) == [true, true, false])

    checkTransferApprovalMenu(panel, space: space, personal: personal, library: library)
    try checkInlineWorkspaceMenus(panel, choice: choice, library: library)

    var event: WorkspaceExplorerAction?
    panel.onExplorerAction = { event = $0 }
    menu.performActionForItem(at: 0)
    guard case .open(let selected) = event, selected.id == space.id else { preconditionFailure() }
    panel.refresh.performClick(nil)
    guard case .refresh = event else { preconditionFailure() }

    let offline = try WorkspaceLibrary(api: api, profile: profile, offline: true, applicationSupport: base)
    panel.configureExplorer(library: offline, currentID: space.id)
    precondition(panel.workspaceMenu(for: choice).items.map(\.isEnabled) == [true, false, false])
    precondition(panel.tree.contextMenu(row: home).items.prefix(2).map(\.isEnabled) == [false, false])
    try checkOrganizationWorkspaceAccess(library, in: base, previous: choice)
}

private func checkOrganizationTitles(_ profile: AccountProfile, personal: AccountOrganization) throws {
    func group(_ prefix: String, _ name: String) -> AccountOrganization {
        AccountOrganization(id: prefix + "-0000-4000-8000-000000000000", name: name, role: "member")
    }
    let long = try AccountAPI.organizationName(String(repeating: "팀", count: 60))
    let groups = [personal, group("ABCDEF01", "연구회"), group("ABCDEF11", "연구회"),
                  group("12345678", "연구회 · ABCDEF0"), group("22345678", "개인"), group("32345678", "개인 (나)"),
                  group("42345678", long), group("52345678", long)]
    func titles(_ list: [AccountOrganization]) -> [String] {
        let account = AccountProfile(userID: profile.userID, email: profile.email,
                                     personalOrganizationID: personal.id, organizations: list)
        return groups.map(account.organizationTitle)
    }
    let labels = titles(groups)
    precondition(labels == titles(groups.reversed()) && Set(labels).count == groups.count)
    precondition(labels[1] == "ABCDEF0 / 연구회" && labels[2] == "연구회 · ABCDEF1")
    precondition(labels[3] == groups[3].name && labels[5] == groups[5].name)
    precondition(labels[6] == long + " · 423456")
}

@MainActor
private func checkOrganizationWorkspaceAccess(_ owner: WorkspaceLibrary, in root: URL,
                                              previous: WorkspaceChoice) throws {
    guard let personal = owner.profile.managedOrganization(owner.profile.personalOrganizationID),
          let group = owner.profile.managedOrganization(previous.organizationID),
          var copy = previous.copy, var workspace = previous.remote else { throw SyncFailure.invalid }
    func library(_ role: String, offline: Bool) throws -> WorkspaceLibrary {
        let membership = AccountOrganization(id: group.id, name: group.name, role: role)
        let profile = AccountProfile(userID: owner.api.userID, email: owner.profile.email,
                                     personalOrganizationID: personal.id, organizations: [personal, membership])
        return try WorkspaceLibrary(api: owner.api, profile: profile, offline: offline, applicationSupport: root)
    }

    let member = try library("member", offline: false)
    precondition(member.copies.isEmpty && member.profile.managedOrganization(group.id) == nil)
    do {
        _ = try member.binding(for: workspace)
        preconditionFailure("멤버가 이전 관리자 권한으로 공간을 열 수 없습니다.")
    } catch AccountError.notFound {}
    workspace.role = .editor
    workspace.inherited = true
    workspace.canManage = false
    copy.access = workspace.access
    try member.remember(copy)
    let binding = try member.binding(for: workspace)
    let offline = try library("member", offline: true)
    guard let choice = offline.choices.first, choice.id == previous.id, choice.sharedAccess == nil,
          let access = offline.access(for: binding, at: copy.url), access.canOrganize, !access.isDirectShare else {
        throw WorkspaceIssue("조직 멤버의 편집 권한과 직접 공유를 구분하지 못했습니다.")
    }
    let panel = NavigationSidebar(name: workspace.name)
    panel.configureExplorer(library: member, currentID: workspace.id)
    precondition(panel.organizationID == group.id && panel.sharingMenu(member).items.isEmpty)
    precondition(panel.organizationMenu(for: group.id).items.isEmpty)
    precondition(panel.organizationMenu(for: personal.id).items.map(\.isEnabled) == [true, true])
    precondition(panel.workspaceMenu(for: previous).items.map(\.isEnabled) == [true, false, false])

    let inherited = WorkspaceChoice(id: workspace.id, name: workspace.name, organizationID: group.id,
                                     remote: workspace, copy: copy, isDefault: true)
    let expected: TransferReviewer? = WorktreeProfile.current?.isSync == false ? nil : .requester
    precondition(panel.transferReviewer(for: inherited, library: member) == expected)
    var external = workspace
    external.inherited = false
    let directChoice = WorkspaceChoice(id: workspace.id, name: workspace.name, organizationID: group.id,
                                       remote: external, copy: nil, isDefault: false)
    precondition(panel.transferReviewer(for: directChoice, library: member) == nil)

    // A direct share from the same organization cannot restore the earlier membership.
    let guest = try library("guest", offline: true)
    precondition(guest.choices.isEmpty)
    do {
        _ = try guest.binding(for: workspace)
        preconditionFailure("직접 공유로 조직의 전체 자료를 열 수 없습니다.")
    } catch AccountError.notFound {}
    let direct = CollaborationAccess(role: .editor, documentID: nil)
    try member.changeAccess(direct, for: workspace.id)
    precondition(member.choices.isEmpty)
    let shared = try library("guest", offline: true)
    panel.configureExplorer(library: shared, currentID: workspace.id)
    precondition(panel.transferReviewer(for: inherited, library: shared) == nil)
    precondition(panel.organizationMenu(for: group.id).items.isEmpty)
    precondition(shared.choices.first?.sharedAccess == direct)
    precondition(panel.sharingMenu(shared).items.contains { $0.title.contains(workspace.name) })
    print("조직 멤버의 공간 편집·관리 제한과 직접 공유 사본의 권한 분리 통과")
}

@MainActor
private func checkTransferApprovalMenu(_ panel: NavigationSidebar, space: AccountWorkspace,
                                       personal: AccountOrganization, library: WorkspaceLibrary) {
    func choice(_ workspace: AccountWorkspace) -> WorkspaceChoice {
        WorkspaceChoice(id: workspace.id, name: workspace.name, organizationID: workspace.organizationID,
                        remote: workspace, copy: nil, isDefault: false)
    }
    var admin = space
    admin.role = .owner
    let menu = panel.workspaceMenu(for: choice(admin))
    let item = menu.item(withTitle: "이동·복사 요청…")
    if WorktreeProfile.current?.isSync == false {
        precondition(item == nil)
        return
    }
    precondition(item?.isEnabled == true && (item?.representedObject as? WorkspaceChoice)?.id == space.id)
    precondition(panel.transferReviewer(for: choice(admin), library: library) == .administrator)
    let home = AccountWorkspace(id: UUID().uuidString, organizationID: personal.id, name: "내 문서",
                                published: true, canMigrateLocalV2: false, canManage: true, role: .owner)
    precondition(panel.workspaceMenu(for: choice(home)).item(withTitle: "이동·복사 요청…") == nil)
}
