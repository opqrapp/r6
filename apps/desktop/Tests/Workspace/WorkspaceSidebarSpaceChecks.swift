import AppKit

@MainActor
func checkSidebarSpaces() {
    let view = WorkspaceSidebar(name: "작업")
    let window = NSWindow(contentRect: view.frame, styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = view
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let tree = view.tree
    let first = WorkspaceChoice(id: "a", name: "작업", organizationID: "org", remote: nil, copy: nil, isDefault: true)
    let second = WorkspaceChoice(id: "b", name: "기록", organizationID: "org", remote: nil, copy: nil, isDefault: false)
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
    var opened: (String, WorkspaceEntry?)?
    view.onExpand = { requested.append($0.id) }
    view.onOpenSpace = { opened = ($0.id, $1) }
    view.onAction = { _, _ in preconditionFailure("비활성 문서에 현재 공간의 동작을 적용했습니다.") }
    view.onWorkspaceMenu = { choice in
        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: choice.name))
        return menu
    }
    view.configure(choices: spaces, currentID: first.id, offline: false)
    view.reload([folder, local], currentID: local.id, selectID: local.id)
    view.layoutSubtreeIfNeeded()
    precondition(tree.numberOfRows == 4 && tree.selectedRow == 2)
    precondition(view.isExpanded(first) && !view.isExpanded(second))
    precondition(tree.level(forRow: 0) == 0 && tree.level(forRow: 1) == 1 && tree.level(forRow: 2) == 2)
    precondition(view.contextMenu(row: 0).item(withTitle: "새 문서…") != nil)
    precondition(view.contextMenu(row: 3).item(withTitle: "새 문서…") == nil)

    view.activate(row: 3, openFile: false)
    precondition(requested == [second.id] && opened == nil)
    view.setPreview([folder, remote], for: second.id)
    view.activate(row: 4, openFile: false)
    precondition(tree.numberOfRows == 6 && view.selection == local)
    view.activate(row: 3, openFile: false)
    view.activate(row: 3, openFile: false)
    view.setPreview([folder, remote], for: second.id)
    precondition(tree.numberOfRows == 6, "미리보기를 다시 읽을 때 폴더가 접혔습니다.")
    tree.selectRowIndexes(IndexSet(integer: 5), byExtendingSelection: false)
    precondition(view.selectedSpace?.id == second.id && view.selection == nil)
    precondition(view.addMenu().item(withTitle: "새 문서…") == nil)
    view.activate(row: 5, openFile: false)
    precondition(opened?.0 == second.id && opened?.1 == remote)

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
    precondition(writer(0) == nil && writer(5) == nil)
    precondition(info.draggingPasteboard.writeObjects([writer(2)!]))
    precondition(!drop(3) && !drop(4))

    view.configure(choices: spaces, currentID: second.id, offline: false)
    view.reload([folder, remote], currentID: remote.id, selectID: remote.id)
    precondition(view.isExpanded(first) && view.isExpanded(second) && tree.numberOfRows == 6)
    precondition(tree.selectedRow == 5 && view.selection == remote && view.selectedSpace == nil)
    precondition(!drop(3), "전환 전에 시작한 드래그를 나중에 열린 공간에서 허용했습니다.")
    view.activate(row: 0, openFile: false)
    view.setPreview([folder, local], for: first.id)
    precondition(!view.isExpanded(first) && tree.numberOfRows == 4)
    view.configure(choices: [], currentID: second.id, offline: false)
    precondition(tree.numberOfRows == 1 && tree.item(atRow: 0) is SidebarNotice)
    precondition(!view.activeSpaceVisible && view.addMenu().items.isEmpty)
    view.configure(choices: spaces, currentID: second.id, offline: true)
    precondition(view.isExpanded(second) && view.selection == remote)
    print("여러 워크스페이스 동시 펼침, 문서 전환, 조직 필터와 드롭 격리 통과")
}
