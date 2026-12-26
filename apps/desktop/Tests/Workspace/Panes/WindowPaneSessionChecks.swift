import AppKit

@MainActor
func checkWindowPaneSessions() async throws {
    let files = FileManager.default
    let url = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".r6workspace")
    let store = try WorkspaceStore(url: url, create: true)
    defer {
        clearNavigationHistory(store)
        try? files.removeItem(at: url)
    }
    let note = try store.create(.document, name: "회의록", parent: nil)
    let other = try store.create(.document, name: "일정", parent: nil)
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    defer { owner.window?.close() }
    try owner.openDocument(note.id)
    let original = owner.editor!
    let originalPane = owner.paneLayout.activePane!
    try owner.openPaneTab(note.id)
    let second = owner.editor!
    let tab = owner.paneLayout.activeTab!.id
    let here = NSRange(location: NSNotFound, length: 0)
    second.insertText("초안", replacementRange: here)
    let session = owner.current!
    let point = CGPoint(x: 250, y: 450)
    guard let detached = owner.detachTab(tab, at: point) else { preconditionFailure("탭 분리 실패") }
    precondition(owner.editor === original && detached.editor === second && session.dirty)
    precondition(owner.current === session && detached.current === session && session.editors.count == 2)
    precondition(owner.window?.isDocumentEdited == true && detached.window?.isDocumentEdited == true)
    original.undo(nil)
    precondition(original.string.isEmpty && second.string.isEmpty)
    second.redo(nil)
    precondition(original.string == "초안" && second.string == original.string)
    precondition(!owner.canApplyRemote([note.id]))
    try detached.saveCurrent()
    precondition(!session.dirty && owner.window?.isDocumentEdited == false && detached.window?.isDocumentEdited == false)

    // A remote reload must keep both windows editing the same new session.
    let stored = try store.load(note.id)
    var rows = stored.rows
    rows[0].content = [.init(type: .text, text: "회의")]
    _ = try store.save(note.id, revision: stored.revision, rows: rows)
    try owner.refreshRemote([note.id])
    precondition(owner.current !== session && owner.current === detached.current)
    precondition(owner.editor?.window === owner.window && detached.editor?.window === detached.window)
    precondition(owner.editor?.string == "회의" && detached.editor?.string == "회의")

    try detached.openPaneTab(other.id)
    let otherTab = detached.paneLayout.activeTab!.id
    let otherEditor = detached.editor!
    precondition(owner.panes.preferred(other.id, in: owner.paneLayout) == nil)
    owner.performPaneAction(.back)
    precondition(owner.paneLayout.activePane == originalPane)
    otherEditor.insertText("마감", replacementRange: here)
    precondition(owner.window?.isDocumentEdited == false && detached.window?.isDocumentEdited == true)
    precondition(!owner.canApplyRemote([other.id]))
    detached.performPaneAction(.closeTab(tab))
    precondition(owner.current?.editors.count == 1 && owner.currentID == note.id)
    let save = detached.saves.tasks[other.id]!
    detached.transferTab(otherTab, to: owner, at: 0)
    precondition(owner.editor === otherEditor && owner.paneWindows.count == 1)
    await save.value
    precondition(owner.saves.tasks[other.id] == nil && owner.current?.dirty == false)
    let saved = try store.load(other.id)
    precondition(saved.rows[0].content.first?.text == "마감")
    print("창 분리·병합 중 편집과 실행 취소 공유, 원격 갱신, 저장 예약 유지 통과")
}
