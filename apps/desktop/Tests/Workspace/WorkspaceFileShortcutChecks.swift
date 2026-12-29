import AppKit

@MainActor
func checkWorkspaceFileShortcutKeys(_ directory: URL) throws {
    let store = try WorkspaceStore(url: directory.appending(component: "탐색기 키.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let origin = try store.create(.folder, name: "기획", parent: nil)
    let target = try store.create(.folder, name: "보관", parent: nil)
    let doc = try store.create(.document, name: "회의록.v1", parent: origin.id)
    let other = try store.create(.document, name: "할 일", parent: target.id)
    let url = directory.appending(component: "첨부.txt")
    try Data("첨부".utf8).write(to: url)
    let file = try store.create(.file, name: url.lastPathComponent, parent: origin.id, assetID: store.importAsset(url))
    try store.prepareDraftFolder()
    guard let drafts = try store.explorerEntries().first(where: { $0.kind == .folder && $0.isPrivateEntry }) else {
        throw SyncFailure.invalid
    }
    let draft = try store.createDraft(name: "작성 중", parent: drafts.id)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let owner = WorkspaceWindow(store: store)
    owner.connectFileCommands(board: board)
    try owner.start()
    guard let window = owner.window else { throw SyncFailure.invalid }
    defer { window.close() }
    owner.showPanel(.pins)
    window.contentView?.layoutSubtreeIfNeeded()
    let sidebar = owner.sidebar
    let tree = sidebar.tree
    let cut = window.shortcutKey(7, "x", .command)
    let copy = window.shortcutKey(8, "c", .command)
    let paste = window.shortcutKey(9, "v", .command)

    func click(_ entry: WorkspaceEntry) {
        guard let item = sidebar.active.items[entry.id] else { preconditionFailure(entry.name) }
        sidebar.expandPath(in: sidebar.active, parent: item.entry.parent)
        let row = tree.row(forItem: item)
        precondition(row >= 0)
        tree.activate(row: row, by: .click)
        precondition(window.firstResponder === tree && tree.numberOfSelectedRows == 1)
        precondition(sidebar.selection?.id == entry.id)
    }

    // Opening a preview must leave the clicked document ready for a file-level shortcut.
    click(other)
    click(doc)
    guard let editor = owner.editor, window.makeFirstResponder(editor) else { throw SyncFailure.invalid }
    editor.insertText("방금 작성한 내용", replacementRange: NSRange(location: NSNotFound, length: 0))
    click(doc)
    _ = tree.performKeyEquivalent(with: window.shortcutKey(8, "c", [.command, .shift]))
    precondition(owner.space.fileClipboard == nil)
    precondition(owner.currentID == doc.id && window.performKeyEquivalent(with: copy))
    click(other)
    precondition(window.performKeyEquivalent(with: paste))
    guard let duplicate = sidebar.selection, duplicate.id != doc.id, duplicate.name == doc.name,
          duplicate.parent == target.id, owner.currentID == other.id, sidebar.editing == nil,
          try store.load(duplicate.id).rows.first?.content.first?.text == "방금 작성한 내용" else {
        throw WorkspaceIssue("개요 문서 단축키 복사에서 선택이나 대상이 달라졌습니다.")
    }
    for title in ["회의록.v1 복사", "회의록.v1 복사 2"] {
        precondition(window.performKeyEquivalent(with: paste))
        precondition(sidebar.editing == nil && window.firstResponder === tree && owner.currentID == other.id)
        precondition(sidebar.selection?.name == title && sidebar.selection?.parent == target.id)
        precondition(owner.paneEntries[duplicate.id] == duplicate)
    }
    click(other)
    precondition(window.performKeyEquivalent(with: cut))
    click(origin)
    precondition(window.performKeyEquivalent(with: paste))
    precondition(sidebar.selection?.id == other.id && sidebar.selection?.parent == origin.id)
    click(other)
    tree.activate(row: tree.selectedRow, by: .doubleClick)
    precondition(owner.editor != nil && window.firstResponder === owner.editor)
    precondition(!tree.performKeyEquivalent(with: copy) && owner.space.fileClipboard == nil)

    click(file)
    precondition(window.performKeyEquivalent(with: copy))
    click(target)
    precondition(window.performKeyEquivalent(with: paste))
    guard let fileCopy = sidebar.selection, fileCopy.parent == target.id, fileCopy.assetID == file.assetID,
          fileCopy.name == file.name, fileCopy.id != file.id else { throw SyncFailure.invalid }
    precondition(window.performKeyEquivalent(with: cut))
    click(origin)
    precondition(window.performKeyEquivalent(with: paste))
    guard let moved = sidebar.selection, moved.id == fileCopy.id, moved.parent == origin.id,
          moved.name == "첨부 복사.txt", sidebar.editing == nil, owner.paneEntries[file.id] == file else {
        throw WorkspaceIssue("이동할 때 같은 이름의 파일을 보존하지 못했습니다.")
    }

    // With a fresh copy pending, the rename field still owns all text and composition commands.
    precondition(window.performKeyEquivalent(with: copy))
    owner.editEntryName(.rename(moved))
    guard let edit = sidebar.editing, let field = edit.field.currentEditor() as? NSTextView,
          window.firstResponder === field else { throw SyncFailure.invalid }
    let change = board.changeCount
    field.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: field.selectedRange())
    for event in [cut, copy, paste] { _ = tree.performKeyEquivalent(with: event) }
    precondition(field.hasMarkedText() && board.changeCount == change && sidebar.editing === edit)
    field.unmarkText()
    edit.cancel()
    precondition(owner.paneEntries[moved.id] == moved && window.firstResponder === tree)

    click(draft)
    precondition(window.performKeyEquivalent(with: cut))
    click(target)
    precondition(window.performKeyEquivalent(with: paste))
    precondition(sidebar.selection?.id == draft.id && sidebar.selection?.parent == target.id)
    precondition(sidebar.selection?.isPrivateEntry == true)
    click(draft)
    precondition(window.performKeyEquivalent(with: copy))
    click(drafts)
    precondition(window.performKeyEquivalent(with: paste))
    guard let privateCopy = sidebar.selection, privateCopy.id != draft.id, privateCopy.name == draft.name,
          privateCopy.isPrivateEntry, privateCopy.parent == drafts.id, sidebar.editing == nil else {
        throw WorkspaceIssue("다른 폴더에 복사한 비공개 문서의 원래 제목이 유지되지 않았습니다.")
    }
    precondition(window.performKeyEquivalent(with: paste))
    precondition(sidebar.selection?.isPrivateEntry == true && sidebar.selection?.parent == drafts.id)
    precondition(sidebar.selection?.id != privateCopy.id && sidebar.selection?.name == "작성 중 복사")
    precondition(sidebar.editing == nil && window.firstResponder === tree)
    click(origin)
    precondition(window.performKeyEquivalent(with: cut))
    click(drafts)
    precondition(window.performKeyEquivalent(with: paste))
    precondition(sidebar.selection?.id == origin.id && sidebar.selection?.parent == drafts.id)
    click(origin)
    precondition(window.performKeyEquivalent(with: cut))
    click(target)
    precondition(window.performKeyEquivalent(with: paste))
    precondition(sidebar.selection?.id == origin.id && sidebar.selection?.parent == target.id)
    print("탐색기 단일 클릭과 ⌘X·⌘C·⌘V, 더블클릭 본문 포커스와 인라인 조합 보호 통과")
}
