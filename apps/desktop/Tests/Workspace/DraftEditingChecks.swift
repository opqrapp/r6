import AppKit

func checkDraftPageCreation(_ directory: URL) throws {
    let store = try WorkspaceStore(url: directory.appending(component: "초안 페이지.r6workspace"), create: true)
    let folder = try store.create(.folder, name: "기획", parent: nil)
    let ordinary = try store.create(.document, name: "회의", parent: nil)
    let before = try store.entries()
    try store.prepareDraftFolder()
    let source = try store.createDraft(name: "원본", parent: folder.id)
    let personal = try store.privateTabStore()
    let page = WorkspaceEntry(id: UUID().uuidString, parent: nil, name: "세부 기획",
                              kind: .document, revision: 1, visibility: .draft)
    func link(in destination: WorkspaceStore, from entry: WorkspaceEntry) throws {
        var row = try destination.load(entry.id).rows[0]
        row.content = [.init(type: .link, fileID: page.id, name: page.name)]
        let request = WorkspaceSaveRequest(id: entry.id, revision: entry.revision, changes: .content([row]))
        _ = try destination.save(request, creating: page)
    }

    do {
        try link(in: store, from: ordinary)
        preconditionFailure("일반 저장소에 초안 페이지가 생성되었습니다.")
    } catch WorkspaceStoreError.invalidEntry {}
    var stale = source
    stale.revision += 1
    do {
        try link(in: personal, from: stale)
        preconditionFailure("이전 판의 링크와 초안 페이지를 함께 저장했습니다.")
    } catch WorkspaceStoreError.conflict {}
    try link(in: personal, from: source)
    guard let added = try store.explorerEntries().first(where: { $0.id == page.id }),
          added.isDraft, added.parent == folder.id, try store.entries() == before,
          try personal.load(source.id).rows[0].content.first?.fileID == added.id,
          try personal.load(added.id).rows[0].content.first?.text == page.name else {
        throw WorkspaceIssue("새 페이지가 원본 초안의 위치나 비공개 범위를 이어받지 못했습니다.")
    }
}

