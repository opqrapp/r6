import AppKit

/// Clicking a row bypasses arrow-key preview. The search must stay in the
/// window where it began, even when the matching document lives in another.
@MainActor
func checkDetachedFindPanel(_ directory: URL) async throws {
    let store = try WorkspaceStore(url: directory.appending(component: "분리된 검색.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let query = "결론📌"
    let text = "초안 \(query) · 최종 \(query)"
    func create(_ name: String, _ body: String) throws -> WorkspaceEntry {
        let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: body)])
        return try store.create(.document, name: name, parent: nil, rows: [row])
    }
    let home = try create("시작", query)
    let target = try create("회의", text)
    let owner = WorkspaceWindow(store: store)
    defer { owner.close() }
    let window = owner.window!
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    try owner.start()
    try owner.openPaneTab(home.id)
    try owner.openPaneTab(target.id)
    let tab = owner.paneLayout.activeTab!.id
    guard let child = owner.detachTab(tab, at: CGPoint(x: 450, y: 480)) else {
        throw WorkspaceIssue("검색 검사에서 회의 문서를 분리하지 못했습니다.")
    }
    defer { child.close() }
    child.window?.alphaValue = 0
    child.window?.ignoresMouseEvents = true
    let detached = child.paneLayout
    let source = child.editor!
    let selection = NSRange(0..<2)
    source.setSelectedRange(selection)
    window.setContentSize(NSSize(width: 900, height: 600))
    window.makeKeyAndOrderFront(nil)
    owner.quickMove(nil)
    let find = owner.panel.find
    let input = find.search.input
    let list = find.list
    input.insertText(query, replacementRange: NSRange(location: NSNotFound, length: 0))
    try await waitForFind { !owner.finding.isLoading && list.items.count == 3 && find.searchTask == nil }
    let results = list.items
    guard owner.currentID == home.id, owner.finding.tabs == nil, list.selectedRow == 0,
          results[2].item.id.documentID == target.id, results[2].occurrence == 1,
          let session = child.current, !session.hasMultipleViews else {
        throw WorkspaceIssue("목록 클릭 전에 다른 창의 문서가 열렸습니다.")
    }

    try clickFindResult(list, row: 2)
    try await waitForFind { owner.currentID == target.id && window.firstResponder === owner.editor }
    let layout = owner.paneLayout
    let caret = NSRange(location: (text as NSString).range(of: query, options: .backwards).location, length: 0)
    guard let editor = owner.editor, editor !== source, owner.current === session,
          layout.previewTabID == nil, owner.finding.preview == nil, editor.selectedRange() == caret else {
        throw WorkspaceIssue("다른 창의 문서를 검색 중인 창에서 열거나 두 번째 일치로 이동하지 못했습니다.")
    }
    checkFindRefocus(owner, query: query, hits: results, row: 2)
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(owner.paneLayout == layout && editor.selectedRange() == caret && window.firstResponder === editor)
    precondition(child.paneLayout == detached && child.editor === source && source.selectedRange() == selection)
}
