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
    let other = try store.create(.document, name: "다른 기록", parent: nil)
    let endpoint = try SyncEndpoint(server: AppChannel.dev.server, workspace: store.id, token: "fixture")
    try store.enableSync(server: endpoint.binding.server, workspace: store.id, publish: true)
    let key = SyncLocation(store: store, binding: endpoint.binding).pauseKey
    defer { UserDefaults.standard.removeObject(forKey: key) }

    // Stop before yielding the main actor. Only exercise the local queue and window callbacks.
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    owner.updateName("공유 작업실")
    precondition(owner.syncUI.button.accessibilityLabel()?.contains("공유 작업실") == true)
    try owner.syncUI.authorize(endpoint)
    defer { owner.syncUI.stop() }
    try owner.openPaneTab(note.id)
    try owner.openPaneTab(other.id)
    let point = CGPoint(x: 400, y: 450)
    let detached = owner.detachTab(owner.paneLayout.activeTab!.id, at: point)!
    defer { detached.close() }
    try detached.syncUI.authorize(endpoint)
    precondition(owner.syncUI.comments === detached.syncUI.comments)
    precondition(owner.syncUI.binding == detached.syncUI.binding)
    precondition(owner.syncUI.button !== detached.syncUI.button)
    owner.editor!.insertText("입력", replacementRange: NSRange(location: NSNotFound, length: 0))
    try owner.saveCurrent()
    precondition(owner.syncUI.button.title == "동기화 대기")
    precondition(detached.syncUI.button.title == owner.syncUI.button.title)
    for button in [owner.syncUI.button, detached.syncUI.button] {
        precondition(button.layer?.animation(forKey: "activity") == nil)
        precondition(button.image != nil && button.imagePosition == .imageOnly)
        precondition(button.accessibilityLabel()?.contains("동기화 대기") == true)
        precondition(button.toolTip?.contains(owner.displayName) == true)
    }
    detached.syncUI.pause()
    precondition(store.onSyncQueued == nil && owner.syncUI.paused && detached.syncUI.paused)
    precondition(detached.syncUI.button.title == "일시 정지" && owner.syncUI.button.title == "일시 정지")
    precondition(detached.syncUI.button.accessibilityHelp()?.contains("재개") == true)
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
    checkStatusPulse()
    print("분리한 창의 동기화 상태·댓글 공유, 일시 정지와 원래 창 종료 후 연결 유지 통과")
}

@MainActor
private func checkStatusPulse() {
    let button = WorkspaceStatusButton(.sync)
    let subject = NSObject()
    button.show("동기화됨", symbol: "icloud", for: subject, name: "기록", help: "동기화 설정")
    let start = ContinuousClock.now
    button.pulse(at: start)
    let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let blink = button.layer?.animation(forKey: "activity") as? CABasicAnimation
    precondition((blink != nil) == motion)
    if motion {
        precondition(button.contentTintColor == .systemBlue)
        precondition(blink?.keyPath == "opacity" && blink?.autoreverses == true)
    }
    button.show("일시 정지", symbol: "pause.circle", for: subject, name: "기록", help: "재개")
    precondition(button.contentTintColor == .secondaryLabelColor)
    precondition(button.layer?.animation(forKey: "activity") == nil)
    button.show("동기화됨", symbol: "icloud", for: subject, name: "기록", help: "동기화 설정")
    for second in 1...3 {
        button.pulse(at: start + .seconds(second))
        precondition(button.layer?.animation(forKey: "activity") == nil)
    }
    button.pulse(at: start + .seconds(5))
    precondition((button.layer?.animation(forKey: "activity") != nil) == motion)
    button.show("동기화 충돌", symbol: "exclamationmark.icloud", for: subject, name: "기록",
                help: "서버판과 비교", warning: .systemOrange)
    precondition(button.imagePosition == .imageLeading && button.contentTintColor == .systemOrange)
    precondition(button.layer?.animation(forKey: "activity") == nil)

    let save = WorkspaceStatusButton(.save)
    save.show("이 Mac에 저장됨", symbol: "internaldrive", for: subject, name: "기록", help: "저장")
    save.pulse()
    save.show("저장 대기 중", symbol: "internaldrive", for: subject, name: "기록", help: "저장")
    let flash = save.layer?.animation(forKey: "activity") as? CABasicAnimation
    precondition((flash?.keyPath == "backgroundColor") == motion)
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

    // A closed tab can leave a draft behind. Reopening the document in a different
    // window and merging must still protect the first draft.
    owner.performPaneAction(.closeTab(tab))
    let second = owner.detachTab(owner.paneLayout.activeTab!.id, at: point)!
    defer { second.close() }
    try second.openPaneTab(note.id)
    let reopened = second.paneLayout.activeTab!.id
    second.commentUI.resume(anchor)
    let other = second.commentUI.panel.composer.input
    other.string = "다른 초안"
    precondition(!second.transferTab(reopened, to: owner, at: 0))
    precondition(other.string == "다른 초안" && owner.paneWindows.count == 2)
    second.performPaneAction(.closeTab(reopened))
    try owner.openPaneTab(note.id)
    owner.commentUI.resume(anchor)
    precondition(input.string == "분리한 창의 초안")
    print("창 분리와 합치기에서 미전송 댓글 보존, 같은 위치의 서로 다른 초안 덮어쓰기 방지 통과")
}
