import AppKit

@MainActor
func checkWorkspaceExplorerMenus() throws {
    let base = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let personal = AccountOrganization(id: UUID().uuidString, name: "개인", role: "admin")
    let team = AccountOrganization(id: UUID().uuidString, name: "제작팀", role: "admin", canManageMembers: true)
    let profile = AccountProfile(userID: UUID().uuidString, email: "test@example.invalid",
                                 personalOrganizationID: personal.id, organizations: [personal, team])
    let api = AccountAPI(server: "localhost", userID: profile.userID, sessionToken: "test")
    let library = try WorkspaceLibrary(api: api, profile: profile, offline: false, applicationSupport: base)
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
    precondition(panel.organizationID == team.id && panel.organizationPicker.title == "공동 · 제작팀")
    let invites = panel.organizationPicker.itemArray.filter { $0.title == "멤버 초대…" }
    precondition(invites.count == 1 && invites[0].isEnabled)
    var event: WorkspaceExplorerAction?
    panel.onExplorerAction = { event = $0 }
    panel.organizationPicker.select(invites[0])
    panel.organizationPicker.sendAction(panel.organizationPicker.action, to: panel)
    guard case .team(.invite(let destination)) = event, destination == team else { preconditionFailure() }
    precondition(panel.organizationPicker.title == "공동 · 제작팀")
    let add = panel.explorerAddMenu().items.map(\.title)
    precondition(add.contains("새 문서…") && add.contains("새 폴더…"))
    precondition(add.suffix(2) == ["새 워크스페이스…", "휴지통…"])
    precondition(panel.validationMessage(for: space.name, organization: team.id, excluding: nil) != nil)
    precondition(panel.validationMessage(for: space.name, organization: personal.id, excluding: nil) == nil)
    let pending = WorkspaceCopy(name: "초안", path: url.path, localID: UUID().uuidString,
                                organizationID: team.id, requestID: UUID().uuidString, remoteID: nil)
    let draft = WorkspaceChoice(id: pending.requestID, name: pending.name, organizationID: team.id,
                                remote: nil, copy: pending, isDefault: false)
    panel.tree.configure(choices: [draft, choice], currentID: space.id, offline: false)
    panel.tree.tree.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    precondition(panel.explorerAddMenu().items.map(\.title) == ["새 워크스페이스…", "휴지통…"])
    let retry = panel.workspaceMenu(for: draft).items
    precondition(retry.first?.title == "등록 다시 시도" && retry.map(\.isEnabled) == [true, false, false])
    panel.tree.selectRoot()
    let menu = panel.workspaceMenu(for: choice)
    precondition(menu.items.map(\.isEnabled) == [true, true, false])

    menu.performActionForItem(at: 0)
    guard case .open(let selected) = event, selected.id == space.id else { preconditionFailure() }
    panel.organizationPicker.selectItem(at: 0)
    panel.organizationPicker.sendAction(panel.organizationPicker.action, to: panel)
    guard case .organization(let id) = event, id == personal.id else { preconditionFailure() }
    panel.configureExplorer(library: library, currentID: space.id)
    precondition(panel.organizationID == personal.id)
    precondition(!panel.organizationPicker.itemTitles.contains("멤버 초대…"))
    precondition(panel.organizationPicker.itemTitles.contains("초대 코드로 참여…"))
    precondition(panel.explorerAddMenu().items.map(\.title) == ["새 워크스페이스…", "휴지통…"])
    panel.refresh.performClick(nil)
    guard case .refresh = event else { preconditionFailure() }

    let offline = try WorkspaceLibrary(api: api, profile: profile, offline: true, applicationSupport: base)
    panel.configureExplorer(library: offline, currentID: space.id)
    precondition(!panel.organizationPicker.itemArray.contains { $0.isEnabled && $0.representedObject is TeamAction })
    precondition(panel.workspaceMenu(for: choice).items.map(\.isEnabled) == [true, false, false])
    precondition(panel.explorerAddMenu().items.prefix(2).allSatisfy { !$0.isEnabled })
}
