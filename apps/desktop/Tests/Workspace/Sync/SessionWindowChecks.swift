import AppKit

// Opt in separately. Only use freshly generated local and remote IDs under the test directory.
@MainActor
func checkSessionWindow(_ fixture: SyncServerFixture, endpoint: SyncEndpoint,
                       sender: WorkspaceSync, document: String) async throws {
    let url = fixture.directory.appending(component: "키체인.r6workspace")
    try await SyncDownload.save(endpoint, to: url)
    let copy = try WorkspaceStore(url: url, create: false)
    defer {
        clearNavigationHistory(copy)
    }
    guard copy.id != sender.store.id,
          try copy.syncBinding() == endpoint.binding, try copy.syncCursor() == sender.store.syncCursor() else {
        throw SyncFailure.invalid
    }
    let window = WorkspaceWindow(store: copy)
    defer { window.window?.close() }
    try window.start()
    try window.syncUI.authorize(endpoint)
    var transfers = 0
    sender.onTransfer = { transfers += 1 }
    defer { sender.onTransfer = nil }
    try await sender.synchronize()
    guard transfers == 0 else { throw WorkspaceIssue("빈 동기화에서 활동 표시가 발생했습니다.") }
    try window.openDocument(document)
    let tab = window.paneLayout.activeTab!.id
    try window.openPaneTab(document)
    precondition(window.paneLayout.activeTab?.id == tab)
    let detached = window.detachTab(tab, at: CGPoint(x: 400, y: 520))!
    defer { if detached.window?.isVisible == true { detached.close() } }
    let remaining = window.editor
    precondition(window.currentID != document && detached.currentID == document)
    let original = try sender.store.load(document)
    var rows = original.rows
    rows[0].content = [.init(type: .text, text: "다시 연결한 창")]
    _ = try sender.store.save(document, revision: original.revision, rows: rows)
    try await sender.synchronize()
    guard transfers == 1 else { throw WorkspaceIssue("전송 확인 표시가 누락되었습니다.") }
    for _ in 0..<240 {
        if detached.editor?.string.hasPrefix("다시 연결한 창\n") == true { break }
        try await Task.sleep(for: .milliseconds(50))
    }
    guard detached.editor?.string.hasPrefix("다시 연결한 창\n") == true,
          try copy.syncCursor() == sender.store.syncCursor() else {
        throw WorkspaceIssue("계정 세션 연결 후 화면 갱신에 실패했습니다.")
    }
    guard let updated = detached.editor, window.editor === remaining,
          detached.transferTab(tab, to: window, at: 0), window.editor === updated,
          window.currentID == document else { throw SyncFailure.invalid }
    print("서버 사본 저장, 분리한 창의 원격 갱신과 탭 재결합 통과")

    // Let the real timer wake a long poll. No manual save or sync wake on the sending window.
    guard let editor = window.editor else { throw SyncFailure.invalid }
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    for structural in [false, true] {
        let before = try sender.store.syncCursor()
        if structural { editor.insertNewline(nil) }
        else { editor.insertText("자동 저장", replacementRange: NSRange(location: NSNotFound, length: 0)) }
        let expected = try editor.workspaceRows()
        for _ in 0..<240 {
            if window.window?.isDocumentEdited == false, try copy.syncCursor() > before { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        transfers = 0
        try await sender.synchronize()
        guard transfers == 1 else { throw WorkspaceIssue("원격 반영 표시가 누락되었습니다.") }
        guard try copy.syncCursor() == before + 1, try sender.store.syncCursor() == before + 1,
              try copy.pendingSync() == nil, try sender.store.load(document).rows == expected,
              window.window?.isDocumentEdited == false else { throw SyncFailure.invalid }
    }
    window.syncUI.stop()
    print("일반 입력과 구조 자동 저장 후 대기 중인 동기화 재개 및 상대 사본 반영 통과")
}
