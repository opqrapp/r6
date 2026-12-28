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

    func selectDocument(_ id: String, _ document: String, doubleClick: Bool = false) async throws {
        let editor = first.editor
        let current = first.currentID
        guard let root = visibleExplorerSpace(tree, id: id) else { throw WorkspaceIssue("탐색기에 워크스페이스가 보이지 않습니다.") }
        if !tree.isItemExpanded(root) { try activateExplorerRow(tree, row: tree.row(forItem: root)) }
        for _ in 0..<200 {
            if let item = root.items[document], tree.row(forItem: item) >= 0 {
                guard first.remoteID != id, root !== sidebar.active, tree.isItemExpanded(sidebar.active),
                      tree.row(forItem: sidebar.active) >= 0, first.editor === editor, first.currentID == current else {
                    throw WorkspaceIssue("미리보기만 펼쳤는데 편집 공간이 바뀌거나 기존 트리가 접혔습니다.")
                }
                let row = tree.row(forItem: item)
                tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                sidebar.activate(row: row)
                if doubleClick { sidebar.activate(row: row, by: .doubleClick) }
                await application.operation?.value
                await application.catalogRefresh?.value
                if doubleClick {
                    try await eventuallyShared("다른 공간의 문서를 두 번 눌러 일반 탭으로 유지") {
                        first.currentID == document && first.paneLayout.previewTabID == nil
                    }
                }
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
    let team = try await library.api.createOrganization(name: "탐색기 시험")
    await perform(.refresh)
    guard let personal = tree.parent(forItem: sidebar.active) as? SidebarOrganization,
          personal.id == library.profile.personalOrganizationID, tree.isItemExpanded(personal),
          let other = (0..<tree.numberOfRows).compactMap({ tree.item(atRow: $0) as? SidebarOrganization })
            .first(where: { $0.id == team.id }), !tree.isItemExpanded(other) else {
        throw WorkspaceIssue("개인 조직과 새로 만든 빈 조직이 한 트리에 나타나지 않았습니다.")
    }
    let create = sidebar.contextMenu(row: tree.row(forItem: other))
    create.performActionForItem(at: create.indexOfItem(withTitle: "새 워크스페이스…"))
    guard let creating = sidebar.editing, creating.field.stringValue.isEmpty,
          first.currentID == homeDoc, first.remoteID == home, application.operation == nil else {
        throw WorkspaceIssue("이름을 입력하기 전에 새 공간으로 전환했습니다.")
    }
    creating.field.stringValue = "  두 번째 공간  "
    creating.submit()
    await application.operation?.value
    await application.catalogRefresh?.value
    guard sidebar.editing == nil else { throw WorkspaceIssue("워크스페이스 생성이 끝나지 않았습니다.") }
    guard let second = first.remoteID, second != home, let doc = first.currentID,
          tree.parent(forItem: sidebar.active) as? SidebarOrganization === other,
          tree.isItemExpanded(other), tree.isItemExpanded(personal),
          let editor = first.editor, editor.string.isEmpty, first.displayName == "두 번째 공간" else {
        throw WorkspaceIssue("새 워크스페이스의 첫 문서가 열리지 않았습니다.")
    }
    try verifyWindow(second)
    let package = first.store.url
    let previousStore = first.store
    try await settleExplorerSync(first)
    await application.catalogRefresh?.value
    try activateExplorerRow(tree, row: tree.row(forItem: personal))
    guard visibleExplorerSpace(tree, id: home) == nil, first.editor === editor, first.currentID == doc else {
        throw WorkspaceIssue("다른 조직을 접었을 때 현재 문서가 바뀌거나 접은 조직의 공간이 남았습니다.")
    }
    try activateExplorerRow(tree, row: tree.row(forItem: personal))
    guard visibleExplorerSpace(tree, id: home) != nil, tree.isItemExpanded(other),
          first.editor === editor, first.currentID == doc, !first.canAddToSelection else {
        throw WorkspaceIssue("다른 조직을 펼치자 현재 공간이 바뀌거나 조직에 문서를 추가할 수 있게 됐습니다.")
    }
    guard let pane = first.paneLayout.activePane, let kept = first.paneLayout.activeTab?.id else {
        throw SyncFailure.invalid
    }
    let side = try previousStore.create(.document, name: "옆에 둘 자료", parent: nil)
    let draft = try previousStore.create(.document, name: "잠깐 볼 자료", parent: nil)
    try first.refresh()
    window.setContentSize(NSSize(width: 1200, height: 780))
    window.contentView?.layoutSubtreeIfNeeded()
    try first.openInPane(side.id, at: pane, direction: .left)
    guard let left = first.paneLayout.activeGroup, left.id != pane else { throw SyncFailure.invalid }
    first.performPaneAction(.selectTab(kept))
    let split = first.paneLayout.tree
    let text = "다른 공간에 쓴 메모"
    editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    let selection = editor.selectedRange()
    // Select a foreign document before autosave. The hidden tab must finish sending its edit.
    guard window.isDocumentEdited, first.paneLayout.previewTabID == nil else { throw SyncFailure.invalid }

    // Collapse the previous workspace first, so expanding it must fetch a fresh preview.
    if let root = visibleExplorerSpace(tree, id: home), tree.isItemExpanded(root) {
        try activateExplorerRow(tree, row: tree.row(forItem: root))
    }
    try await selectDocument(home, homeDoc)
    guard let preview = first.paneLayout.previewTabID, let homeEditor = first.editor,
          first.paneLayout.activePane == pane, first.paneLayout.activeTab?.id == preview,
          first.paneLayout.tabIDs == [left.active, kept, preview],
          first.paneLayout.tree == split, first.paneLayout.group(left.id) == left,
          first.panes.contents[kept]?.editor === editor else {
        throw WorkspaceIssue("다른 공간의 문서를 미리 볼 때 기존 탭이나 분할 배치가 바뀌었습니다.")
    }
    try await eventuallyShared("숨은 탭에 입력한 본문 저장과 전송") {
        try previousStore.load(doc).rows.first?.content.first?.text == text && previousStore.pendingSync() == nil
    }
    guard homeEditor.string == originalText else { throw WorkspaceIssue("기본 공간 본문이 바뀌었습니다.") }
    try await selectDocument(second, doc)
    guard first.paneLayout.activeTab?.id == kept, first.paneLayout.previewTabID == preview,
          first.paneLayout.tabIDs == [left.active, kept, preview], first.store === previousStore,
          first.editor?.string == text, first.editor?.selectedRange() == selection else {
        throw WorkspaceIssue("두 번째 공간의 편집 내용과 선택 위치가 복원되지 않았습니다.")
    }

    guard first.editor === editor else { throw SyncFailure.invalid }
    editor.undo(nil)
    guard editor.string.isEmpty && homeEditor.string == originalText else {
        throw WorkspaceIssue("실행 취소가 다른 워크스페이스에 적용되었습니다.")
    }
    editor.redo(nil)
    guard editor.string == text else { throw SyncFailure.invalid }
    try first.saveCurrent()
    try await settleExplorerSync(first)
    await application.catalogRefresh?.value
    let rename = sidebar.contextMenu(row: tree.row(forItem: sidebar.active))
    rename.performActionForItem(at: rename.indexOfItem(withTitle: "이름 변경…"))
    guard let renaming = sidebar.editing, renaming.field.stringValue == first.displayName,
          first.editor === editor, application.operation == nil else {
        throw WorkspaceIssue("기존 공간에서 이름을 바꿀 수 없습니다.")
    }
    renaming.field.stringValue = "바뀐 이름"
    renaming.submit()
    await application.operation?.value
    await application.catalogRefresh?.value
    guard sidebar.editing == nil else { throw WorkspaceIssue("워크스페이스 이름 변경이 끝나지 않았습니다.") }
    guard first.displayName == "바뀐 이름", first.store.url == package,
          visibleExplorerSpace(tree, id: second)?.choice?.name == "바뀐 이름",
          let renamed = library.available.first(where: { $0.id == second }) else {
        throw WorkspaceIssue("이름 변경이 탐색기와 편집 창에 함께 반영되지 않았습니다.")
    }

    // Edit the foreign preview, then let its autosave finish while the other space is active.
    first.performPaneAction(.selectTab(preview))
    let homeStore = first.store
    let editedText = "개인 기록"
    homeEditor.insertText(editedText, replacementRange: NSRange(location: 0, length: originalText.utf16.count))
    guard first.remoteID == home, first.paneLayout.previewTabID == nil,
          first.paneLayout.activeTab?.id == preview else {
        throw WorkspaceIssue("다른 공간의 임시 탭을 편집해도 일반 탭으로 남지 않았습니다.")
    }
    first.performPaneAction(.selectTab(kept))
    try await eventuallyShared("개인 공간의 숨은 탭 자동 저장과 전송") {
        try homeStore.load(homeDoc).rows.first?.content.first?.text == editedText && homeStore.pendingSync() == nil
    }
    first.performPaneAction(.selectTab(preview))
    homeEditor.undo(nil)
    guard homeEditor.string == originalText, editor.string == text else { throw SyncFailure.invalid }
    first.performPaneAction(.closeTab(preview))
    try await eventuallyShared("마지막 탭을 닫을 때 저장한 변경 전송") {
        try homeStore.pendingSync() == nil && homeStore.load(homeDoc).rows.first?.content.first?.text == originalText
    }
    try first.openSidebarDocument(draft.id, keepOpen: false)
    guard let temporary = first.paneLayout.previewTabID, temporary != preview,
          first.paneLayout.tabIDs == [left.active, kept, temporary] else {
        throw WorkspaceIssue("활성 패널에서 임시 탭을 열 때 기존 탭이 바뀌었습니다.")
    }
    try await selectDocument(home, homeDoc, doubleClick: true)
    guard let regular = first.paneLayout.activeTab?.id, regular != temporary,
          first.paneLayout.tabIDs == [left.active, kept, regular],
          first.paneLayout.tree == split, first.paneLayout.group(left.id) == left,
          let choice = visibleExplorerSpace(tree, id: second)?.choice else {
        throw WorkspaceIssue("다른 공간 문서를 두 번 누르자 탭이 중복되거나 분할이 바뀌었습니다.")
    }
    first.performPaneAction(.selectTab(kept))
    guard first.editor === editor, first.store === previousStore else { throw SyncFailure.invalid }
    first.performPaneAction(.selectTab(regular))
    guard first.currentID == homeDoc, first.remoteID == home else { throw SyncFailure.invalid }

    await perform(.open(choice))
    try verifyWindow(second)
    guard first.paneLayout.tree == split, first.paneLayout.tabIDs == [left.active, kept] else {
        throw WorkspaceIssue("워크스페이스 열기에서 해당 공간의 탭과 분할만 복원하지 못했습니다.")
    }
    first.performPaneAction(.closeTab(left.active))
    guard first.currentID == doc, first.paneLayout.tabIDs == [kept] else { throw SyncFailure.invalid }

    try await eventuallyShared("기본 공간의 탐색기 목록 다시 읽기") {
        visibleExplorerSpace(tree, id: home)?.items[homeDoc] != nil
    }
    guard let target = visibleExplorerSpace(tree, id: home)?.items[homeDoc] else { throw SyncFailure.invalid }
    let menu = sidebar.contextMenu(row: tree.row(forItem: target))
    let pin = menu.indexOfItem(withTitle: "즐겨찾기에 추가")
    guard pin >= 0, menu.items[pin].isEnabled, first.remoteID == second else {
        throw WorkspaceIssue("다른 조직의 문서를 오른쪽 클릭해도 즐겨찾기에 추가할 수 없습니다.")
    }
    menu.performActionForItem(at: pin)
    await application.operation?.value
    await application.catalogRefresh?.value
    try verifyWindow(home)
    guard first.navigation.pins == [.document(homeDoc)] else {
        throw WorkspaceIssue("오른쪽 클릭한 문서가 해당 조직의 즐겨찾기에 추가되지 않았습니다.")
    }
    first.togglePin(.document(homeDoc))
    try await checkPreviewNameEntry(application, owner: first, destination: second)

    try await checkWorkspaceExplorerFind(application, owner: first, workspace: second, document: doc, text: text)
    try verifyWindow(home)
    try await checkPendingExplorerFind(application, owner: first, workspace: second, document: doc, text: text)
    try verifyWindow(home)
    await perform(.moveToTrash(renamed))
    try verifyWindow(home)
    guard visibleExplorerSpace(tree, id: second) == nil, first.paneLayout.tabs.count == 1,
          first.currentID == homeDoc, let deleted = library.trash.first(where: { $0.id == second }) else {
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
    guard first.editor?.string == originalText, visibleExplorerSpace(tree, id: second) == nil else {
        throw WorkspaceIssue("활성 공간을 삭제한 후 기본 문서로 돌아오지 못했습니다.")
    }
    try await library.api.deleteOrganization(team.id)
    await perform(.refresh)
    guard tree.row(forItem: other) < 0, sidebar.selection?.id == homeDoc else {
        throw WorkspaceIssue("조직을 삭제한 뒤 탐색기 목록이나 현재 문서 선택이 잘못됐습니다.")
    }
    print("AppKit 단일 창에서 여러 조직 펼침, 공간 간 탭·분할 유지, 검색·저장, 이름 변경과 휴지통 복원 통과")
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
func visibleExplorerSpace(_ tree: SidebarTree, id: String) -> SidebarSpace? {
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
