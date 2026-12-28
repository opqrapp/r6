import AppKit

@MainActor
func checkTabDocumentGestures() throws {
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

    let initial = owner.paneLayout
    target.updateAccess(CollaborationAccess(role: .editor, documentID: note.id))
    bar.addDocument.performClick(nil)
    precondition(window.subtitle.contains("권한") && owner.paneLayout == initial && owner.store === store)
    target.updateAccess(CollaborationAccess(role: .editor, documentID: nil))
    precondition(bar.addDocument.toolTip?.contains("기획") == true)
    precondition(bar.addDocument.accessibilityLabel() == bar.addDocument.toolTip)
    bar.addDocument.performClick(nil)
    func checkNewTab(_ name: String, count: Int) throws {
        let items = try team.entries()
        let personal = try store.entries()
        guard let added = owner.activeEntry, let editor = owner.editor,
              owner.space === target, added.name == name, added.parent == folder.id,
              items.count == count, personal.count == 1, owner.paneLayout.activePane == lower,
              owner.paneLayout.activeGroup?.tabs.last == owner.paneLayout.activeTab,
              owner.paneLayout.previewTabID == recent, owner.sidebar.editing == nil,
              editor.string.isEmpty, editor.selectedRange() == NSRange(location: 0, length: 0),
              window.firstResponder === editor else {
            throw WorkspaceIssue("탭 줄에서 새 문서의 위치, 이름, 일반 탭 또는 본문 커서가 잘못됐습니다.")
        }
    }
    try checkNewTab("제목 없음 - 2", count: 5)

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
    try checkNewTab("제목 없음 - 4", count: 6)
    print("패널별 새 문서 버튼·여백 더블클릭, 다른 공간의 생성 권한·번호·본문 포커스 통과")
}
