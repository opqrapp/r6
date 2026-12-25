import AppKit

// Opt in separately. Only use freshly generated local and remote IDs under the test directory.
@MainActor
func checkSyncKeychain(_ fixture: SyncServerFixture, endpoint: SyncEndpoint,
                       sender: WorkspaceSync, document: String) async throws {
    let url = fixture.directory.appending(component: "키체인.r6workspace")
    try await SyncDownload.save(endpoint, to: url)
    let copy = try WorkspaceStore(url: url, create: false)
    let key = SyncKeychain(store: copy, binding: endpoint.binding)
    defer {
        try? key.remove()
        clearNavigationHistory(copy)
    }
    guard try key.read() == endpoint.credentials, copy.id != sender.store.id,
          try copy.syncBinding() == endpoint.binding, try copy.syncCursor() == sender.store.syncCursor() else {
        throw SyncFailure.invalid
    }
    let window = WorkspaceWindow(store: copy)
    defer { window.window?.close() }
    try window.start()
    try window.openDocument(document)
    let original = try sender.store.load(document)
    var rows = original.rows
    rows[0].content = [.init(type: .text, text: "다시 연결한 창")]
    _ = try sender.store.save(document, revision: original.revision, rows: rows)
    try await sender.synchronize()
    for _ in 0..<240 {
        if window.editor?.string.hasPrefix("다시 연결한 창\n") == true { break }
        try await Task.sleep(for: .milliseconds(50))
    }
    window.syncUI.stop()
    guard window.editor?.string.hasPrefix("다시 연결한 창\n") == true,
          try copy.syncCursor() == sender.store.syncCursor() else {
        throw WorkspaceIssue("키체인 자동 연결 후 화면 갱신에 실패했습니다.")
    }
    let replacement = try SyncCredentials(token: UUID().uuidString, vmToken: UUID().uuidString)
    try key.replace(replacement) {}
    guard try key.read() == replacement else { throw SyncFailure.authentication }
    do {
        try key.replace(endpoint.credentials) { throw WorkspaceStoreError.conflict }
        throw SyncFailure.invalid
    } catch WorkspaceStoreError.conflict {}
    guard try key.read() == replacement else { throw SyncFailure.authentication }
    try key.remove()
    guard try key.read() == nil else { throw SyncFailure.authentication }
    print("서버 사본 저장, 키체인 자동 연결·교체·삭제와 실제 창의 원격 갱신 통과")
}
