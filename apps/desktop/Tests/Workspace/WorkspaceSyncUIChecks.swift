import AppKit

@MainActor
func checkWorkspaceSyncUI() throws {
    try checkSharedUndoTree()
    try checkWorkspacePresence()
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

    try checkRemoteBranchVisibility(host, directory: directory)
    try checkRemoteReturn(host, away: other.id)

    let binding = SyncBinding(server: AppChannel.dev.server, workspace: store.id)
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

@MainActor
private func checkRemoteBranchVisibility(_ host: WorkspaceWindow, directory: URL) throws {
    let file = directory.appendingPathComponent("예제.txt")
    try Data("abc".utf8).write(to: file)
    let asset = try host.store.importAsset(file)
    try checkRemoteBranchDeletion(host, asset: asset)
    let root = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "집중")])
    let branch = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "부모")])
    let leaf = WorkspaceRow(depth: 2, content: [.init(type: .text, text: "숨김")])
    var code = WorkspaceRow(depth: 1, content: [.init(type: .style, style: .code, language: "swift"),
                                                .init(type: .text, text: "한\n둘"),
                                                .init(type: .file, assetID: asset, name: "예제.txt")])
    let document = try host.store.create(.document, name: "집중 복원", parent: nil, rows: [root, branch, leaf, code])
    try host.openDocument(document.id)
    let editor = host.editor!
    editor.allowsMotion = false
    editor.collapseCompletely(nil)
    editor.focusInRow(nil)
    let selection = NSRange(location: editor.lines.last!.start + 1, length: 3)
    editor.setSelectedRange(selection)

    func update(_ rows: [WorkspaceRow]) throws -> OutlineEditor {
        _ = try host.store.save(document.id, revision: host.currentRevision!, rows: rows)
        try host.refreshRemote([document.id])
        precondition(host.window?.undoManager?.canUndo == false)
        return host.editor!
    }

    // A new attachment before the focused root shifts both outline IDs and local tokens.
    let prefix = WorkspaceRow(depth: 0, content: [.init(type: .file, assetID: asset, name: "앞.txt")])
    let refreshed = try update([prefix, root, branch, leaf, code])
    precondition(refreshed.focusedWorkspaceRow == root && refreshed.workspaceRowID == code.id)
    precondition(refreshed.string == "집중\n부모\n한\u{2028}둘\u{fffc}" && refreshed.selectedRange() == selection)
    refreshed.focusOutRow(nil)
    precondition(refreshed.string == "\u{fffc}\n집중")

    // A changed attachment invalidates the text selection even at the same local token.
    refreshed.focusInRow(nil)
    refreshed.setSelectedRange(selection)
    code.content[2].name = "변경.txt"
    let changed = try update([prefix, root, branch, leaf, code])
    precondition(changed.selectedRange() == NSRange(location: selection.location, length: 0))

    // The caret moved outside the branch. Do not reopen the old folded parent.
    code.depth = 0
    let moved = try update([prefix, root, branch, leaf, code])
    precondition(moved.focusID == nil && moved.workspaceRowID == code.id)
    precondition(moved.lines.map(\.row) == [0, 1, 4])

    code.depth = 1
    let hidden = try update([prefix, root, branch, leaf, code])
    precondition(hidden.focusID == nil && hidden.workspaceRowID == root.id && hidden.lines.count == 2)
    hidden.focusInRow(nil)
    hidden.setSelectedRange(selection)
    let deleted = try update([prefix, root, branch, leaf])
    precondition(deleted.focusedWorkspaceRow == root && deleted.workspaceRowID == root.id)
    precondition(deleted.string == "집중\n부모" && deleted.selectedRange() == NSRange(location: 0, length: 0))
    let home = try update([prefix])
    precondition(home.focusID == nil && home.workspaceRowID == prefix.id)
}

