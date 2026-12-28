import AppKit

@MainActor
func checkSeededInbox(seed: UInt64) throws {
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    let store = try fixture.store("인박스")
    defer { clearNavigationHistory(store) }
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "검토")])
    let document = try store.create(.document, name: "초안", parent: nil, rows: [row])
    let anchor = CommentAnchor(segments: [
        CommentSegment(rowID: row.id, start: 0, quote: "검토", prefix: "", suffix: "")
    ])
    let log = try CommentStore(store)
    let me = log.userID
    let peer = UUID().uuidString
    let thread = UUID().uuidString
    let mention = UUID().uuidString
    var random = EditRandom(state: seed)
    let count = random.pick([4, 39, 40, 42, 48])
    let events = try (1...count).map { sequence in
        let post = CommentOperation(id: sequence == 1 ? thread : sequence == 2 ? mention : UUID().uuidString,
                                    threadID: thread, documentID: document.id, anchor: sequence == 1 ? anchor : nil,
                                    body: "논의 \(sequence)", mentions: sequence == 2 ? [me] : [])
        return try inboxEvent(post, seq: sequence, author: sequence == 1 ? me : peer)
    }
    try log.receive(events)
    let owner = WorkspaceWindow(store: store)
    defer { owner.close() }
    try owner.start()
    let list = owner.commentUI.inbox.list
    guard list.items.first?.message.id == mention, list.items.first?.unread == true,
          let tab = owner.paneLayout.activeTab?.id,
          let child = owner.detachTab(tab, at: CGPoint(x: 480, y: 430)) else {
        throw WorkspaceIssue("시드 \(seed) 멘션이 있는 유일한 탭을 분리하지 못했습니다.")
    }
    defer { child.close() }
    let name = random.pick(["새 문서", "다듬은 안건", "📚 자료"])
    try store.update(document.id, name: name, parent: nil)
    let other = try store.create(.document, name: "대조본", parent: nil)
    try child.refresh()
    try child.openPaneTab(other.id)
    let cell = list.tableView(list, viewFor: list.tableColumns.first, row: 0)
    guard owner.currentID == nil, cell?.toolTip?.contains(name) == true else {
        throw WorkspaceIssue("시드 \(seed) 마지막 탭을 분리한 원래 창의 인박스에 이전 문서 이름이 남았습니다.")
    }

    list.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    guard try log.threads().first?.unread == true else {
        throw WorkspaceIssue("시드 \(seed) 인박스 항목을 선택만 했는데 읽음 처리했습니다.")
    }
    list.activate()
    let ui = child.commentUI
    guard child.currentID == document.id, owner.currentID == nil, ui.screen == .thread(thread),
          ui.panel.inboxMessage == mention, ui.panel.matchedRow != nil, try log.threads().first?.unread == false else {
        throw WorkspaceIssue("시드 \(seed) 분리 창의 답글 \(count)개 중 멘션으로 이동하지 못했습니다.")
    }
    if ui.isPopupOpen { ui.toggleDocument() }
    let draft = random.pick(["회신", "다음 주에 볼게요", "👍"])
    ui.panel.composer.input.insertText(draft, replacementRange: NSRange(location: NSNotFound, length: 0))
    try child.openDocument(other.id)
    try child.openDocument(document.id)
    guard ui.isDocumentOpen, ui.screen == .thread(thread), ui.panel.inboxMessage == mention,
          ui.panel.composer.input.string == draft else {
        throw WorkspaceIssue("시드 \(seed) 탭 전환 후 인박스에서 열린 대화나 답글 초안이 바뀌었습니다.")
    }
    try checkCoveredQuote(child, document: document.id, other: other.id, thread: thread, draft: draft)
    print("시드 \(seed) 인박스 이름 갱신, 분리 창의 \(count)개 메시지 중 멘션 열기와 답글 초안 복원 통과")
}

@MainActor
private func checkCoveredQuote(_ child: WorkspaceWindow, document: String, other: String,
                               thread: String, draft: String) throws {
    let ui = child.commentUI
    guard let window = child.window, let editor = child.editor, let pane = child.paneLayout.activePane,
          !editor.isHiddenOrHasHiddenAncestor, let quote = ui.panel.quote?.button else {
        throw WorkspaceIssue("분리한 창에서 본문과 댓글 인용을 나란히 표시할 수 없습니다.")
    }
    quote.performClick(nil)
    guard ui.isDocumentOpen, window.firstResponder === editor else {
        throw WorkspaceIssue("본문이 보이는데 인용으로 이동하며 댓글창을 닫았습니다.")
    }
    if child.anySidebarVisible { child.toggleNavigation(nil) }
    window.setContentSize(NSSize(width: 780, height: 540))
    window.contentView?.layoutSubtreeIfNeeded()
    try child.openInPane(other, at: pane, direction: .right)
    child.performPaneAction(.activate(pane))
    window.contentView?.layoutSubtreeIfNeeded()
    ui.panel.restorePosition(0)
    guard child.currentID == document, ui.isDocumentOpen, editor.isHiddenOrHasHiddenAncestor,
          let link = ui.panel.quote?.button, !link.visibleRect.isEmpty else {
        throw WorkspaceIssue("작은 페인에서 본문을 가린 댓글창의 인용을 찾지 못했습니다.")
    }
    let focusedWhileHidden = window.firstResponder === editor
    link.performClick(nil)
    let covered = editor.isHiddenOrHasHiddenAncestor
    let focused = window.firstResponder === editor
    let retained = ui.hasDrafts
    ui.open(thread)
    let restored = ui.panel.composer.input.string == draft
    guard !focusedWhileHidden, !covered, focused, retained, restored else {
        throw WorkspaceIssue("분할 활성화 시 숨은 본문 포커스 \(focusedWhileHidden), 인용 클릭 후 본문 가림 \(covered), " +
                             "포커스 \(focused), 초안 보존 \(retained), 재개 후 일치 \(restored)")
    }
}
