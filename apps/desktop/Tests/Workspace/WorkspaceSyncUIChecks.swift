import AppKit

@MainActor
func checkWorkspaceSyncUI() throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory.appendingPathComponent("원고.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let first = try store.create(.document, name: "회의록", parent: nil)
    let other = try store.create(.document, name: "다음 회의", parent: nil)
    let host = WorkspaceWindow(store: store)
    try host.start()
    defer { host.window?.close() }
    let editor = host.editor!
    editor.allowsMotion = false
    let target: Set<String> = [first.id]
    let here = NSRange(location: NSNotFound, length: 0)
    precondition(host.syncUI.binding == nil && host.canApplyRemote(target))
    editor.setMarkedText("값", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(!host.canApplyRemote(target) && host.canApplyRemote([other.id]))
    editor.finishComposition()
    precondition(!host.canApplyRemote(target))
    do {
        try host.refreshRemote(target)
        preconditionFailure("미저장 초안이 있으면 수신을 미뤄야 함")
    } catch SyncFailure.busy {}
    try host.saveCurrent()
    precondition(host.canApplyRemote(target))
    host.importing = true
    precondition(!host.canApplyRemote(target))
    host.importing = false

    try store.update(first.id, name: "회의 메모", parent: nil)
    try host.refreshRemote(target)
    precondition(host.editor === editor && host.activeEntry?.name == "회의 메모")
    let snapshot = try store.load(first.id)
    let prefix = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "먼저")])
    _ = try store.save(first.id, revision: snapshot.revision, rows: [prefix] + snapshot.rows)
    try host.refreshRemote(target)
    precondition(host.editor !== editor && host.editor?.string == "먼저\n값")
    precondition(host.editor?.workspaceRowID == snapshot.rows.first?.id)
    precondition(host.window?.undoManager?.canUndo == false)

    func replaceFirstRow(with text: String) throws {
        let saved = try store.load(first.id)
        var rows = saved.rows
        rows[0].content = [.init(type: .text, text: text)]
        _ = try store.save(first.id, revision: saved.revision, rows: rows)
        try host.refreshRemote(target)
    }

    host.editor?.setSelectedRange(NSRange(location: 2, length: 0))
    try replaceFirstRow(with: "짧")
    precondition(host.editor?.selectedRange() == NSRange(location: 1, length: 0))
    host.editor?.insertText("게", replacementRange: here)
    precondition(host.editor?.string == "짧게\n값", "짧아진 행 뒤의 줄바꿈이 선택되면 안 됨")
    try host.saveCurrent()

    host.editor?.setSelectedRange(NSRange(location: 1, length: 0))
    try replaceFirstRow(with: "👩🏽‍💻")
    precondition(host.editor?.selectedRange() == NSRange(location: 0, length: 0))
    try replaceFirstRow(with: "가나")
    host.editor?.setSelectedRange(NSRange(location: 1, length: 0))
    try replaceFirstRow(with: "한나")
    precondition(host.editor?.selectedRange() == NSRange(location: 0, length: 0))
    host.editor?.setSelectedRange(NSRange(location: 0, length: 3))
    try replaceFirstRow(with: "서버판")
    precondition(host.editor?.selectedRange() == NSRange(location: 0, length: 0))

    // A sidebar refresh must not authorize moving a child that only the other writer saw.
    let visible = try store.load(first.id)
    let child = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "추가된 자식")])
    let remoteRows = [visible.rows[0], child] + visible.rows.dropFirst()
    let untouched = try store.load(other.id)
    _ = try store.save(first.id, revision: visible.revision, rows: remoteRows)
    try host.refresh()
    precondition(host.editor?.string == "서버판\n값")
    for copy in [true, false] {
        do {
            try host.transferBranch(to: other, copy: copy)
            preconditionFailure("보지 못한 가지를 전송했습니다.")
        } catch WorkspaceStoreError.conflict {}
    }
    let source = try store.load(first.id)
    let destination = try store.load(other.id)
    precondition(source.rows == remoteRows && destination.rows == untouched.rows)
    try host.refreshRemote(target)
    precondition(host.editor?.string == "서버판\n추가된 자식\n값")

    let binding = SyncBinding(server: "https://example.invalid", workspace: store.id)
    let secret = SyncLocation(store: store, binding: binding)
    let copyURL = directory.appendingPathComponent("사본.r6workspace")
    let alias = directory.appendingPathComponent("링크")
    try files.createSymbolicLink(at: alias, withDestinationURL: directory)
    let finalURL = alias.appendingPathComponent(copyURL.lastPathComponent)
    let beforeMove = SyncLocation(url: finalURL, localID: store.id, binding: binding)
    try files.copyItem(at: store.url, to: copyURL)
    let copy = try WorkspaceStore(url: copyURL, create: false)
    precondition(beforeMove.account == SyncLocation(store: copy, binding: binding).account)
    precondition(secret.account != SyncLocation(store: copy, binding: binding).account)
    let changed = SyncBinding(server: "https://other.invalid", workspace: store.id)
    precondition(secret.account != SyncLocation(store: store, binding: changed).account)
    let remote = SyncBinding(server: binding.server, workspace: UUID().uuidString)
    precondition(secret.account != SyncLocation(store: store, binding: remote).account)

    try copy.enableSync(server: binding.server, workspace: binding.workspace, publish: true)
    let pause = SyncLocation(store: copy, binding: binding).pauseKey
    UserDefaults.standard.set(true, forKey: pause)
    defer { UserDefaults.standard.removeObject(forKey: pause) }
    let paused = WorkspaceWindow(store: copy)
    try paused.start()
    defer { paused.window?.close() }
    precondition(paused.syncUI.paused && paused.syncUI.binding == binding)
    let toggle = NSMenuItem(title: "", action: #selector(WorkspaceWindow.toggleSync(_:)), keyEquivalent: "")
    precondition(paused.validateMenuItem(toggle) && toggle.title == "동기화 재개")
    precondition(!host.validateMenuItem(toggle))
    print("동기화 시 한글 조합과 초안 보호, 원격 행 갱신, 인증 범위와 일시 정지 복원 통과")
}
