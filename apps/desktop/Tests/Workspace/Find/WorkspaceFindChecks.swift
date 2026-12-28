import AppKit

@MainActor
func checkWorkspaceFind() async throws {
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    try await checkFindScrolling(in: fixture)
    let store = try fixture.store("찾기 통합")
    defer { clearNavigationHistory(store) }
    let file = fixture.directory.appending(component: "예시.txt")
    try Data("파일 내부 전용".utf8).write(to: file)
    let asset = try store.importAsset(file)
    let link = try store.create(.file, name: "원본", parent: nil, assetID: asset)
    let folder = try store.create(.folder, name: "문서함", parent: nil)
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "검토")])
    let attached = WorkspaceRow(depth: 1, content: [
        .init(type: .text, text: "앞😀"),
        .init(type: .file, assetID: asset, name: "첨부파일.txt", caption: "첨부 설명"),
        .init(type: .text, text: "오후"),
        .init(type: .text, text: "반차"),
        .init(type: .link, fileID: link.id, name: "참고 링크", caption: "링크 설명")
    ])
    let code = WorkspaceRow(depth: 1, content: [
        .init(type: .style, style: .code), .init(type: .text, text: "시작\n반복 반복")
    ])
    let doc = try store.create(.document, name: "자료", parent: folder.id, rows: [row, attached, code])
    let owner = WorkspaceWindow(store: store)
    let window = owner.window!
    defer { window.close() }
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    try owner.start()
    let editor = owner.editor!
    editor.allowsMotion = false
    let segment = CommentSegment.capture(rowID: row.id, text: "검토", range: .init(location: 0, length: 2))!
    let comments = owner.syncUI.comments
    let thread = try comments.add(documentID: doc.id, anchor: CommentAnchor(segments: [segment]), body: "첫 의견")
    try comments.edit(thread, in: thread, body: "바꾼 의견")
    try comments.reply(to: thread, body: "질문 답변 답변")
    try comments.reply(to: thread, body: "지울 내용")
    let before = try comments.threads()[0].messages
    try comments.delete(before[2].id, in: thread)
    try comments.resolve(thread, resolved: true)
    let local = try await FindSource(owner: owner).local(editing: nil)
    let texts = local.items.map(\.text)
    precondition(!texts.contains("첫 의견") && !texts.contains("지울 내용") && !texts.contains("파일 내부 전용"))
    precondition(texts.contains("바꾼 의견") && texts.contains("첨부파일.txt") && texts.contains("링크 설명"))
    precondition(local.items.allSatisfy { $0.path == "찾기 통합 › 문서함 › 자료" })

    editor.collapseRow(nil)
    precondition(editor.lines.count == 1)
    owner.quickMove(nil)
    let list = owner.panel.find.list
    func query(_ text: String, count: Int) async throws {
        owner.quickMove(nil)
        owner.panel.search.input.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitForFind { list.items.count == count && list.items.first?.item.text.contains(text) == true }
    }
    try await query("반복", count: 2)
    list.select(1)
    precondition(editor.lines.count == 3 && editor.workspaceRowID == row.id)
    let matched = NSRange(location: editor.lines[2].start + 6, length: 2)
    precondition(editor.findRanges == [matched])
    owner.panel.cancel()
    precondition(editor.lines.count == 1 && editor.findRanges.isEmpty)
    try await query("반복", count: 2)
    list.select(1)
    list.activate()
    precondition(editor.findRanges == [matched] && editor.workspaceRowID == code.id)
    precondition(editor.selectedRange().location == matched.location && owner.panel.isSearching)
    try await query("첨부 설명", count: 1)
    list.activate()
    precondition(editor.findRanges == [NSRange(location: editor.lines[1].start + 3, length: 1)])
    try await query("오후반차", count: 1)
    list.activate()
    precondition(editor.findRanges == [NSRange(location: editor.lines[1].start + 4, length: 4)])
    try await query("참고 링크", count: 1)
    list.activate()
    precondition(editor.findRanges == [NSRange(location: editor.lines[1].start + 8, length: 1)])
    let caret = editor.selectedRange()
    owner.toggleNavigation(nil)
    precondition(owner.visiblePanel == nil)
    try await query("답변", count: 2)
    let input = owner.panel.search.input
    let panel = owner.commentUI.panel
    func checkPreview() {
        precondition(owner.visiblePanel == .search && window.firstResponder === input)
        precondition(panel.isHidden && panel.findHit == nil && editor.selectedRange() == caret)
        precondition(editor.findRanges == [NSRange(location: 0, length: 2)])
    }
    checkPreview()
    // A refresh may clear absolute ranges even when the selected occurrence still exists.
    let selected = list.selected!
    owner.invalidateFindPreview()
    precondition(editor.findRanges.isEmpty && owner.finding.tabs == nil)
    owner.refreshFindPreview(selected)
    checkPreview()
    input.doCommand(by: #selector(NSResponder.moveDown(_:)))
    checkPreview()
    precondition(list.selectedRow == 1 && owner.temporarilyRevealed)
    owner.panel.find.header.pin.performClick(nil)
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(owner.visiblePanel == nil && editor.findRanges.isEmpty && editor.selectedRange() == caret)
    owner.quickMove(nil)
    owner.panel.find.restorePin(at: 0)
    try await waitForFind { list.selectedRow == 1 }
    checkPreview()
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(owner.visiblePanel == nil && owner.commentUI.isDocumentOpen && !owner.temporarilyRevealed && !owner.finding.active)
    precondition(owner.commentUI.screen == .thread(thread) && editor.selectedRange() == NSRange(0..<0))
    precondition(panel.matchedRow != nil && panel.findHit?.ranges == [NSRange(location: 6, length: 2)])
    owner.rail.search.performClick(nil)
    try await waitForFind { list.selectedRow == 1 }
    precondition(owner.visiblePanel == .search && input.string == "답변" && panel.findHit == nil)
    list.select(0)
    list.activate()
    precondition(owner.visiblePanel == nil && owner.commentUI.isDocumentOpen && owner.commentUI.screen == .thread(thread))
    precondition(panel.findHit?.ranges == [NSRange(location: 3, length: 2)])
    panel.close.performClick(nil)
    precondition(owner.visiblePanel == nil && panel.findHit == nil)
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    editor.insertText("저장전편집", replacementRange: NSRange(location: NSNotFound, length: 0))
    precondition(window.isDocumentEdited)
    try await query("저장전편집", count: 1)
    precondition(editor.findRanges.first?.location == 0)
    owner.panel.cancel()
    print("찾기 본문·코드·첨부·링크, 최신 댓글과 답글, 접힘 복원과 저장 전 내용 통과")
}