@MainActor
func checkDraftEntryEditing(_ directory: URL) throws {
    let store = try WorkspaceStore(url: directory.appending(component: "초안 편집.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let folder = try store.create(.folder, name: "보관", parent: nil)
    let ordinary = try store.create(.document, name: "공유 자료", parent: nil)
    let before = try store.entries()
    try store.prepareDraftFolder()
    let owner = WorkspaceWindow(store: store)
    defer { owner.window?.close() }
    try owner.start()
    guard let drafts = owner.space.draftEntries.first(where: { $0.kind == .folder }) else {
        throw SyncFailure.invalid
    }
    try owner.commitName(.rename(drafts), name: "작성 중") {}
    guard let renamed = owner.space.draft(drafts.id), renamed.name == "작성 중" else { throw SyncFailure.invalid }
    try owner.moveEntry(renamed, to: folder.id)
    do {
        try owner.commitName(.document(renamed), name: "위치 바뀜") {}
        preconditionFailure("위치가 바뀐 초안 폴더에 문서를 생성했습니다.")
    } catch SidebarNameFailure.unavailable {}
    guard let moved = owner.space.draft(drafts.id), moved.parent == folder.id else { throw SyncFailure.invalid }
    try owner.commitName(.document(moved), name: "계획") {}
    guard let source = owner.activeEntry, source.isDraft, source.parent == drafts.id,
          let editor = owner.editor, let personal = owner.current?.privateStore else { throw SyncFailure.invalid }
    editor.insertText("남겨 둔 메모", replacementRange: NSRange(location: NSNotFound, length: 0))
    let selection = editor.selectedRange()
    try owner.saveCurrent()
    guard owner.activeEntry?.isDraft == true, owner.current?.isPrivateTab == true, owner.canComment,
          owner.editor === editor, editor.selectedRange() == selection, try store.entries() == before,
          try personal.load(source.id).rows.first?.content.first?.text == "남겨 둔 메모" else {
        throw WorkspaceIssue("초안을 저장하면서 위치나 편집 상태가 달라졌습니다.")
    }
    try owner.commitName(.rename(source), name: "새 계획") {}
    guard let updated = owner.activeEntry, updated.name == "새 계획" else { throw SyncFailure.invalid }
    try owner.moveEntry(updated, to: folder.id)
    guard let relocated = owner.activeEntry, relocated.isDraft, relocated.parent == folder.id,
          owner.editor === editor, try personal.privateRevision(source.id) == owner.currentRevision else {
        throw WorkspaceIssue("초안을 옮긴 뒤 열린 편집기나 저장 판이 달라졌습니다.")
    }
    try owner.commitName(.copy(relocated), name: "새 계획 사본") {}
    guard let copy = owner.activeEntry, copy.isDraft, copy.id != source.id, copy.parent == folder.id,
          try personal.load(copy.id).rows[0].content.first?.text == "남겨 둔 메모" else { throw SyncFailure.invalid }
    try owner.transferBranch(to: relocated, copy: true)
    do {
        try owner.transferBranch(to: ordinary, copy: true)
        preconditionFailure("비공개 가지가 일반 문서로 복사되었습니다.")
    } catch WorkspaceStoreError.invalidEntry {}
    guard try store.entries() == before, try personal.load(source.id).rows.count == 2 else {
        throw SyncFailure.invalid
    }
    try owner.moveEntry(ordinary, to: drafts.id)
    try owner.commitName(.folder(moved), name: "검토") {}
    let entries = try store.entries()
    guard entries.contains(where: { $0.id == ordinary.id && $0.parent == drafts.id }),
          entries.contains(where: { $0.kind == .folder && $0.name == "검토" && $0.parent == drafts.id }),
          !entries.contains(where: { $0.id == source.id || $0.id == copy.id }),
          owner.space.explorerEntries.filter({ $0.id == drafts.id }) == [moved],
          owner.space.explorerPath(ordinary.id) == "보관  ›  작성 중  ›  공유 자료" else {
        throw WorkspaceIssue("초안 폴더 안의 일반 항목 위치나 공개 범위가 달라졌습니다.")
    }
    print("초안 폴더 위치 재확인, 초안 이름 변경·이동·문서와 가지 복사, 일반 저장소 격리 통과")
}

@MainActor
func checkDraftSaveShortcut(_ owner: WorkspaceWindow, menu: NSMenu, center: DesktopCommandCenter) async throws {
    guard let window = owner.window, let pane = owner.paneLayout.activePane else { throw SyncFailure.invalid }
    let store = owner.store
    let ordinary = try store.entries()
    try store.prepareDraftFolder()
    owner.showPanel(.pins)
    try owner.refresh()
    owner.createTabDocument(in: pane)
    guard let draft = owner.activeEntry, draft.isDraft, let tab = owner.paneLayout.activeTab?.id,
          let session = owner.current, let personal = session.privateStore, let editor = owner.editor,
          window.makeFirstResponder(editor) else { throw WorkspaceIssue("초안 탭을 열지 못했습니다.") }

    func showsDraftIcon(_ tab: UUID) -> Bool {
        owner.paneView.tabs[tab]?.subviews.contains {
            !$0.isHidden && ($0 as? NSImageView)?.image === PrivateTabIcon.image
        } == true
    }
    func pressSave() throws {
        let event = window.shortcutKey(1, "s", .command)
        guard window.isKeyWindow, window.firstResponder === owner.editor,
              !owner.commandChord.handle(event, in: owner, using: center),
              menu.performKeyEquivalent(with: event) else {
            throw WorkspaceIssue("본문에서 ⌘S가 파일 메뉴의 저장 명령으로 전달되지 않았습니다.")
        }
    }

    let text = "주말 계획"
    editor.insertText(text, replacementRange: editor.selectedRange())
    try await eventuallyShared("초안 자동 저장") { !session.dirty && session.revision > draft.revision }
    guard owner.activeEntry?.isDraft == true, showsDraftIcon(tab),
          try personal.load(draft.id).rows.first?.content.first?.text == text else {
        throw WorkspaceIssue("자동 저장만으로 초안 상태가 바뀌었거나 본문이 저장되지 않았습니다.")
    }

    // Explicit save must still work after autosave has cleared the dirty flag.
    let selection = NSRange(location: 0, length: 2)
    editor.setSelectedRange(selection)
    try pressSave()
    guard let saved = owner.activeEntry, saved.visibility == .personal, saved.isPrivateEntry, !saved.isDraft,
          saved.id == draft.id, saved.name == draft.name, saved.parent == draft.parent,
          session.isPrivateTab, session.privateForm == nil, !session.privateActionPending,
          owner.current === session, owner.editor === editor, editor.selectedRange() == selection,
          owner.paneLayout.activeTab?.id == tab, !showsDraftIcon(tab), window.attachedSheet == nil,
          try personal.privateRevision(saved.id) == session.revision, try store.entries() == ordinary else {
        throw WorkspaceIssue("⌘S로 저장한 뒤 초안 표시, 위치, 공개 범위 또는 편집 상태가 잘못됐습니다.")
    }

    window.closePaneOrWindow(nil)
    guard window.attachedSheet == nil, owner.panes.contents[tab] == nil,
          try store.explorerEntries().contains(where: { $0.id == saved.id && $0.visibility == .personal }) else {
        throw WorkspaceIssue("저장된 개인 문서를 닫을 때 삭제 확인창이 뜨거나 문서가 사라졌습니다.")
    }
    try owner.openSidebarDocument(saved.id, keepOpen: true)
    guard let reopened = owner.editor, let next = owner.paneLayout.activeTab?.id,
          owner.activeEntry?.visibility == .personal, !showsDraftIcon(next), reopened.string == text else {
        throw WorkspaceIssue("다시 연 개인 문서의 내용이나 저장 상태가 다릅니다.")
    }
    let suffix = " 추가"
    reopened.insertText(suffix, replacementRange: NSRange(location: text.utf16.count, length: 0))
    try pressSave()
    guard owner.activeEntry?.visibility == .personal, owner.current?.dirty == false,
          try personal.load(saved.id).rows.first?.content.first?.text == text + suffix,
          try store.entries() == ordinary else {
        throw WorkspaceIssue("다시 연 개인 문서의 추가 편집을 저장하지 못했습니다.")
    }
    print("자동 저장 후 ⌘S로 개인 문서 저장, 닫기·재열기·추가 편집과 저장 통과")
}
