import AppKit

@MainActor
func checkWorkspaceWindow() throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    try checkSettingsSidebar(in: directory)
    try checkAccountMenu(in: directory)
    try checkReopenedCaret(in: directory)
    let workspace = directory.appendingPathComponent("제품 출시.r6workspace")
    let store = try WorkspaceStore(url: workspace, create: true)
    defer { clearNavigationHistory(store) }
    let folder = try store.create(.folder, name: "회의", parent: nil)
    let a = try store.create(.document, name: "회의록", parent: folder.id)
    let b = try store.create(.document, name: "후속 작업", parent: nil)
    let controller = WorkspaceWindow(store: store)
    try controller.start()
    let window = controller.window!
    precondition(window.title == "\(AppChannel.current.name) · 제품 출시")
    defer { window.close() }
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(controller.currentID == a.id && controller.sidebar.selection == a)
    precondition(controller.path(a) == "회의  ›  회의록")
    let first = controller.editor!
    precondition(first.window == window && first.frame.width > 300)
    first.allowsMotion = false
    let here = NSRange(location: NSNotFound, length: 0)
    first.insertText("견적 ", replacementRange: here)
    first.setMarkedText("값", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    try controller.saveCurrent(commitInput: false)
    let pending = try store.load(a.id)
    precondition(pending.rows[0].content[0].text == "견적 ")
    try controller.openDocument(b.id)
    let saved = try store.load(a.id)
    precondition(saved.rows[0].content[0].text == "견적 값")
    let second = controller.editor!
    second.allowsMotion = false
    precondition(!window.undoManager!.canUndo)
    second.insertText("확인", replacementRange: here)
    try controller.openDocument(a.id)
    precondition(controller.editor === first)
    first.undo(nil)
    precondition(first.string == "견적 " && second.string == "확인")
    first.redo(nil)
    first.insertNewline(nil)
    first.insertTab(nil)
    first.insertText("배송비", replacementRange: here)
    first.setSelectedRange(NSRange(location: 0, length: 0))
    let other = try WorkspaceStore(url: workspace, create: false)
    let target = try other.entries().first { $0.id == b.id }!
    try controller.transferBranch(to: target, copy: false)
    let transferred = try other.load(b.id)
    precondition(controller.currentID == b.id && transferred.rows.count == 3)
    precondition(transferred.rows[1].id == saved.rows[0].id && transferred.rows[2].depth == 1)
    let blank = try other.load(a.id)
    precondition(blank.rows.count == 1 && blank.rows[0].content.first?.text == "")

    let local = controller.editor!
    precondition(local.workspaceRowID == transferred.rows[1].id)
    local.setSelectedRange(NSRange(location: 0, length: 0))
    local.insertText("초안 ", replacementRange: here)
    var external = transferred.rows
    external[0].content = [.init(type: .text, text: "외부 변경")]
    _ = try other.save(b.id, revision: transferred.revision, rows: external)
    do {
        try controller.openDocument(a.id)
        preconditionFailure("충돌이 있어도 문서 전환")
    } catch WorkspaceStoreError.conflict {}
    precondition(controller.editor === local && local.string.contains("초안") && window.isDocumentEdited)
    try controller.saveCopy(named: "보존한 초안")
    let recovered = try other.load(controller.currentID!)
    let unchanged = try other.load(b.id)
    precondition(recovered.rows[0].content[0].text?.contains("초안") == true && unchanged.rows == external)
    let outline = try Outline()
    try outline.setText("가가", at: 0)
    let old = directory.appendingPathComponent("기존.r6")
    try outline.data().write(to: old)
    try controller.importDocument(old, named: "기존", parent: folder.id)
    precondition(controller.editor!.string.utf8.elementsEqual("가가".utf8))
    try outline.setStyle(.code, at: 0)
    try outline.setLanguage("swift", at: 0)
    try outline.setText("첫 줄\u{2028}\t다음 줄\u{2028}", at: 0)
    let code = directory.appendingPathComponent("코드.r6")
    try outline.data().write(to: code)
    try controller.importDocument(code, named: "코드", parent: folder.id)
    let imported = try other.load(controller.currentID!)
    precondition(imported.rows.count == 1 && imported.rows[0].content == [
        .init(type: .style, style: .code, language: "swift"), .init(type: .text, text: "첫 줄\n\t다음 줄\n")
    ])
    try outline.setText("가가", at: 0)
    try outline.setStyle(.heading2, at: 0)
    let styled = directory.appendingPathComponent("제목.r6")
    try outline.data().write(to: styled)
    try controller.importDocument(styled, named: "제목", parent: folder.id)
    precondition(controller.editor!.outline.rows[0].style == .heading2)
    let file = directory.appendingPathComponent("견적서.txt")
    try Data("A".utf8).write(to: file)
    let asset = try store.importAsset(file)
    let entry = try store.create(.file, name: file.lastPathComponent, parent: folder.id, assetID: asset)
    controller.performAction(.attach, entry)
    controller.performAction(.link, entry)
    try Data("B".utf8).write(to: file)
    try store.replaceFile(entry.id, assetID: store.importAsset(file))
    let deadline = Date().addingTimeInterval(4)
    while window.isDocumentEdited && Date() < deadline {
        _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    precondition(!window.isDocumentEdited, "자동 저장 지연")
    let reopened = WorkspaceWindow(store: other)
    try reopened.start()
    defer { reopened.window?.close() }
    precondition(reopened.currentID == controller.currentID)
    let parts = try reopened.editor!.workspaceRows()[0].content
    precondition(parts.map(\.type) == [.style, .file, .link, .text] && parts[0].style == .heading2)
    let pinned = try Data(contentsOf: reopened.attachmentURL(parts[1]))
    let latest = try Data(contentsOf: reopened.attachmentURL(parts[2]))
    precondition(pinned == Data("A".utf8) && latest == Data("B".utf8))
    try checkAttachmentCopies(reopened, parts: parts, directory: directory)
    try checkTransferredBranchSelection(controller, file: parts[1], link: parts[2])
    try checkIncrementalSave(in: directory)
    // A damaged last document must not prevent recovery of other documents.
    try store.db.run("UPDATE rows SET content='[' WHERE document_id=?", [reopened.currentID])
    let recovery = WorkspaceWindow(store: other)
    try recovery.start()
    defer { recovery.window?.close() }
    precondition(recovery.currentID == nil && recovery.entries.contains(where: { $0.id == b.id }))
    try recovery.openDocument(b.id)
    precondition(recovery.editor?.string.hasPrefix("외부 변경") == true)
    print("워크스페이스 창 전환, 한글 조합, 문서별 실행 취소, 이동, 충돌 복구와 자동 저장 통과")
}

@MainActor
private func checkIncrementalSave(in directory: URL) throws {
    let store = try WorkspaceStore(url: directory.appending(component: "부분 저장.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let rows = [(0, "A"), (1, "B"), (1, "C"), (0, "D")].map {
        WorkspaceRow(depth: $0.0, content: [.init(type: .text, text: $0.1)])
    }
    let doc = try store.create(.document, name: "원고", parent: nil, rows: rows)
    try store.enableSync(server: AppChannel.dev.server, workspace: store.id, publish: true)
    let seed = try store.pendingSync()!
    try store.receiveSync(SyncEvent(seq: 1, payload: seed, digest: SyncEvent.hash(seed)), files: [:])
    let host = WorkspaceWindow(store: store)
    defer { host.window?.close() }
    try host.start()
    let editor = host.editor!
    editor.allowsMotion = false
    let here = NSRange(location: NSNotFound, length: 0)
    editor.setSelectedRange(NSRange(location: editor.lines[2].start, length: 0))
    editor.insertText("가", replacementRange: here)
    try store.db.execute("""
        CREATE TEMP TRIGGER reject_save BEFORE INSERT ON sync_outbox
        BEGIN SELECT RAISE(ABORT,'중단'); END;
        """)
    do {
        try host.saveCurrent()
        preconditionFailure("동기화 대기열 기록 실패 후 저장 완료")
    } catch WorkspaceStoreError.sqlite {}
    let unchanged = try store.load(doc.id)
    precondition(unchanged.rows == rows && host.window!.isDocumentEdited)
    try store.db.execute("DROP TRIGGER reject_save")
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    editor.insertText("나", replacementRange: here)
    try host.saveCurrent()
    let saved = try store.load(doc.id)
    precondition(saved.rows.map { $0.content.first?.text } == ["나A", "B", "가C", "D"])
    let change = try SyncOperation.decode(store.pendingSync()!).changes[0]
    precondition(change.removed.isEmpty && change.rows.map(\.id) == [rows[0].id, rows[2].id])
    let original = try SyncOperation.decode(seed).changes[0].rows
    precondition(change.rows[1].parent == rows[0].id && change.rows[1].rank == original[2].rank)

    // A style change, language choice and soft break keep the same workspace row.
    editor.changeStyle(.code, at: 0)
    let language = editor.languageMenu(for: editor.outline.rows[0].id)!
    language.performActionForItem(at: language.indexOfItem(withTitle: "Swift"))
    editor.insertNewline(nil)
    try host.saveCurrent()
    let code = try store.load(doc.id)
    precondition(code.rows.count == rows.count && code.rows[0].id == rows[0].id)
    precondition(code.rows[0].content == [.init(type: .style, style: .code, language: "swift"),
                                          .init(type: .text, text: "나\nA")])
    for _ in 0..<3 { editor.undo(nil) }
    try host.saveCurrent()
    let restored = try store.load(doc.id)
    precondition(restored.rows == saved.rows)

    // A split invalidates any dirty indices, including when more typing follows.
    editor.insertText("다", replacementRange: here)
    editor.insertNewline(nil)
    editor.insertText("라", replacementRange: here)
    try host.saveCurrent()
    let split = try store.load(doc.id)
    let expected = try editor.workspaceRows()
    precondition(split.rows.count == 5 && split.rows == expected)
}

@MainActor
private func checkAttachmentCopies(_ window: WorkspaceWindow, parts: [WorkspacePart], directory: URL) throws {
    for label in [".", "..", "/", "표시/이름", "표시/\u{301}이름", String(repeating: "가", count: 100),
                  "나" + String(repeating: "\u{0344}", count: 16)] {
        let name = WorkspaceWindow.attachmentFilename(label, mime: "application/pdf")
        precondition(name == "첨부 파일.pdf")
    }
    let filename = WorkspaceWindow.attachmentFilename("견적서", mime: "application/pdf")
    precondition(filename == "견적서.pdf")
    let pinned = try window.attachmentURL(parts[1])
    let latest = try window.attachmentURL(parts[2])
    let target = directory.appendingPathComponent("사본.txt")
    let foreign = URL.applicationSupportDirectory.appending(path: "com.opqrapp.r6.beta/Outlines/다른 앱.r6")
    do {
        try window.saveAttachmentCopy(pinned, to: foreign)
        preconditionFailure("다른 채널 폴더에 첨부 저장 허용")
    } catch is WorkspaceIssue {}
    do {
        try window.importDocument(foreign, named: "다른 앱", parent: nil)
        preconditionFailure("다른 채널의 문서 가져오기 허용")
    } catch is WorkspaceIssue {}
    do {
        try window.saveAttachmentCopy(pinned, to: directory.appending(component: "기존.r6"))
        preconditionFailure("기존 개요 원본에 첨부 파일 덮어쓰기 허용")
    } catch is WorkspaceIssue {}
    try window.saveAttachmentCopy(pinned, to: target)
    try window.saveAttachmentCopy(latest, to: target)
    do {
        try window.saveAttachmentCopy(directory.appendingPathComponent("없음"), to: target)
        preconditionFailure("원본이 없어도 교체함")
    } catch CocoaError.fileReadNoSuchFile {}
    do {
        try window.saveAttachmentCopy(latest, to: pinned)
        preconditionFailure("보관 중인 원본을 덮어씀")
    } catch is WorkspaceIssue {}
    let copy = try Data(contentsOf: target)
    let original = try Data(contentsOf: pinned)
    precondition(copy == Data("B".utf8) && original == Data("A".utf8))
}

@MainActor
private func checkTransferredBranchSelection(_ host: WorkspaceWindow, file: WorkspacePart, link: WorkspacePart) throws {
    let previous = host.currentID!
    let store = host.store
    for copy in [false, true] {
        let title = copy ? "복사" : "이동"
        let root = WorkspaceRow(depth: 0, content: [.init(type: .text, text: title)])
        let child = WorkspaceRow(depth: 1, content: [.init(type: .style, style: .code, language: "swift"), file])
        let source = try store.create(.document, name: title + " 원본", parent: nil, rows: [root, child])
        let existing = [WorkspaceRow(depth: 0, content: [link])] + (1...80).map {
            WorkspaceRow(depth: 0, content: [.init(type: .text, text: String($0))])
        }
        let target = try store.create(.document, name: title + " 대상", parent: nil, rows: existing)
        try host.openDocument(source.id)
        try host.transferBranch(to: target, copy: copy)
        let editor = host.editor!
        editor.allowsMotion = false
        let added = try store.load(target.id).rows
        let inserted = added[existing.count]
        precondition((inserted.id != root.id) == copy && editor.workspaceRowID == inserted.id)
        host.window?.contentView?.layoutSubtreeIfNeeded()
        precondition(editor.visibleRows().contains { $0.index == existing.count })
        precondition(host.window?.undoManager?.canUndo == false)
        editor.toggleOutlineMode(nil)
        editor.deleteRows(nil)
        try host.saveCurrent()
        let remaining = try store.load(target.id)
        precondition(remaining.rows == existing)
        editor.undo(nil)
        try host.saveCurrent()
        try host.openDocument(source.id)
        try host.openDocument(target.id, reload: true)
        let restored = try host.editor!.workspaceRows()
        precondition(restored == added && restored.last?.content == child.content)
        let pinned = try Data(contentsOf: host.attachmentURL(restored.last!.content[1]))
        let latest = try Data(contentsOf: host.attachmentURL(restored[0].content[0]))
        precondition(pinned == Data("A".utf8) && latest == Data("B".utf8))
    }
    try host.openDocument(previous)
}
