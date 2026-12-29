import AppKit

@MainActor
func checkEntryNameEditing(_ directory: URL) async throws {
    try checkSaveBeforeCreating(directory)
    try checkDraftEntryEditing(directory)
    let store = try WorkspaceStore(url: directory.appendingPathComponent("인라인.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let folder = try store.create(.folder, name: "회의", parent: nil)
    let source = try store.create(.document, name: "원본", parent: folder.id, rows: [
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "복사할 내용")])
    ])
    let owner = WorkspaceWindow(store: store)
    let window = owner.window!
    defer { window.close() }
    try owner.start()
    guard let editor = owner.editor else { throw SyncFailure.invalid }
    let sidebar = owner.sidebar
    let initial = try store.entries()
    window.makeFirstResponder(editor)
    owner.sidebarItem?.isCollapsed = true
    precondition(owner.visiblePanel == nil)
    owner.newWorkspaceDocument(nil)
    precondition(sidebar.editing != nil)
    sidebar.editing?.cancel()
    precondition(owner.visiblePanel == nil)
    precondition(window.firstResponder === editor)
    owner.newWorkspaceDocument(nil)
    guard let empty = sidebar.editing, let input = empty.field.currentEditor() as? NSTextView else {
        throw WorkspaceIssue("새 문서 이름 입력란에 포커스가 없습니다.")
    }
    precondition(window.attachedSheet == nil && owner.visiblePanel == .pins && empty.field.stringValue.isEmpty)
    input.insertText("  ", replacementRange: NSRange(location: NSNotFound, length: 0))
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(sidebar.editing === empty && !empty.confirm.isEnabled)
    window.makeFirstResponder(editor)
    await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
    }
    guard sidebar.editing == nil, try store.entries() == initial else { throw SyncFailure.invalid }

    owner.performAction(.newDocument, folder)
    let draft = sidebar.editing!
    draft.field.currentEditor()?.insertText("원본")
    window.makeFirstResponder(editor)
    await Task.yield()
    precondition(sidebar.editing === draft && owner.editor === editor)
    draft.submit()
    guard try store.entries() == initial, draft.height(for: 180) == 28,
          draft.field.accessibilityHelp()?.contains("같은 위치") == true else { throw SyncFailure.invalid }
    draft.field.stringValue = "안/건"
    draft.submit()
    guard try store.entries() == initial, sidebar.editing === draft else { throw SyncFailure.invalid }
    draft.focus()
    draft.field.currentEditor()?.insertText("  12월 안건  ")
    draft.field.currentEditor()?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    guard let added = owner.activeEntry, added.name == "12월 안건", added.parent == folder.id,
          owner.paneLayout.tabs.count == 2, sidebar.editing == nil, owner.editor === window.firstResponder else {
        throw WorkspaceIssue("인라인으로 만든 새 문서가 일반 탭에 열리지 않았습니다.")
    }
    draft.submit()
    precondition(owner.entries.count == 3)
    owner.newWorkspaceFolder(nil)
    let subfolder = sidebar.editing!
    subfolder.field.currentEditor()?.insertText("기록")
    subfolder.confirm.performClick(nil)
    guard let selected = sidebar.selection, selected.kind == .folder, selected.name == "기록",
          selected.parent == folder.id, owner.currentID == added.id else { throw SyncFailure.invalid }

    owner.performAction(.rename, selected)
    let rename = sidebar.editing!
    precondition(rename.field.stringValue == "기록")
    rename.field.currentEditor()?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(sidebar.editing == nil && sidebar.selection == selected)
    owner.performAction(.rename, selected)
    sidebar.editing?.field.currentEditor()?.insertText("최종 기록")
    sidebar.editing?.submit()
    precondition(sidebar.selection?.id == selected.id && sidebar.selection?.name == "최종 기록")

    try owner.openDocument(source.id)
    owner.duplicateDocument(nil)
    let copy = sidebar.editing!
    copy.field.currentEditor()?.insertText("다른 이름")
    try owner.openDocument(added.id)
    copy.submit()
    guard let entry = owner.activeEntry, entry.name == "다른 이름", entry.parent == folder.id,
          try store.load(entry.id).rows.first?.content.first?.text == "복사할 내용" else {
        throw WorkspaceIssue("사본이 처음 선택한 문서를 따라가지 않았습니다.")
    }

    owner.performAction(.newFolder, selected)
    let moved = sidebar.editing!
    moved.field.stringValue = "저장하면 안 됨"
    try store.update(selected.id, name: "최종 기록", parent: nil)
    moved.submit()
    guard sidebar.editing === moved, !moved.isBusy,
          try !store.entries().contains(where: { $0.name == moved.field.stringValue }) else {
        throw WorkspaceIssue("위치가 바뀐 폴더에 항목을 생성했습니다.")
    }
    moved.cancel()
    try checkLinkInput(owner)
    checkInlinePanelRestore(owner)
    print("인라인 문서·폴더·사본 생성, 이름 변경, 대상 고정과 링크 입력 통과")
}

