import AppKit

@MainActor
func checkSidebarSpaces() {
    let view = WorkspaceSidebar(name: "작업")
    let window = NSWindow(contentRect: view.frame, styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = view
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let tree = view.tree
    let home = AccountOrganization(id: "home", name: "개인", role: "admin")
    let team = AccountOrganization(id: "team", name: "디자인", role: "admin")
    let empty = AccountOrganization(id: "empty", name: "디자인", role: "member")
    let profile = AccountProfile(userID: "user", email: "user@example.invalid", personalOrganizationID: home.id,
                                 organizations: [home, team, empty])
    let first = WorkspaceChoice(id: "a", name: "작업", organizationID: home.id, remote: nil, copy: nil, isDefault: true)
    let published = AccountWorkspace(id: "b", organizationID: team.id, name: "작업", published: true,
                                     canMigrateLocalV2: false)
    let second = WorkspaceChoice(id: "b", name: "작업", organizationID: team.id, remote: published,
                                 copy: nil, isDefault: false)
    let spaces = [first, second]
    // Imported copies can share every entry ID, including parent IDs.
    let folder = WorkspaceEntry(id: "f", parent: nil, name: "자료", kind: .folder)
    let local = WorkspaceEntry(id: "d", parent: "f", name: "작업 문서", kind: .document)
    let remote = WorkspaceEntry(id: "d", parent: "f", name: "기록 문서", kind: .document)
    let model = SidebarSpace()
    model.update([folder, local])
    let node = model.items[local.id]
    var revised = local
    revised.revision = 2
    model.update([revised, folder])
    precondition(model.children[folder.id]?.first === node && node?.entry == revised)
    let moved = WorkspaceEntry(id: local.id, parent: nil, name: "첫 문서", kind: .document)
    model.update([folder, moved])
    precondition(model.children[folder.id] == nil && model.children[nil]?.last === node && node?.entry == moved)
    var requested: [String] = []
    var cancelled: [String] = []
    var command: (String, WorkspaceAction, WorkspaceEntry?)?
    view.onExpand = { requested.append($0.id) }
    view.onCollapse = { cancelled.append($0.id) }
    view.onSpaceAction = { space, action, item, _ in command = (space.id, action, item) }
    view.onAction = { _, _ in preconditionFailure("비활성 문서에 현재 공간의 동작을 적용했습니다.") }
    view.onWorkspaceMenu = { choice in
        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: choice.name))
        return menu
    }
    view.configure(profile: profile, choices: spaces, currentID: first.id, offline: false)
    view.reload([folder, local], currentID: local.id, selectID: local.id)
    view.layoutSubtreeIfNeeded()
    let roots = (0..<tree.numberOfRows).compactMap { tree.item(atRow: $0) as? SidebarOrganization }
    precondition(roots.map(\.id) == [home.id, team.id, empty.id])
    precondition(roots[1].title != roots[2].title && roots[2].spaces.isEmpty)
    precondition(tree.numberOfRows == 6 && tree.selectedRow == 3)
    precondition(view.isExpanded(first) && !view.isExpanded(second))
    precondition((0..<4).map { tree.level(forRow: $0) } == [0, 1, 2, 3])
    precondition(view.contextMenu(row: 0).item(withTitle: "새 문서…") == nil)
    precondition(view.contextMenu(row: 1).item(withTitle: "새 문서…") != nil)

    view.activate(row: 4, openFile: false)
    precondition(tree.item(atRow: 5) as? SidebarSpace === roots[1].spaces.first)
    precondition(requested.isEmpty && view.selection == local)
    view.activate(row: 5, openFile: false)
    precondition(requested == [second.id] && command == nil)
    let inner = WorkspaceEntry(id: "inner", parent: folder.id, name: "2026년", kind: .folder)
    let nested = WorkspaceEntry(id: "nested", parent: inner.id, name: "회의록", kind: .document)
    view.setPreview([folder, inner, nested], for: second.id)
    view.activate(row: 6, openFile: false)
    view.activate(row: 7, openFile: false)
    precondition(tree.numberOfRows == 10 && view.selection == local)

    // Collapsing an organization cancels previews, even if a late response arrives after a refresh.
    view.activate(row: 4, openFile: false)
    precondition(cancelled == [second.id] && !view.isExpanded(second))
    view.configure(profile: profile, choices: spaces, currentID: first.id, offline: false)
    view.setPreview([folder, remote], for: second.id)
    precondition(tree.numberOfRows == 6 && roots[1].spaces[0].items.isEmpty)
    view.activate(row: 4, openFile: true)
    precondition(requested == [second.id, second.id])
    view.setPreview([folder, inner, nested], for: second.id)
    precondition((tree.item(atRow: 8) as? SidebarItem)?.entry == nested, "조직을 다시 펼칠 때 하위 폴더가 접혔습니다.")
    view.activate(row: 5, openFile: false)
    view.activate(row: 5, openFile: false)
    view.setPreview([folder, remote], for: second.id)
    precondition(tree.numberOfRows == 9, "미리보기를 다시 읽을 때 폴더가 접혔습니다.")
    view.reload([folder, local], currentID: local.id, selectID: nil)
    view.reload([folder, local], currentID: local.id, selectID: local.id)
    view.configure(profile: profile, choices: spaces, currentID: first.id, offline: false)
    precondition(requested == [second.id, second.id, second.id], "이미 불러온 공간을 다시 요청했습니다.")
    let add = view.contextMenu(row: 6)
    add.performActionForItem(at: add.indexOfItem(withTitle: "새 문서…"))
    precondition(command?.0 == second.id && command?.1 == .newDocument && command?.2 == folder)
    precondition(view.selection == local && view.activeSpaceID == first.id)
    tree.selectRowIndexes(IndexSet(integer: 7), byExtendingSelection: false)
    precondition(view.selectedSpace?.id == second.id && view.selection == nil)
    precondition(view.contextMenu(row: 7).item(withTitle: "새 문서…") == nil)
    view.activate(row: 7, openFile: false)
    precondition(command?.0 == second.id && command?.1 == .open && command?.2 == remote)

    view.onMove = { _, _ in preconditionFailure("다른 공간으로 이동했습니다.") }
    let info = SidebarDrag()
    info.draggingSource = tree
    info.draggingDestinationWindow = window
    defer { info.draggingPasteboard.releaseGlobally() }
    func writer(_ row: Int) -> NSPasteboardWriting? {
        view.outlineView(tree, pasteboardWriterForItem: tree.item(atRow: row)!)
    }
    func drop(_ row: Int) -> Bool {
        view.outlineView(tree, acceptDrop: info, item: tree.item(atRow: row), childIndex: NSOutlineViewDropOnItemIndex)
    }
    precondition(writer(0) == nil && writer(1) == nil && writer(7) == nil)
    precondition(info.draggingPasteboard.writeObjects([writer(3)!]))
    precondition(!drop(0) && !drop(4) && !drop(5) && !drop(6))

    view.configure(profile: profile, choices: spaces, currentID: second.id, offline: false)
    view.reload([folder, remote], currentID: remote.id, selectID: remote.id)
    precondition(view.isExpanded(first) && view.isExpanded(second) && tree.numberOfRows == 9)
    precondition(tree.selectedRow == 7 && view.selection == remote && view.selectedSpace == nil)
    precondition(!drop(5), "전환 전에 시작한 드래그를 나중에 열린 공간에서 허용했습니다.")
    view.revealOrganization(empty.id)
    precondition(view.selectedOrganizationID == empty.id && view.selection == nil && view.activeSpaceID == second.id)
    precondition((tree.item(atRow: 9) as? SidebarNotice)?.text == "워크스페이스가 없습니다.")
    view.activate(row: 4, openFile: false)
    view.reload([folder, remote], currentID: remote.id, selectID: nil)
    precondition(!view.isExpanded(second) && view.isExpanded(first))
    view.reload([folder, remote], currentID: remote.id, selectID: remote.id)
    precondition(view.selection == remote && view.isExpanded(second) && view.selectedOrganizationID == nil)
    view.activate(row: 0, openFile: false)
    view.setPreview([folder, local], for: first.id)
    precondition(!view.isExpanded(first) && tree.numberOfRows == 7)
    view.configure(profile: profile, choices: [], currentID: second.id, offline: true)
    precondition(!view.activeSpaceVisible && view.contextMenu(row: -1).items.isEmpty)
    precondition((tree.item(atRow: 2) as? SidebarNotice)?.text == "저장된 워크스페이스가 없습니다.")
    view.configure(profile: profile, choices: spaces, currentID: second.id, offline: true)
    precondition(view.isExpanded(second) && view.selection == remote)
    print("여러 조직의 동시 펼침, 미리보기 취소와 복원, 문서 전환과 드롭 격리 통과")
}
