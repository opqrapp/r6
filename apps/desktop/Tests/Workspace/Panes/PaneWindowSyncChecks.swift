import AppKit

@MainActor
func checkPaneWindowSync() throws {
    try checkPaneWindowDrafts()
    let files = FileManager.default
    let url = files.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? files.removeItem(at: url) }
    let store = try WorkspaceStore(url: url, create: true)
    defer { clearNavigationHistory(store) }
    let note = try store.create(.document, name: "공유 기록", parent: nil)
    let endpoint = try SyncEndpoint(server: AppChannel.dev.server, workspace: store.id, token: "fixture")
    try store.enableSync(server: endpoint.binding.server, workspace: store.id, publish: true)
    let key = SyncLocation(store: store, binding: endpoint.binding).pauseKey
    defer { UserDefaults.standard.removeObject(forKey: key) }

    // Stop before yielding the main actor. Only exercise the local queue and window callbacks.
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    try owner.syncUI.authorize(endpoint)
    defer { owner.syncUI.stop() }
    try owner.openPaneTab(note.id)
    let point = CGPoint(x: 400, y: 450)
    let detached = owner.detachTab(owner.paneLayout.activeTab!.id, at: point)!
    defer { detached.close() }
    try detached.syncUI.authorize(endpoint)
    precondition(owner.syncUI.comments === detached.syncUI.comments)
    precondition(owner.syncUI.binding == detached.syncUI.binding)
    precondition(owner.syncUI.button !== detached.syncUI.button)
    store.onSyncQueued?()
    precondition(owner.syncUI.button.title == "동기화 대기")
    precondition(detached.syncUI.button.title == owner.syncUI.button.title)
    detached.syncUI.pause()
    precondition(store.onSyncQueued == nil && owner.syncUI.paused && detached.syncUI.paused)
    precondition(detached.syncUI.button.title == "일시 정지" && owner.syncUI.button.title == "일시 정지")
    detached.syncUI.retry()
    precondition(store.onSyncQueued != nil && !owner.syncUI.paused && !detached.syncUI.paused)

    // Closing the original window must keep the stream attached to the surviving editor.
    owner.close()
    precondition(detached.panes.primary === detached && detached.syncUI.button.title == "동기화 중")
    store.onSyncQueued?()
    precondition(detached.syncUI.button.title == "동기화 대기")
    try detached.openPaneTab(note.id)
    let third = detached.detachTab(detached.paneLayout.activeTab!.id, at: point)!
    third.close()
    precondition(store.onSyncQueued != nil)
    detached.syncUI.stop()
    precondition(store.onSyncQueued == nil)
    print("분리한 창의 동기화 상태·댓글 공유, 일시 정지와 원래 창 종료 후 연결 유지 통과")
}

@MainActor
private func checkPaneWindowDrafts() throws {
    let files = FileManager.default
    let url = files.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? files.removeItem(at: url) }
    let store = try WorkspaceStore(url: url, create: true)
    defer { clearNavigationHistory(store) }
    let main = try store.create(.document, name: "기록", parent: nil)
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "인용")])
    let note = try store.create(.document, name: "인용문", parent: nil, rows: [row])
    let anchor = CommentAnchor(segments: [
        CommentSegment(rowID: row.id, start: 0, quote: "인용", prefix: "", suffix: "")
    ])
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    defer { owner.close() }
    try owner.openDocument(main.id)
    try owner.openPaneTab(note.id)
    let tab = owner.paneLayout.activeTab!.id
    let point = CGPoint(x: 400, y: 450)
    owner.commentUI.resume(anchor)
    let input = owner.commentUI.panel.composer.input
    input.string = "원래 초안"
    let child = owner.detachTab(tab, at: point)!
    child.commentUI.resume(anchor)
    let moved = child.commentUI.panel.composer.input
    precondition(moved.string == "원래 초안")
    moved.string = "분리한 창의 초안"
    precondition(child.transferTab(tab, to: owner, at: 1))
    owner.commentUI.resume(anchor)
    precondition(input.string == "분리한 창의 초안")

    // Two windows can compose different replies before merging.
    try owner.openPaneTab(note.id)
    let duplicate = owner.paneLayout.activeTab!.id
    let second = owner.detachTab(duplicate, at: point)!
    defer { second.close() }
    second.commentUI.resume(anchor)
    let other = second.commentUI.panel.composer.input
    other.string = "다른 초안"
    precondition(!second.transferTab(duplicate, to: owner, at: 0))
    precondition(input.string == "분리한 창의 초안" && other.string == "다른 초안")
    precondition(owner.paneWindows.count == 2)
    print("창 분리와 합치기에서 미전송 댓글 보존, 같은 위치의 서로 다른 초안 덮어쓰기 방지 통과")
}
