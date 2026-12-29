import AppKit

@MainActor
func checkWorkspaceSidebarTransfers(_ directory: URL) throws {
    let store = try WorkspaceStore(url: directory.appending(component: "공간 이동.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let localFolder = try store.create(.folder, name: "자료", parent: nil)
    let first = try store.create(.document, name: "출시안", parent: nil)
    let second = try store.create(.document, name: "가격표", parent: nil)
    let home = AccountOrganization(id: "home", name: "개인", role: "admin")
    let team = AccountOrganization(id: "team", name: "구름 팀", role: "member")
    let profile = AccountProfile(userID: "user", email: "user@example.invalid", personalOrganizationID: home.id,
                                 organizations: [home, team])
    func choice(_ organization: AccountOrganization, role: CollaborationRole) -> WorkspaceChoice {
        let id = organization.id + "-space"
        let remote = AccountWorkspace(id: id, organizationID: organization.id, name: "제품", published: true,
                                      canMigrateLocalV2: false, role: role, inherited: role == .editor)
        return WorkspaceChoice(id: id, name: remote.name, organizationID: organization.id, remote: remote,
                               copy: nil, isDefault: false)
    }
    let source = choice(home, role: .owner)
    let target = choice(team, role: .editor)
    let owner = WorkspaceWindow(store: store)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    owner.connectFileCommands(board: board)
    try owner.start()
    guard let window = owner.window else { throw SyncFailure.invalid }
    defer { window.close() }
    owner.showPanel(.pins)
    window.contentView?.layoutSubtreeIfNeeded()
    let view = owner.sidebar
    let tree = view.tree
    let editor = owner.editor
    view.configure(profile: profile, choices: [source, target], currentID: source.id, offline: false)
    view.reload(owner.entries, currentID: owner.currentID, selectID: first.id)
    guard let remote = view.spaces[target.id], let local = view.spaces[source.id],
          let root = view.roots.last else { throw SyncFailure.invalid }
    tree.expandItem(root)
    tree.expandItem(remote)
    // Imported workspaces can have matching folder and document IDs.
    let other = WorkspaceEntry(id: first.id, parent: localFolder.id, name: "다른 문서", kind: .document)
    view.setPreview([localFolder, other], for: target.id)
    tree.expandItem(remote.items[localFolder.id])
    let docs = [first, second].compactMap { local.items[$0.id] }
    guard let folder = remote.items[localFolder.id], let child = remote.items[other.id],
          let currentFolder = local.items[localFolder.id] else { throw SyncFailure.invalid }
    func select(_ nodes: [Any]) {
        view.restoreSelection(nodes)
        precondition(tree.numberOfSelectedRows == nodes.count && window.makeFirstResponder(tree))
    }
    var requests: [SidebarTransfer] = []
    var finish: ((Bool) -> Void)?
    view.onTransfer = { request, completion in
        requests.append(request)
        finish = completion
    }

    select(docs)
    view.reloadTree(selectID: nil)
    precondition(tree.numberOfSelectedRows == 2 && tree.fileCommand(.cut))
    select([currentFolder])
    precondition(!tree.fileCommand(.paste), "다중 선택 일부만 같은 공간에 붙여넣으면 안 됩니다.")
    select([root])
    precondition(!tree.fileCommand(.paste))
    select([folder])
    precondition(tree.fileCommand(.paste) && requests.count == 1)
    let request = requests[0]
    precondition(request.source === local && request.target === remote && request.folder == localFolder && request.move)
    precondition(Set(request.entries.map(\.id)) == [first.id, second.id])
    precondition(!tree.fileCommand(.paste), "확인 중 재실행을 막아야 합니다.")
    tree.deselectAll(nil)
    window.makeFirstResponder(editor)
    finish?(false)
    precondition(window.firstResponder === tree && tree.selectedRow == tree.row(forItem: folder))
    precondition(tree.fileCommand(.paste) && requests.count == 2)
    finish?(true)
    precondition(!tree.fileCommand(.paste))

    // A menu targets its clicked row, even when a different space is selected.
    select([docs[0]])
    func invoke(_ node: Any, _ title: String) {
        let menu = view.contextMenu(row: tree.row(forItem: node))
        let index = menu.indexOfItem(withTitle: title)
        precondition(index >= 0 && menu.items[index].isEnabled)
        menu.performActionForItem(at: index)
    }
    invoke(child, "복사하기")
    tree.collapseItem(remote)
    invoke(local, "여기에 붙여넣기")
    precondition(requests.count == 3 && requests[2].entries == [other] && !requests[2].move)
    precondition(requests[2].source === remote && requests[2].target === local && requests[2].folder == nil)
    finish?(true)
    precondition(tree.fileCommand(.paste, execute: false))
    board.clearContents()
    precondition(!tree.fileCommand(.paste))

    let info = SidebarDrag()
    info.draggingSource = tree
    info.draggingDestinationWindow = window
    defer { info.draggingPasteboard.releaseGlobally() }
    // AppKit can query either column off the main thread when starting a multi-item drag.
    let flipped: KeyPath<SidebarColumn, Bool> & Sendable = \.isFlipped
    precondition(owner.dock.left[keyPath: flipped] && owner.panel[keyPath: flipped])
    select(docs)
    let writers = docs.compactMap { view.outlineView(tree, pasteboardWriterForItem: $0) }
    precondition(writers.count == 2 && info.draggingPasteboard.writeObjects(writers))
    func drop(_ node: Any) -> Bool {
        view.outlineView(tree, acceptDrop: info, item: node, childIndex: NSOutlineViewDropOnItemIndex)
    }
    precondition(!drop(root) && !drop(currentFolder) && drop(remote))
    precondition(requests.count == 4 && requests[3].entries.count == 2 && requests[3].folder == nil)
    tree.deselectAll(nil)
    finish?(false)
    precondition(tree.numberOfSelectedRows == 2)
    let added = WorkspaceEntry(id: second.id, parent: localFolder.id, name: "견적.pdf", kind: .file)
    view.selectTransferredEntries([other.id, added.id], in: target.id, entries: [localFolder, other, added])
    precondition(tree.numberOfSelectedRows == 2 && owner.editor === editor && view.active === local)
    precondition(tree.selectedRowIndexes.allSatisfy { (tree.node(at: $0) as? SidebarItem)?.space === remote })
    // Exercise AppKit's validation step as well as acceptance. Dragging over a
    // folder edge must target the folder, not the proposed insertion index.
    guard let destination = remote.items[localFolder.id], let sibling = remote.items[added.id] else {
        throw SyncFailure.invalid
    }
    func hover(_ node: SidebarItem) -> NSDragOperation {
        let row = tree.row(forItem: node)
        tree.scrollRowToVisible(row)
        let frame = tree.rect(ofRow: row)
        info.draggingLocation = tree.convert(NSPoint(x: tree.visibleRect.midX, y: frame.minY + 1), to: nil)
        return view.outlineView(tree, validateDrop: info, proposedItem: remote, proposedChildIndex: 0)
    }
    select(docs)
    tree.fileDrag = (info.draggingSequenceNumber, view.active, SidebarFileDrag(docs))
    info.draggingPasteboard.clearContents()
    tree.deselectAll(nil)
    precondition(hover(destination) == .move && drop(destination))
    precondition(requests.count == 5 && requests[4].move && requests[4].folder == localFolder)
    precondition(requests[4].entries.map(\.id) == [first.id, second.id])
    finish?(false)
    info.draggingSourceOperationMask = .copy
    precondition(hover(sibling) == .copy && drop(destination))
    precondition(requests.count == 6 && !requests[5].move && requests[5].folder == localFolder)
    finish?(false)
    tree.fileDrag = (info.draggingSequenceNumber + 1, view.active, SidebarFileDrag(docs))
    precondition(hover(destination).isEmpty && !drop(destination))
    tree.fileDrag = (info.draggingSequenceNumber, view.active, SidebarFileDrag([sibling]))
    info.draggingSourceOperationMask = .move
    precondition(hover(currentFolder) == .move && drop(currentFolder))
    precondition(requests.count == 7 && requests[6].source === remote && requests[6].entries == [added])
    finish?(false)
    tree.fileDrag = (info.draggingSequenceNumber, view.active, SidebarFileDrag(docs))
    defer { tree.fileDrag = nil }
    select([docs[0], remote.items[added.id]!])
    precondition(!tree.fileCommand(.copy))
    view.configure(profile: profile, choices: [source, choice(team, role: .viewer)], currentID: source.id, offline: false)
    select(docs)
    precondition(!drop(remote) && requests.count == 7)
    print("워크스페이스 간 선택·드롭·붙여넣기와 취소 후 포커스 복원 통과")
}
