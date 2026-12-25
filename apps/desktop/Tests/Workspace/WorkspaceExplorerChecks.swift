import AppKit

// Uses the disposable login fixture in both local and sync worktree apps.
@MainActor
func checkWorkspaceExplorer(_ application: WorkspaceApplication, first: WorkspaceWindow) async throws {
    await application.operation?.value
    await application.catalogRefresh?.value
    guard let library = application.current, let window = first.window, let original = first.editor,
          let home = first.remoteID, let homeDoc = first.currentID else { throw SyncFailure.invalid }
    let originalText = original.string
    let sidebar = first.sidebar
    let tree = sidebar.tree

    func verifyWindow(_ id: String) throws {
        guard application.windows.count == 1, application.windows.first === first,
              first.window === window, window.isVisible, window.tabGroup == nil,
              first.remoteID == id, first.sidebar === sidebar else {
            throw WorkspaceIssue("탐색기에서 선택한 공간이 기존 편집 창에 열리지 않았습니다.")
        }
    }

    func perform(_ action: WorkspaceExplorerAction) async {
        first.panel.onExplorerAction?(action)
        await application.operation?.value
        await application.catalogRefresh?.value
    }

    func selectDocument(_ id: String, _ document: String) async throws {
        guard let root = explorerRoot(tree, id: id) else { throw WorkspaceIssue("워크스페이스 루트가 없습니다.") }
        if !tree.isItemExpanded(root) { try activateExplorerRow(tree, row: tree.row(forItem: root)) }
        for _ in 0..<200 {
            if let item = root.items[document], tree.row(forItem: item) >= 0 {
                guard first.remoteID != id, root !== sidebar.active, tree.isItemExpanded(sidebar.active) else {
                    throw WorkspaceIssue("미리보기만 펼쳤는데 편집 공간이 바뀌거나 기존 트리가 접혔습니다.")
                }
                try activateExplorerRow(tree, row: tree.row(forItem: item))
                await application.operation?.value
                await application.catalogRefresh?.value
                try verifyWindow(id)
                guard first.currentID == document, sidebar.selection?.id == document else {
                    throw WorkspaceIssue("트리에서 선택한 문서와 편집 중인 문서가 다릅니다.")
                }
                return
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw WorkspaceIssue("공간을 펼쳐도 문서가 보이지 않습니다. " + root.notice.text)
    }

    try verifyWindow(home)
    try await settleExplorerSync(first)
    await perform(.create("두 번째 공간", library.profile.personalOrganizationID))
    guard let second = first.remoteID, second != home, let doc = first.currentID,
          let editor = first.editor, editor.string.isEmpty, first.displayName == "두 번째 공간" else {
        throw WorkspaceIssue("새 워크스페이스의 첫 문서가 열리지 않았습니다.")
    }
    try verifyWindow(second)
    let package = first.store.url
    let previousStore = first.store
    try await settleExplorerSync(first)
    await application.catalogRefresh?.value
    let text = "다른 공간에 쓴 메모"
    editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    let selection = editor.selectedRange()
    // Switch before autosave. The departing store must finish sending the final edit.
    guard window.isDocumentEdited else { throw SyncFailure.invalid }

    // Collapse the previous workspace first, so expanding it must fetch a fresh preview.
    if let root = explorerRoot(tree, id: home), tree.isItemExpanded(root) {
        try activateExplorerRow(tree, row: tree.row(forItem: root))
    }
    try await selectDocument(home, homeDoc)
    for _ in 0..<200 {
        if try previousStore.pendingSync() == nil { break }
        try await Task.sleep(for: .milliseconds(25))
    }
    guard try previousStore.pendingSync() == nil,
          try previousStore.load(doc).rows.first?.content.first?.text == text else {
        throw WorkspaceIssue("전환 직전 입력한 내용이 이전 공간에 저장·전송되지 않았습니다.")
    }
    guard first.editor?.string == originalText else { throw WorkspaceIssue("기본 공간 본문이 바뀌었습니다.") }
    try await selectDocument(second, doc)
    guard first.editor?.string == text, first.editor?.selectedRange() == selection else {
        throw WorkspaceIssue("두 번째 공간의 편집 내용과 선택 위치가 복원되지 않았습니다.")
    }

    guard first.editor === editor else { throw SyncFailure.invalid }
    editor.undo(nil)
    guard editor.string.isEmpty && original.string == originalText else {
        throw WorkspaceIssue("실행 취소가 다른 워크스페이스에 적용되었습니다.")
    }
    editor.redo(nil)
    guard editor.string == text else { throw SyncFailure.invalid }
    try first.saveCurrent()
    try await settleExplorerSync(first)
    await application.catalogRefresh?.value
    guard let remote = library.available.first(where: { $0.id == second }) else { throw SyncFailure.invalid }
    await perform(.rename(remote, "바뀐 이름"))
    guard first.displayName == "바뀐 이름", first.store.url == package,
          explorerRoot(tree, id: second)?.choice?.name == "바뀐 이름",
          let renamed = library.available.first(where: { $0.id == second }) else {
        throw WorkspaceIssue("이름 변경이 탐색기와 편집 창에 함께 반영되지 않았습니다.")
    }

    try await selectDocument(home, homeDoc)
    await perform(.moveToTrash(renamed))
    try verifyWindow(home)
    guard explorerRoot(tree, id: second) == nil, let deleted = library.trash.first(where: { $0.id == second }) else {
        throw WorkspaceIssue("휴지통으로 옮긴 공간이 여전히 탐색기에 있습니다.")
    }
    await perform(.restore(deleted))
    try await selectDocument(second, doc)
    guard first.store.url == package, first.editor?.string == text else {
        throw WorkspaceIssue("복원한 워크스페이스의 사본과 본문을 불러오지 못했습니다.")
    }
    guard let restored = library.available.first(where: { $0.id == second }) else { throw SyncFailure.invalid }
    await perform(.moveToTrash(restored))
    try verifyWindow(home)
    guard first.editor?.string == originalText, explorerRoot(tree, id: second) == nil else {
        throw WorkspaceIssue("활성 공간을 삭제한 후 기본 문서로 돌아오지 못했습니다.")
    }
    print("AppKit 단일 창에서 다중 공간 펼침, 문서 전환, 이름 변경과 휴지통 복원 통과")
}

@MainActor
private func settleExplorerSync(_ owner: WorkspaceWindow) async throws {
    guard WorktreeProfile.current?.isSync == true else { return }
    owner.syncUI.retry()
    for _ in 0..<200 {
        if try owner.store.pendingSync() == nil { return }
        try await Task.sleep(for: .milliseconds(25))
    }
    throw WorkspaceIssue("워크스페이스에 미전송 변경이 남았습니다.")
}

@MainActor
private func explorerRoot(_ tree: SidebarTree, id: String) -> SidebarSpace? {
    for row in 0..<tree.numberOfRows {
        if let root = tree.item(atRow: row) as? SidebarSpace, root.choice?.id == id { return root }
    }
    return nil
}

@MainActor
private func activateExplorerRow(_ tree: SidebarTree, row: Int) throws {
    guard let window = tree.window, row >= 0, row < tree.numberOfRows else { throw SyncFailure.invalid }
    window.contentView?.layoutSubtreeIfNeeded()
    tree.scrollRowToVisible(row)
    let cell = tree.frameOfCell(atColumn: 0, row: row).intersection(tree.visibleRect)
    guard !cell.isEmpty else { throw WorkspaceIssue("트리에서 선택할 항목이 보이지 않습니다.") }
    // The disposable test app may not be the foreground app. Return uses the same action as a row click.
    tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                 windowNumber: window.windowNumber, context: nil, characters: "\r",
                                 charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
    tree.keyDown(with: enter)
}