@MainActor
private func checkSaveBeforeCreating(_ directory: URL) throws {
    let store = try WorkspaceStore(url: directory.appendingPathComponent("저장 확인.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "가나다라")])
    let doc = try store.create(.document, name: "회의록", parent: nil, rows: [row])
    try store.enableSync(server: AppChannel.dev.server, workspace: store.id, publish: true)
    let span = CRDTSpan(prefix: String(repeating: "8", count: 489), start: 12, count: 4)
    let spans = String(decoding: try JSONEncoder().encode([span]), as: UTF8.self)
    try store.db.run("INSERT INTO sync_crdt(row,spans) VALUES(?,?)", [row.id, spans])
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    guard let editor = owner.editor, let window = owner.window else { throw SyncFailure.invalid }
    window.orderFront(nil)
    defer { window.close() }
    editor.insertText("!", replacementRange: NSRange(location: 3, length: 0))
    owner.newWorkspaceDocument(nil)
    guard let draft = owner.sidebar.editing else { throw SyncFailure.invalid }
    draft.field.currentEditor()?.insertText("작업내역")
    draft.submit()

    guard let popover = draft.errorPopover, popover.isShown, popover.actionButton.title == "문서로 돌아가기",
          let help = draft.field.accessibilityHelp(), help.contains(doc.name), help.contains("글자 순서"),
          !help.contains("MiB"), try store.entries() == [doc], try store.load(doc.id).rows == [row] else {
        throw WorkspaceIssue("기존 문서의 저장 실패와 새 문서 이름 오류를 구분하지 못했습니다.")
    }
    popover.actionButton.performClick(nil)
    precondition(!popover.isShown && window.firstResponder === editor && editor.string == "가나다!라")
    precondition(owner.sidebar.editing === draft && draft.field.stringValue == "작업내역")

    // Replacing the final scalar can use the gap past the removed ID.
    editor.insertText("한글", replacementRange: NSRange(location: 3, length: 2))
    draft.focus()
    draft.submit()
    guard owner.sidebar.editing == nil, owner.activeEntry?.name == "작업내역",
          try store.load(doc.id).rows.first?.content.first?.text == "가나다한글",
          try store.entries().count == 2 else { throw SyncFailure.invalid }
    print("새 문서 만들기 전 저장 실패 안내, 기존 문서 복귀 및 이름 초안으로 다시 만들기 통과")
}

@MainActor
private func checkLinkInput(_ owner: WorkspaceWindow) throws {
    var opened: DocumentLink?
    var complete: ((Error?) -> Void)?
    let link = DocumentLink(document: UUID().uuidString, key: String(repeating: "a", count: 64))!
    let find = owner.panel.find
    owner.quickMove(nil)
    find.search.stringValue = "기존 검색"
    owner.editDocumentLink { value, completion in opened = value; complete = completion }
    guard let draft = find.linkEditor, owner.window?.firstResponder === draft.field.currentEditor() else {
        throw WorkspaceIssue("찾기 패널 안에서 링크 입력을 시작하지 못했습니다.")
    }
    draft.field.stringValue = "잘못된 주소"
    let initial = draft.height(for: 200)
    draft.submit()
    precondition(opened == nil && draft.height(for: 200) > initial)
    draft.field.stringValue = link.string
    draft.submit()
    precondition(draft.isBusy && opened == link)
    complete?(AccountError.notFound)
    precondition(!draft.isBusy && draft.field.stringValue == link.string)
    draft.submit()
    complete?(nil)
    precondition(find.linkEditor == nil && find.search.stringValue == "기존 검색")
}

@MainActor
private func checkInlinePanelRestore(_ owner: WorkspaceWindow) {
    let key = SidebarLayoutModel.defaultsKey
    let saved = UserDefaults.standard.object(forKey: key)
    defer { UserDefaults.standard.set(saved, forKey: key) }
    owner.panel.endSearch()
    owner.movePanel(.settings, to: .full(.left))
    owner.hidePanel(.pins)
    owner.editEntryName(.document(nil))
    precondition(owner.isPanelVisible(.settings) && owner.isPanelVisible(.pins))
    owner.sidebar.editing?.cancel()
    precondition(owner.isPanelVisible(.settings) && !owner.isPanelVisible(.pins))
    owner.editDocumentLink { _, _ in preconditionFailure("취소한 링크를 열었습니다.") }
    precondition(owner.isPanelVisible(.settings) && owner.panel.isSearching)
    owner.panel.find.linkEditor?.cancel()
    precondition(owner.isPanelVisible(.settings) && !owner.panel.isSearching)
    precondition(owner.sidebarLayout.visible(.right).isEmpty)

    owner.showPanel(.pins)
    owner.movePanel(.favorites, to: .split(.pins, above: false))
    owner.showPanel(.comments)
    owner.editEntryName(.document(nil))
    precondition(owner.sidebarModes(.right) == [.pins, .favorites])
    owner.dock.resize(.right, heights: [400, 200])
    owner.sidebar.editing?.cancel()
    precondition(owner.sidebarModes(.right) == [.comments])
    owner.showPanel(.pins)
    precondition(owner.sidebarLayout.weights(.right) == SidebarLayoutModel.load().weights(.right))
    precondition(owner.sidebarLayout.weights(.right) == [2.0 / 3, 1.0 / 3])
}
