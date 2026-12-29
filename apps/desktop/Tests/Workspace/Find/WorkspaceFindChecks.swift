import AppKit

@MainActor
func checkWorkspaceFind() async throws {
    try await checkPrivateTabFind()
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    #if !R6_RELEASE
    try await checkFindExample(in: fixture.directory)
    try await checkExampleNavigation(in: fixture.directory)
    #endif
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

    precondition(local.items.first { $0.text == "첨부파일.txt" }?.displayPath == "자료 › 검토")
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
    precondition(editor.lines.count == 3 && editor.findMatches?.folded[editor.outline.rows[0].id] == 2)
    list.select(1)
    precondition(editor.lines.count == 3 && editor.workspaceRowID == row.id)
    let matched = NSRange(location: editor.lines[2].start + 6, length: 2)
    precondition(editor.findRanges == [matched])
    owner.panel.cancel()
    precondition(editor.lines.count == 1 && editor.findRanges.isEmpty)
    try await query("반복", count: 2)
    list.select(1)
    list.activate()
    func checkOpened(at position: Int) {
        precondition(owner.panel.isSearching && owner.finding.active && list.selected != nil)
        precondition(editor.findRanges.isEmpty && editor.findMatches == nil)
        precondition(editor.selectedRange() == NSRange(location: position, length: 0) && window.firstResponder === editor)
    }
    precondition(editor.workspaceRowID == code.id && editor.lines.count == 3)
    checkOpened(at: matched.location)
    try await query("첨부 설명", count: 1)
    list.activate()
    checkOpened(at: editor.lines[1].start + 3)
    try await query("오후반차", count: 1)
    list.activate()
    checkOpened(at: editor.lines[1].start + 4)
    try await query("참고 링크", count: 1)
    list.activate()
    checkOpened(at: editor.lines[1].start + 8)
    let caret = editor.selectedRange()
    owner.panel.cancel()
    if owner.anySidebarVisible { owner.toggleNavigation(nil) }
    precondition(owner.visiblePanel == nil)
    try await query("답변", count: 2)
    let input = owner.panel.search.input
    let panel = owner.commentUI.panel
    func checkPreview() {
        precondition(owner.visiblePanel == .search && window.firstResponder === input)
        precondition(panel.isHidden && panel.findHit == nil && editor.selectedRange() == caret)
        precondition(!owner.detail.findComment.isHidden && owner.detail.findComment.passage.stringValue.contains("답변"))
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
    let replies = list.items
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(owner.visiblePanel == .search && owner.commentUI.isDocumentOpen && owner.finding.active)
    precondition(owner.commentUI.screen == .thread(thread) && editor.selectedRange() == NSRange(0..<0))
    precondition(panel.matchedRow != nil && panel.findHit?.ranges == [NSRange(location: 6, length: 2)])
    checkFindRefocus(owner, query: "답변", hits: replies, row: 1)
    precondition(owner.commentUI.isDocumentOpen && panel.findHit?.ranges == [NSRange(location: 6, length: 2)])
    list.select(0)
    precondition(panel.findHit == nil)
    list.activate()
    precondition(owner.visiblePanel == .search && owner.commentUI.isDocumentOpen && owner.commentUI.screen == .thread(thread))
    precondition(panel.findHit?.ranges == [NSRange(location: 3, length: 2)])
    panel.close.performClick(nil)
    precondition(owner.visiblePanel == .search && panel.findHit == nil)
    owner.panel.cancel()
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    editor.insertText("저장전편집", replacementRange: NSRange(location: NSNotFound, length: 0))
    precondition(window.isDocumentEdited)
    try await query("저장전편집", count: 1)
    precondition(editor.findRanges.first?.location == 0)
    owner.panel.cancel()
    print("찾기 본문·코드·첨부·링크, 최신 댓글과 답글, 접힘 복원과 저장 전 내용 통과")
}

#if !R6_RELEASE
@MainActor
private func checkExampleNavigation(in root: URL) async throws {
    let example = try FindExample(in: root)
    let owner = try example.makeWindow()
    defer {
        owner.window?.close()
        clearNavigationHistory(example.store)
    }
    let editor = owner.editor!
    let selection = editor.selectedRange()
    let layout = owner.paneLayout
    precondition((editor.string as NSString).substring(with: selection) == "사용성 조사")
    owner.quickMove(nil)
    let find = owner.panel.find
    find.loadExample(pins: FindExample.pins, recent: FindExample.recent, query: FindExample.query)
    try await waitForFind { find.list.items.count == 10 && !owner.finding.isLoading && find.searchTask == nil }
    let input = find.search.input
    precondition(input.selectedRange() == NSRange(2..<2) && find.footer.count.stringValue == "1/10")
    precondition(owner.sidebarModes(.left) == [.search] && owner.sidebarModes(.right) == [.pins])
    owner.hidePanel(.pins)
    precondition(find.footer.path.title == "회의록 › 맥" && find.list.selectedRow == 0)
    for index in 1...8 {
        input.doCommand(by: #selector(NSResponder.moveDown(_:)))
        precondition(find.list.selectedRow == index && owner.currentID == find.list.selected?.item.id.documentID)
        precondition(owner.window?.firstResponder === input && editor.selectedRange() == selection)
        precondition(owner.paneLayout.tabs.count == layout.tabs.count + (index == 1 ? 0 : 1))
        precondition(find.footer.count.stringValue == "\(index + 1)/10")
        precondition(owner.detail.findComment.isHidden == (index != 4))
        guard let active = owner.editor, let range = active.findRanges.first else { throw SyncFailure.invalid }
        if index == 4 {
            precondition(owner.detail.findComment.passage.stringValue.contains("검색창"))
        } else if index == 5 {
            precondition(range.length == 1)
        } else {
            precondition((active.string as NSString).substring(with: range) == "검색")
        }
        if index == 7 || index == 8 {
            precondition(find.list.selected?.occurrence == index - 7)
            let phrase = index == 7 ? "검색 전에는" : "검색 후에는"
            precondition(range.location == (active.string as NSString).range(of: phrase).location)
        }
    }
    let results = find.list.items
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    guard let target = owner.editor, owner.panel.isSearching, owner.currentID != example.homeID else {
        throw WorkspaceIssue("예시의 두 번째 일치 위치를 열지 못했습니다.")
    }
    let expected = (target.string as NSString).range(of: "검색 후에는")
    precondition(expected.location != NSNotFound && target.selectedRange() == NSRange(location: expected.location, length: 0))
    checkFindRefocus(owner, query: FindExample.query, hits: results, row: 8)
    let confirmed = owner.paneLayout
    input.doCommand(by: #selector(NSResponder.moveDown(_:)))
    precondition(find.list.selectedRow == 9 && owner.editor !== target)
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(!owner.panel.isSearching && find.search.stringValue.isEmpty && find.list.items.isEmpty)
    precondition(owner.paneLayout == confirmed && owner.editor === target && owner.window?.firstResponder === target)
    precondition(target.selectedRange() == NSRange(location: expected.location, length: 0))
}
#endif
