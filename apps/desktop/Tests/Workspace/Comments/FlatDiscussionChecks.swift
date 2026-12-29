import AppKit

@MainActor
func checkFlatDiscussions() throws {
    let url = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let store = try WorkspaceStore(url: url, create: true)
    defer { clearNavigationHistory(store) }
    let log = WorkspaceComments()
    log.open(store)
    let text = "출시 계획"
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: text)])
    let doc = try store.create(.document, name: text, parent: nil, rows: [row])
    let segment = CommentSegment(rowID: row.id, start: 0, quote: text, prefix: "", suffix: "")
    let anchor = CommentAnchor(segments: [segment])
    func add(_ topic: String, count: Int) throws -> [String] {
        let id = try log.add(documentID: doc.id, anchor: anchor, body: topic)
        var ids = [id]
        for i in 2...count { ids.append(try log.reply(to: id, body: "\(topic) \(i)")) }
        return ids
    }
    let short = try add("목표", count: 3)
    let partial = try add("일정", count: 7)
    let long = try add("검토", count: 13)
    let owner = WorkspaceWindow(store: store)
    let window = owner.window!
    defer { window.close() }
    try owner.start()
    try owner.openDocument(doc.id)
    window.setContentSize(NSSize(width: 1_100, height: 670))
    let ui = owner.commentUI
    let panel = ui.panel
    func rows() -> [NSView] {
        window.contentView?.layoutSubtreeIfNeeded()
        return panel.list.arrangedSubviews
    }
    func button(_ prefix: String, _ thread: [String]) -> NSButton? {
        rows().first { $0.identifier?.rawValue == prefix + thread[0] } as? NSButton
    }
    func check(_ thread: [String], _ count: Int) {
        let ids = thread.map { "comment-" + $0 }
        let visible = rows().compactMap { $0.identifier?.rawValue }.filter { ids.contains($0) }
        precondition(visible == Array(ids.prefix(count)))
        precondition((button("more-", thread) != nil) == (count < thread.count))
        precondition(panel.back.isHidden && ui.isDocumentOpen && !ui.isPopupOpen)
    }

    ui.showList()
    check(short, 3)
    check(partial, 3)
    check(long, 3)
    button("more-", long)!.performClick(nil)
    check(long, 8)
    check(partial, 3)
    precondition(ui.screen == .list)
    panel.close.performClick(nil)
    ui.showList()
    check(long, 8)
    check(partial, 3)
    button("more-", long)!.performClick(nil)
    check(long, 13)
    button("more-", partial)!.performClick(nil)
    check(partial, 7)
    check(short, 3)

    // Switching inputs keeps all threads on screen and restores each private draft.
    let input = panel.composer.input
    button("reply-", short)!.performClick(nil)
    precondition(window.firstResponder === input && ui.screen == .thread(short[0]))
    input.insertText("작성 중", replacementRange: NSRange(location: NSNotFound, length: 0))
    button("reply-", partial)!.performClick(nil)
    precondition(input.string.isEmpty && ui.screen == .thread(partial[0]))
    button("reply-", short)!.performClick(nil)
    precondition(input.string == "작성 중" && window.firstResponder === input)
    check(long, 13)
    check(partial, 7)
    panel.close.performClick(nil)
    ui.showList()
    check(long, 13)
    check(partial, 7)
    print("한 화면에서 토의별 첫 3개, 5개씩 펼치기, 마지막 묶음과 재방문·초안 복원 통과")
}
