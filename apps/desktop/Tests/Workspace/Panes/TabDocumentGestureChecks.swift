import AppKit

@MainActor
func checkTabDocumentGestures() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let store = try WorkspaceStore(url: directory.appending(component: "개인"), create: true)
    let team = try WorkspaceStore(url: directory.appending(component: "팀"), create: true)
    defer {
        clearNavigationHistory(store)
        clearNavigationHistory(team)
    }
    _ = try store.create(.document, name: "일정", parent: nil)
    let owner = WorkspaceWindow(store: store)
    defer { owner.close() }
    try owner.start()
    let window = owner.window!
    window.setContentSize(CGSize(width: 1_240, height: 760))
    window.contentView?.layoutSubtreeIfNeeded()
    let top = owner.paneLayout.activePane!
    owner.performPaneAction(.split(top, .down))
    let lower = owner.paneLayout.activePane!
    let original = owner.paneLayout.activeTab!.id
    let bar = owner.paneView.tabBar
    precondition(lower != top && bar.superview === owner.paneView.tiles[lower])

    // The newest tab is neither selected nor rightmost and belongs to another workspace.
    let folder = try team.create(.folder, name: "기획", parent: nil)
    let note = try team.create(.document, name: "자료", parent: folder.id)
    _ = try team.create(.folder, name: "제목 없음 - 1", parent: folder.id)
    _ = try team.create(.document, name: "제목 없음 - 3", parent: folder.id)
    let target = PaneWorkspace(store: team)
    try owner.openDocument(note.id, in: target, preview: true)
    let recent = owner.paneLayout.activeTab!.id
    owner.performPaneAction(.reorder(recent, 0))
    owner.activateTab(original)
    owner.activatePane(top)
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(owner.store === store && owner.paneLayout.group(lower)?.lastOpened == recent)
    let size = bar.frame.size
    bar.setFrameSize(CGSize(width: PaneLayout.minimumSize.width, height: size.height))
    bar.positionTabs()
    precondition(bar.tabs.count == 2 && bar.tabs.values.allSatisfy { !$0.isHidden && $0.frame.width >= 85 })
    bar.setFrameSize(size)
    bar.positionTabs()

    let active = owner.space
    precondition(bar.addDocument.toolTip?.contains("나만") == true)
    precondition(bar.addDocument.accessibilityLabel() == bar.addDocument.toolTip)
    bar.addDocument.performClick(nil)
    func checkNewTab(_ name: String, count: Int) throws {
        let items = try team.entries()
        let personal = try store.entries()
        guard let session = owner.current, session.isPrivateTab, let editor = owner.editor,
              owner.activeEntry == nil, owner.space === active, active.names[session.id] == name,
              items.count == 4, personal.count == 1, active.privateEntries.count == count,
              owner.paneLayout.activePane == lower,
              owner.paneLayout.activeGroup?.tabs.last == owner.paneLayout.activeTab,
              owner.paneLayout.previewTabID == recent, owner.sidebar.editing == nil,
              editor.string.isEmpty, editor.selectedRange() == NSRange(location: 0, length: 0),
              window.firstResponder === editor else {
            throw WorkspaceIssue("새 탭의 공간과 표시 이름, 목록 분리 또는 커서가 잘못됐습니다.")
        }
    }
    try checkNewTab("제목 없음 1", count: 1)
    let firstTab = owner.paneLayout.activeTab!.id

    let before = owner.paneLayout
    let point = CGPoint(x: bar.newTabAnchor.midX, y: bar.bounds.midY)
    let root = window.contentView!
    precondition(root.hitTest(bar.convert(point, to: root.superview)) === bar)
    func down(_ clicks: Int, at local: CGPoint) {
        let event = NSEvent.mouseEvent(with: .leftMouseDown, location: bar.convert(local, to: nil),
                                      modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber,
                                      context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        bar.mouseDown(with: event)
    }
    // A second click alone, or a pair starting outside the gap, must not create a document.
    down(2, at: point)
    down(1, at: CGPoint(x: 1, y: point.y))
    down(2, at: point)
    down(1, at: point)
    precondition(owner.paneLayout == before)
    down(2, at: point)
    try checkNewTab("제목 없음 2", count: 2)
    let second = owner.current!
    let editor = second.editor
    editor.insertText("여름 워크숍", replacementRange: editor.selectedRange())
    precondition(owner.tabDocumentMenu().item(withTitle: "제목 없음 2 · 여름 워크숍")?.image === PrivateTabIcon.image)
    precondition(owner.paneView.tabs[owner.paneLayout.activeTab!.id]?.title.stringValue == "제목 없음 2")
    editor.setSelectedRange(NSRange(location: 0, length: 2))
    owner.saveWorkspace(nil)
    guard let form = second.privateForm, let name = form.name else { throw WorkspaceStoreError.invalidEntry }
    precondition(name.field.stringValue == "여름 워크숍")
    name.cancel()
    precondition(second.privateForm == nil && owner.current === second && window.firstResponder === editor)
    precondition(editor.selectedRange() == NSRange(location: 0, length: 2))
    let tab = owner.paneLayout.activeTab!.id
    let more = owner.paneView.moreMenu()
    precondition(more.item(withTitle: "저장…")?.action == #selector(owner.saveWorkspace(_:)))
    precondition(more.item(withTitle: "즐겨찾기에 추가") == nil)
    more.performActionForItem(at: more.indexOfItem(withTitle: "오른쪽으로 분할"))
    precondition(second.hasMultipleViews)
    owner.performPaneAction(.closeTab(owner.paneLayout.activeTab!.id))
    precondition(!second.hasMultipleViews && active.isPrivateTab(second.id))
    owner.performPaneAction(.closeTab(tab))
    precondition(!active.isPrivateTab(second.id) && owner.closedPanes.isEmpty)
    owner.activateTab(firstTab)
    let first = owner.current!
    let originalEditor = first.editor
    originalEditor.insertText("워크숍 회의록", replacementRange: originalEditor.selectedRange())
    originalEditor.setSelectedRange(NSRange(location: 2, length: 0))
    owner.saveWorkspace(nil)
    guard let saveName = first.privateForm?.name else { throw WorkspaceStoreError.invalidEntry }
    saveName.submit()
    for _ in 0..<100 where first.privateActionPending { try await Task.sleep(for: .milliseconds(10)) }
    let created = try store.entries().first { $0.id == first.id }
    precondition(created?.name == "워크숍 회의록" && created?.parent == nil)
    precondition(owner.current === first && first.editor === originalEditor && !first.isPrivateTab)
    precondition(owner.paneLayout.activeTab?.id == firstTab && !active.isPrivateTab(first.id))
    precondition(originalEditor.isEditable && originalEditor.selectedRange() == NSRange(location: 2, length: 0))
    owner.activateTab(recent)
    target.updateAccess(CollaborationAccess(role: .viewer, documentID: note.id))
    bar.addDocument.performClick(nil)
    precondition(owner.current?.isPrivateTab == true && owner.editor?.isEditable == true)
    precondition(!owner.canOrganize && !owner.canComment)
    precondition(!owner.validateMenuItem(WorkspaceMenuCommand.addComment.menuItem()))
    print("패널별 개인 탭·검색 미리보기 분리·인라인 저장 취소·분할 및 닫기 통과")
}
