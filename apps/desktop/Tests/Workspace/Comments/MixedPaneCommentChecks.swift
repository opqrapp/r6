import AppKit

@MainActor
func checkMixedPaneComments() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(component: UUID().uuidString)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    let a = try WorkspaceStore(url: root.appending(component: "A"), create: true)
    let b = try WorkspaceStore(url: root.appending(component: "B"), create: true)
    defer {
        clearNavigationHistory(a)
        clearNavigationHistory(b)
    }
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "안건")])
    let note = try a.create(.document, name: "회의록", parent: nil, rows: [row])
    try b.localWrite { edits in edits.append(try b.insert(note, rows: [row])) }
    let segment = CommentSegment(rowID: row.id, start: 0, quote: "안건", prefix: "", suffix: "")
    let anchor = CommentAnchor(segments: [segment])
    func addThread(in store: WorkspaceStore) throws -> String {
        let comments = WorkspaceComments()
        comments.open(store)
        return try comments.add(documentID: note.id, anchor: anchor, body: store.name)
    }
    let first = try addThread(in: a)
    let second = try addThread(in: b)
    let owner = WorkspaceWindow(store: a)
    defer { owner.close() }
    owner.window?.setContentSize(CGSize(width: 1_220, height: 740))
    try owner.start()
    owner.window?.contentView?.layoutSubtreeIfNeeded()
    try owner.openDocument(note.id)
    let left = owner.paneLayout.activePane!
    let firstTab = owner.paneLayout.activeTab!.id
    let ui = owner.commentUI
    let input = ui.panel.composer.input
    ui.open(first)
    input.string = "첫째 초안"
    let other = PaneWorkspace(store: b)
    try owner.openDocument(note.id, in: other)
    let secondTab = owner.paneLayout.activeTab!.id
    owner.performPaneAction(.splitTab(secondTab, left, .right))
    let right = owner.paneLayout.activePane!
    precondition(left != right)
    ui.open(second)
    precondition(input.string.isEmpty)
    input.string = "둘째 초안"
    owner.activateTab(firstTab)
    precondition(ui.screen == .thread(first) && input.string == "첫째 초안")

    // The inactive tile follows its own comment stream even when row and document IDs match.
    _ = try other.sync.comments.add(documentID: note.id, anchor: anchor, body: "추가")
    for _ in 0..<100 {
        if owner.paneView.tiles[right]?.commentButton.title == "댓글 2" { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    precondition(owner.paneView.tiles[right]?.commentButton.title == "댓글 2")
    precondition(owner.paneView.tiles[left]?.commentButton.title == "댓글 1")

    let child = owner.detachTab(secondTab, at: CGPoint(x: 230, y: 470))!
    defer { if owner.detachedWindows.contains(where: { $0 === child }) { child.close() } }
    child.commentUI.open(second)
    precondition(child.commentUI.panel.composer.input.string == "둘째 초안")
    precondition(input.string == "첫째 초안")
    precondition(child.transferTab(secondTab, to: owner, at: 1))
    ui.open(second)
    precondition(input.string == "둘째 초안")
    owner.activateTab(firstTab)
    precondition(input.string == "첫째 초안")
    print("워크스페이스 간 댓글 목록과 탭 분리·합치기 중 답글 초안 보존 통과")
}
