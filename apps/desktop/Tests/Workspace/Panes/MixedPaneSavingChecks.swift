import AppKit

@MainActor
func checkMixedPaneSaving() async throws {
    let files = FileManager.default
    let url = files.temporaryDirectory.appending(component: UUID().uuidString)
    try files.createDirectory(at: url, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: url) }
    let a = try WorkspaceStore(url: url.appending(component: "A"), create: true)
    let b = try WorkspaceStore(url: url.appending(component: "B"), create: true)
    defer {
        clearNavigationHistory(a)
        clearNavigationHistory(b)
    }

    // A document ID is only unique within its original workspace.
    let note = try a.create(.document, name: "회의록", parent: nil)
    try b.localWrite { edits in edits.append(try b.insert(note, rows: nil)) }
    let owner = WorkspaceWindow(store: a)
    defer { owner.close() }
    try owner.start()
    try owner.openDocument(note.id)
    let first = owner.current!
    let firstTab = owner.paneLayout.activeTab!.id
    let other = PaneWorkspace(store: b)
    try owner.openDocument(note.id, in: other, preview: true)
    let second = owner.current!
    let secondTab = owner.paneLayout.activeTab!.id
    precondition(first !== second && secondTab != firstTab && owner.store === b)

    // Both saves resolve while A is active. Only B's transaction fails.
    b.beforeAutosaveCommit = { throw WorkspaceStoreError.conflict }
    let here = NSRange(location: NSNotFound, length: 0)
    second.editor.insertText("예산", replacementRange: here)
    let failed = other.saves.tasks[note.id]!
    owner.activateTab(firstTab)
    precondition(owner.current === first && owner.store === a && owner.paneLayout.previewTabID == nil)
    first.editor.insertText("일정", replacementRange: here)
    let saved = owner.saves.tasks[note.id]!
    await failed.value
    await saved.value
    b.beforeAutosaveCommit = nil
    precondition(owner.current === first && !first.dirty && second.dirty)
    precondition(owner.saves.failures.isEmpty && other.saves.failures[note.id] != nil)
    precondition(owner.paneView.tabs[firstTab]?.toolTip?.contains("저장 실패") == false)
    precondition(owner.paneView.tabs[secondTab]?.toolTip?.contains("저장 실패") == true)
    precondition(owner.paneView.toolbar.list.toolTip?.contains("저장 실패") == true)

    var results = [FindItem]()
    owner.startFinding { items, _ in results = items }
    try await waitForFind { !owner.finding.isLoading }
    owner.stopFinding()
    precondition(results.filter { $0.id.workspaceID == a.id }.map(\.text) == ["일정"])
    precondition(results.filter { $0.id.workspaceID == b.id }.map(\.text) == ["예산"])

    try owner.saveAll()
    precondition(owner.current === first && !second.dirty && other.saves.failures.isEmpty)
    precondition(owner.paneView.toolbar.list.toolTip?.contains("저장 실패") == false)
    let storedA = try a.load(note.id)
    let storedB = try b.load(note.id)
    precondition(storedA.rows.first?.content.first?.text == "일정")
    precondition(storedB.rows.first?.content.first?.text == "예산")
    precondition(other.entries.first?.revision == storedB.revision)

    // Split the foreign tab, then revisit it from the original workspace in the same pane.
    owner.window?.setContentSize(CGSize(width: 1_240, height: 760))
    owner.window?.contentView?.layoutSubtreeIfNeeded()
    owner.activateTab(secondTab)
    let left = owner.paneLayout.activePane!
    let original = second.editor
    owner.performPaneAction(.split(left, .right))
    let copy = owner.paneLayout.activeTab!.id
    let duplicate = owner.editor!
    precondition(copy != secondTab && duplicate !== original && owner.current === second)
    precondition(other.sessions.count == 1 && owner.panes.sessions.count == 2)
    duplicate.insertText("안", replacementRange: here)
    precondition(duplicate.string == original.string && first.editor.string == "일정")
    owner.activateTab(firstTab)
    try owner.openDocument(note.id, in: other, preview: true)
    precondition(owner.paneLayout.activeTab?.id == secondTab && owner.paneLayout.tabIDs.count == 3)
    original.undo(nil)
    precondition(duplicate.string == "예산" && original.string == "예산" && first.editor.string == "일정")
    owner.performPaneAction(.closeTab(copy))
    owner.activateTab(firstTab)
    try owner.reopenPanes()
    precondition(owner.current === second && owner.paneLayout.activeTab?.id == copy && second.editors.count == 2)

    // Closing the window must save both documents, even though the second has two views.
    owner.editor!.insertText("팀 예산", replacementRange: NSRange(location: 0, length: 2))
    owner.activateTab(firstTab)
    first.editor.insertText("개인 일정", replacementRange: NSRange(location: 0, length: 2))
    try owner.saveForClose()
    let personal = try a.load(note.id)
    let team = try b.load(note.id)
    precondition(personal.rows.first?.content.first?.text == "개인 일정")
    precondition(team.rows.first?.content.first?.text == "팀 예산")
    precondition(!first.dirty && !second.dirty)
    print("워크스페이스 간 같은 문서 ID의 저장·실패 표시·재시도 분리와 같은 문서 분할 복원 통과")
}