@MainActor
private func checkRemoteBranchDeletion(_ host: WorkspaceWindow, asset: String) throws {
    for outline in [false, true] {
        let root = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "A")])
        let child = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "B")])
        let tail = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "C")])
        let prefix = WorkspaceRow(depth: 0, content: [.init(type: .file, assetID: asset, name: "앞.txt")])
        let code = WorkspaceRow(depth: 1, content: [.init(type: .style, style: .code, language: "swift"),
                                                    .init(type: .file, assetID: asset, name: "새 첨부.txt")])
        let document = try host.store.create(.document, name: outline ? "개요 선택" : "문단 선택",
                                             parent: nil, rows: [root, child, tail])
        try host.openDocument(document.id)
        let editor = host.editor!
        editor.allowsMotion = false
        editor.collapseRow(nil)
        if outline { editor.toggleOutlineMode(nil) } else { editor.selectParagraph(nil) }

        // A remote edit can enlarge the selected branch without changing any visible text.
        let remote = [root, child, code, tail]
        _ = try host.store.save(document.id, revision: host.currentRevision!, rows: remote)
        try host.refreshRemote([document.id])
        let refreshed = host.editor!
        precondition(refreshed.string == "A\nC" && !refreshed.isOutlineMode)
        precondition(refreshed.selectedRange() == NSRange(location: 0, length: 0))
        refreshed.deleteBackward(nil)
        try host.saveCurrent()
        let saved = try host.store.load(document.id)
        precondition(saved.rows == remote)
        guard outline else { continue }

        // An unrelated attachment shifts local token numbers but keeps the selected branch intact.
        refreshed.setSelectedRange(NSRange(location: 0, length: 1))
        refreshed.toggleOutlineMode(nil)
        var changed = [prefix] + remote
        _ = try host.store.save(document.id, revision: saved.revision, rows: changed)
        try host.refreshRemote([document.id])
        precondition(host.editor!.isOutlineMode && host.editor!.workspaceRowID == root.id)
        changed[3].content[1].name = "바뀐 첨부.txt"
        _ = try host.store.save(document.id, revision: host.currentRevision!, rows: changed)
        try host.refreshRemote([document.id])
        precondition(!host.editor!.isOutlineMode && host.editor!.selectedRange().length == 0)
    }
}

@MainActor
private func checkRemoteReturn(_ host: WorkspaceWindow, away: String) throws {
    let store = host.store
    let root = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "집중")])
    var child = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "가나다")])
    let prefix = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞에 추가")])
    let doc = try store.create(.document, name: "다시 열기", parent: nil, rows: [root, child])
    try host.openDocument(doc.id)
    let editor = host.editor!
    editor.allowsMotion = false
    editor.focusInRow(nil)
    editor.setSelectedRange(NSRange(location: editor.lines[1].start, length: 0))
    editor.insertText("첫", replacementRange: NSRange(location: NSNotFound, length: 0))
    try host.saveCurrent()
    child = try store.load(doc.id).rows[1]
    precondition(host.window?.undoManager?.canUndo == true)
    let selected = NSRange(location: editor.lines[1].start + 1, length: 1)
    editor.setSelectedRange(selected)

    func updateWhileAway(_ rows: [WorkspaceRow]) throws -> OutlineEditor {
        let before = host.editor!
        let revision = host.currentRevision!
        try host.openDocument(away)
        let other = host.editor!
        _ = try store.save(doc.id, revision: revision, rows: rows)
        try host.refreshRemote([doc.id])
        precondition(host.editor === other)
        try host.openDocument(doc.id)
        let back = host.editor!
        precondition(back !== before && back.focusedWorkspaceRow == root)
        precondition(host.window?.undoManager?.canUndo == false)
        return back
    }

    let unchanged = try updateWhileAway([prefix, root, child])
    precondition(unchanged.workspaceRowID == child.id && unchanged.selectedRange() == selected)
    child.content[0].text = "👩🏽‍💻"
    let changed = try updateWhileAway([prefix, root, child])
    precondition(changed.workspaceRowID == child.id)
    precondition(changed.selectedRange() == NSRange(location: changed.lines[1].start, length: 0))
    let deleted = try updateWhileAway([prefix, root])
    precondition(deleted.workspaceRowID == root.id && deleted.selectedRange() == NSRange(location: 0, length: 0))
    try host.openDocument(doc.id, reload: true)
    precondition(host.editor?.focusID == nil && host.editor?.workspaceRowID == prefix.id)
    print("다른 문서를 보는 동안 갱신된 문서의 집중·선택 복원과 변경·삭제된 행 보호 통과")
}
