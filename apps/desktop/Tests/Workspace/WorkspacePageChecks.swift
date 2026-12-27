import AppKit

@MainActor
func checkWorkspacePages() throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appending(component: UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory.appending(component: "페이지.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let folder = try store.create(.folder, name: "기록", parent: nil)
    let original = try store.create(.document, name: "시작", parent: folder.id)
    let controller = WorkspaceWindow(store: store)
    try controller.start()
    let window = controller.window!
    defer { window.close() }
    window.contentView?.layoutSubtreeIfNeeded()
    let source = controller.editor!
    source.allowsMotion = false
    let here = NSRange(location: NSNotFound, length: 0)
    source.insertText("계획", replacementRange: here)
    source.insertNewline(nil)
    source.insertTab(nil)
    source.insertText("참고 📝 끝", replacementRange: here)
    let prefix = "참고 📝 "
    let index = source.lines[1].start + prefix.utf16.count
    source.setSelectedRange(NSRange(location: index, length: 0))
    let rowID = source.workspaceRowID
    for character in "/page" { source.insertText(String(character), replacementRange: here) }
    precondition(source.pageCommand != nil)
    let before = source.string
    let selection = source.selectedRange()
    source.insertNewline(nil)
    guard let draft = source.inlinePanel?.form as? InlineNameEditor else {
        throw WorkspaceIssue("본문에 페이지 제목 입력란이 없습니다.")
    }
    precondition(draft.field.currentEditor() === window.firstResponder && draft.field.stringValue.isEmpty)
    draft.field.stringValue = "임시 이름"
    precondition(controller.serverSwitchIssue != nil)
    (draft.field.currentEditor() as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(source.inlinePanel == nil && window.firstResponder === source)
    precondition(controller.serverSwitchIssue == nil)
    precondition(source.string == before && source.selectedRange() == selection)
    source.updatePageCommand(at: index)
    source.pageCommand?.performClick(nil)
    guard let title = source.inlinePanel?.form as? InlineNameEditor else {
        throw WorkspaceIssue("페이지 명령을 클릭해도 입력란이 나타나지 않습니다.")
    }
    for invalid in ["  ", "시작", "문/서", String(repeating: "가", count: 256)] {
        title.field.stringValue = invalid
        title.submit()
        let unchanged = try store.entries()
        precondition(unchanged.count == 2 && source.string == before && controller.editor === source)
        precondition(source.inlinePanel?.form === title && title.field.stringValue == invalid)
    }
    title.field.stringValue = "  기술 설계  "
    (title.field.currentEditor() as? NSTextView)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))

    let page = controller.activeEntry!
    let editor = controller.editor!
    precondition(page.id != original.id && page.parent == folder.id && page.name == "기술 설계")
    precondition(window.firstResponder === editor && editor.string == "기술 설계" && source.inlinePanel == nil)
    precondition(editor.selectedRange() == NSRange(location: editor.string.utf16.count, length: 0))
    let saved = try store.load(original.id)
    let parts = saved.rows[1].content
    precondition(saved.rows.count == 2 && saved.rows[1].depth == 1 && saved.rows[1].id == rowID)
    precondition(parts.count == 3 && parts[0].text == prefix && parts[2].text == "끝")
    precondition(parts[1].type == .link && parts[1].fileID == page.id)
    let created = try store.load(page.id)
    precondition(created.rows.count == 1 && created.rows[0].content.first?.text == "기술 설계")
    editor.insertNewline(nil)
    editor.insertText("본문", replacementRange: here)
    let deadline = Date().addingTimeInterval(5)
    while controller.current?.dirty == true && Date() < deadline {
        _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    precondition(controller.activeEntry?.name == "기술 설계" && controller.sidebar.selection?.name == "기술 설계")
    try controller.openDocument(original.id)
    precondition(controller.editor === source && controller.activeEntry?.name == original.name)
    func label(_ view: OutlineEditor) -> String? {
        let value = view.textStorage?.attribute(.attachment, at: index, effectiveRange: nil) as? NSTextAttachment
        return value?.image?.accessibilityDescription
    }
    precondition(label(source)?.contains("기술 설계") == true)
    source.undo(nil)
    precondition(source.string.contains("/page끝"))
    source.redo(nil)
    precondition(label(source)?.contains("기술 설계") == true)
    source.onOpenPart?(parts[1])
    precondition(controller.editor === editor && window.firstResponder === editor)

    editor.setSelectedRange(NSRange(location: 0, length: "기술 설계".utf16.count))
    editor.insertText("  시작  ", replacementRange: here)
    try controller.saveCurrent()
    precondition(controller.activeEntry?.name == "시작 2")
    editor.setSelectedRange(NSRange(location: 0, length: "  시작  ".utf16.count))
    editor.insertText("개발/검토", replacementRange: here)
    try controller.openDocument(original.id, reload: true)
    precondition(label(controller.editor!)?.contains("개발／검토") == true)
    let other = try WorkspaceStore(url: store.url, create: false)
    let entries = try other.entries()
    let restored = try other.load(original.id)
    let changed = try other.load(page.id)
    precondition(entries.count == 3 && entries.first { $0.id == page.id }?.name == "개발／검토")
    precondition(restored.rows == saved.rows && changed.rows[0].content.first?.text == "개발/검토")

    // Rollback must leave the command editable, with no orphan file or link.
    let active = controller.editor!
    active.setSelectedRange(NSRange(location: 0, length: 0))
    active.insertText("/page", replacementRange: here)
    active.insertNewline(nil)
    guard let retry = active.inlinePanel?.form as? InlineNameEditor else {
        throw WorkspaceIssue("저장 실패 검사를 위한 제목 입력란이 없습니다.")
    }
    retry.field.stringValue = "재시도"
    store.db.beforeCommit = { throw WorkspaceStoreError.invalidRows }
    retry.submit()
    store.db.beforeCommit = nil
    precondition(active.inlinePanel?.form === retry && retry.field.stringValue == "재시도")
    retry.cancel()
    let afterFailure = try other.entries()
    precondition(afterFailure == entries && controller.editor === active && active.string.hasPrefix("/page"))

    // Move the uncommitted command to another window, then bring only the source tab back.
    let tabID = controller.paneLayout.activeTab!.id
    guard let detached = controller.detachTab(tabID, at: CGPoint(x: 250, y: 450)), detached !== controller else {
        throw WorkspaceIssue("페이지를 만들 탭을 분리하지 못했습니다.")
    }
    defer { detached.window?.close() }
    precondition(detached.editor === active && controller.currentID == page.id)
    try detached.createPage(named: "두 번째", replacing: NSRange(location: 0, length: 5))
    let secondID = detached.currentID!
    precondition(detached.transferTab(tabID, to: controller, at: 0))
    precondition(controller.editor === active && controller.currentID == original.id && secondID != original.id)
    precondition(detached.currentID == secondID && detached.paneLayout.tabs.count == 1)
    detached.editor!.insertText(" 문서", replacementRange: here)
    try detached.saveCurrent()
    let link = active.textStorage?.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment
    precondition(controller.paneNames[secondID] == "두 번째 문서")
    precondition(link?.image?.accessibilityDescription?.contains("두 번째 문서") == true)
    print("본문 페이지 제목 입력과 취소, 제목 자동 저장, 링크 재열기, 실행 취소와 실패 복구 통과")
}
