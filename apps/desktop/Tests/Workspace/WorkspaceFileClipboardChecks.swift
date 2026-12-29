import AppKit

@MainActor
func checkWorkspaceFileClipboard(_ directory: URL) throws {
    try checkWorkspaceSidebarTransfers(directory)
    let store = try WorkspaceStore(url: directory.appending(component: "탐색기 파일.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let origin = try store.create(.folder, name: "기획", parent: nil)
    let target = try store.create(.folder, name: "보관", parent: nil)
    let source = directory.appending(component: "초안.txt")
    try Data("제안".utf8).write(to: source)
    let asset = try store.importAsset(source)
    let original = try store.create(.file, name: "초안.txt", parent: origin.id, assetID: asset)
    let other = try store.create(.file, name: "기존.txt", parent: target.id, assetID: asset)
    let doc = try store.create(.document, name: "회의록", parent: nil)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let owner = WorkspaceWindow(store: store)
    owner.connectFileCommands(board: board)
    try owner.start()
    guard let window = owner.window, let editor = owner.editor else { throw SyncFailure.invalid }
    defer { window.close() }
    owner.showPanel(.pins)
    window.contentView?.layoutSubtreeIfNeeded()
    let sidebar = owner.sidebar
    let tree = sidebar.tree
    func select(_ entry: WorkspaceEntry) {
        sidebar.reloadTree(selectID: entry.id)
        precondition(window.makeFirstResponder(tree) && sidebar.selection?.id == entry.id)
    }
    func menu(_ entry: WorkspaceEntry) -> NSMenu {
        let row = tree.row(forItem: sidebar.active.items[entry.id])
        precondition(row >= 0)
        return sidebar.contextMenu(row: row)
    }
    func invoke(_ entry: WorkspaceEntry, _ title: String) {
        let menu = menu(entry)
        guard let item = menu.item(withTitle: title), item.isEnabled else { preconditionFailure(title) }
        menu.performActionForItem(at: menu.index(of: item))
    }
    func originalCell() -> SidebarCell {
        let row = tree.row(forItem: sidebar.active.items[original.id])
        precondition(row >= 0)
        return tree.view(atColumn: 0, row: row, makeIfNecessary: true) as! SidebarCell
    }
    func checkOpacity(_ cell: SidebarCell, _ alpha: CGFloat) {
        precondition(cell.imageView?.alphaValue == alpha && cell.textField?.alphaValue == alpha)
        precondition(cell.alphaValue == 1 && cell.subviews.first { $0 is WorkspaceButton }?.alphaValue == 1)
    }

    let reused = SidebarCell()
    var draft = doc
    draft.visibility = .draft
    reused.show(draft, current: true, cut: true)
    precondition(reused.imageView?.image === PrivateTabIcon.image)
    checkOpacity(reused, 0.5)
    reused.prepareForReuse()
    reused.showOrganization("개인", personal: true)
    checkOpacity(reused, 1)

    let paste = NSMenuItem(title: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    select(original)
    guard let icon = originalCell().imageView?.image else { throw SyncFailure.invalid }
    let tint = originalCell().imageView?.contentTintColor
    checkOpacity(originalCell(), 1)
    precondition(!tree.validateUserInterfaceItem(paste))
    tree.cut(nil)
    checkOpacity(originalCell(), 0.5)
    precondition(originalCell().imageView?.image === icon && originalCell().imageView?.contentTintColor == tint)
    precondition(sidebar.fileStatus.stringValue.contains("이동 대기"))
    precondition(owner.paneEntries[original.id] == original)
    select(other)
    checkOpacity(originalCell(), 0.5)
    precondition(tree.validateUserInterfaceItem(paste))
    let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                  windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                  charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
    tree.keyDown(with: escape)
    checkOpacity(originalCell(), 1)
    precondition(sidebar.selection == other && !tree.validateUserInterfaceItem(paste))
    precondition(owner.paneEntries[original.id] == original)

    select(original)
    tree.copy(nil)
    checkOpacity(originalCell(), 1)
    select(doc)
    precondition(tree.validateUserInterfaceItem(paste))
    sidebar.selectRoot()
    precondition(!tree.validateUserInterfaceItem(paste))
    select(other)
    window.makeFirstResponder(editor)
    precondition(!tree.validateUserInterfaceItem(paste))
    tree.paste(nil)
    precondition(owner.entries.count == 5)
    window.makeFirstResponder(tree)
    tree.paste(nil)
    guard let copy = sidebar.selection else { throw SyncFailure.invalid }
    precondition(copy.id != original.id && copy.parent == target.id && copy.assetID == asset)
    precondition(copy.name == original.name && sidebar.editing == nil && owner.entries.count == 6)
    precondition(owner.paneEntries[other.id] == other && owner.currentID == doc.id && owner.editor === editor)
    precondition(window.firstResponder === tree && tree.validateUserInterfaceItem(paste))

    // Resolve collisions immediately, including a paste from a different row's menu.
    tree.paste(nil)
    precondition(sidebar.editing == nil && window.firstResponder === tree && owner.entries.count == 7)
    precondition(sidebar.selection?.name == "초안 복사.txt" && sidebar.selection?.parent == target.id)
    invoke(other, "이 파일이 있는 폴더에 붙여넣기")
    precondition(sidebar.editing == nil && window.firstResponder === tree && owner.entries.count == 8)
    precondition(sidebar.selection?.name == "초안 복사 2.txt" && sidebar.selection?.parent == target.id)
    precondition(owner.paneEntries[copy.id] == copy && owner.paneEntries[original.id] == original)

    select(original)
    tree.collapseItem(sidebar.active.items[target.id])
    invoke(original, "오려두기")
    invoke(target, "여기에 붙여넣기")
    precondition(tree.isItemExpanded(sidebar.active.items[target.id]) && sidebar.editing == nil)
    precondition(sidebar.selection?.id == original.id && sidebar.selection?.parent == target.id)
    checkOpacity(originalCell(), 1)
    precondition(sidebar.selection?.name == "초안 복사 3.txt" && owner.paneEntries[copy.id] == copy)
    precondition(owner.paneEntries[other.id] == other && !tree.validateUserInterfaceItem(paste))
    precondition(owner.entries.count == 8 && owner.editor === editor && window.firstResponder === tree)

    // A different clipboard owner or revoked grant invalidates any queued operation.
    tree.copy(nil)
    board.clearContents()
    precondition(!tree.validateUserInterfaceItem(paste))
    invoke(other, "복사하기")
    select(origin)
    precondition(tree.validateUserInterfaceItem(paste))
    owner.space.updateAccess(CollaborationAccess(role: .viewer, documentID: nil))
    precondition(!tree.validateUserInterfaceItem(paste) && owner.space.fileClipboard == nil)
    print("파일 행과 폴더 붙여넣기, 선택, 취소, 중복 이름 자동 지정, 클립보드 및 권한 변경 통과")
}
