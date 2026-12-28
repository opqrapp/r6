import AppKit

@MainActor
func checkWorkspaceExplorerFind(_ app: WorkspaceApplication, owner: WorkspaceWindow,
                                workspace: String, document: String, text: String) async throws {
    guard let window = owner.window, let home = owner.remoteID, let original = owner.editor,
          let initial = owner.paneLayout.activeTab?.id, home != workspace else { throw SyncFailure.invalid }
    owner.keepTab(initial)
    let before = owner.paneLayout
    let find = owner.panel.find
    let input = find.search.input
    let enter = #selector(NSResponder.insertNewline(_:))

    func search(_ query: String, in id: String) async throws {
        owner.quickMove(nil)
        input.insertText(query, replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitForFind { find.list.selected?.item.id.workspaceID == id && find.searchTask == nil }
        guard find.list.selectedRow == 0, window.firstResponder === input,
              input.selectedRange() == NSRange(location: query.utf16.count, length: 0),
              find.search.stringValue == query, owner.finding.opening == nil else {
            throw WorkspaceIssue("검색만으로 문서를 열거나 검색 입력 위치를 잃었습니다.")
        }
    }

    // Changing the query invalidates a Return queued behind a workspace operation.
    let gate = AsyncStream<Void>.makeStream()
    defer { gate.continuation.finish() }
    app.runOperation { _ in
        for await _ in gate.stream {}
    }
    try await search(text, in: workspace)
    input.doCommand(by: enter)
    try await waitForFind { owner.finding.opening != nil }
    try await search(original.string, in: home)
    gate.continuation.finish()
    await app.operation?.value
    guard owner.paneLayout == before, owner.editor === original else { throw SyncFailure.invalid }

    // Direction keys only select a result. Return opens it in a regular tab.
    input.selectAll(nil)
    input.insertText("메모", replacementRange: NSRange(location: NSNotFound, length: 0))
    try await waitForFind { find.list.items.count == 2 && !owner.finding.isLoading && find.searchTask == nil }
    guard let row = find.list.items.firstIndex(where: { $0.item.id.workspaceID == workspace }),
          let source = find.list.items.firstIndex(where: { $0.item.id.workspaceID == home }) else {
        throw SyncFailure.invalid
    }
    find.list.select(source)
    let forward = row == 1 ? #selector(NSResponder.moveDown(_:)) : #selector(NSResponder.moveUp(_:))
    let back = row == 1 ? #selector(NSResponder.moveUp(_:)) : #selector(NSResponder.moveDown(_:))
    input.setSelectedRange(NSRange(location: 1, length: 0))
    input.doCommand(by: forward)
    input.doCommand(by: back)
    input.doCommand(by: forward)
    guard find.list.selected?.item.id.documentID == document, owner.paneLayout == before,
          owner.editor === original, window.firstResponder === input,
          input.selectedRange() == NSRange(location: 1, length: 0) else {
        throw WorkspaceIssue("방향키로 결과를 고르자 열린 탭이나 검색 입력 위치가 바뀌었습니다.")
    }
    input.doCommand(by: enter)
    try await waitForFind { owner.remoteID == workspace && owner.finding.opening == nil }
    guard let target = owner.paneLayout.activeTab?.id, let editor = owner.editor,
          owner.currentID == document, owner.paneLayout.tabIDs == [initial, target],
          owner.paneLayout.previewTabID == nil, editor.string == text,
          editor.findRanges == [(text as NSString).range(of: "메모")],
          owner.panel.isSearching, input.string == "메모" else {
        throw WorkspaceIssue("다른 공간의 검색 결과를 열며 기존 탭이나 검색 위치를 잃었습니다.")
    }

    try await search(original.string, in: home)
    input.doCommand(by: enter)
    try await waitForFind { owner.remoteID == home && owner.finding.opening == nil }
    guard owner.editor === original, owner.paneLayout.activeTab?.id == initial,
          owner.paneLayout.tabIDs == [initial, target], owner.panes.contents[target]?.editor === editor,
          original.findRanges == [NSRange(location: 0, length: original.string.utf16.count)] else {
        throw WorkspaceIssue("검색 결과에서 이미 열린 탭으로 돌아오지 못했습니다.")
    }
    try await search(text, in: workspace)
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    await app.operation?.value
    guard !owner.panel.isSearching, window.firstResponder === original,
          owner.editor === original, owner.paneLayout.tabIDs == [initial, target] else {
        throw WorkspaceIssue("검색을 취소하자 다른 공간의 탭으로 이동했습니다.")
    }
}

// Repeat with both tabs open. Changing the selection or pressing Esc cancels a pending Return.
@MainActor
func checkPendingExplorerFind(_ app: WorkspaceApplication, owner: WorkspaceWindow,
                                      workspace: String, document: String, text: String) async throws {
    guard let window = owner.window, let home = owner.remoteID, let original = owner.editor,
          home != workspace else { throw SyncFailure.invalid }
    let before = owner.paneLayout
    owner.quickMove(nil)
    let find = owner.panel.find
    let input = find.search.input
    let enter = #selector(NSResponder.insertNewline(_:))
    input.insertText("메모", replacementRange: NSRange(location: NSNotFound, length: 0))
    try await waitForFind { find.list.items.count == 2 && !owner.finding.isLoading && find.searchTask == nil }
    guard let row = find.list.items.firstIndex(where: { $0.item.id.workspaceID == workspace }) else {
        throw SyncFailure.invalid
    }
    let forward = row == 1 ? #selector(NSResponder.moveDown(_:)) : #selector(NSResponder.moveUp(_:))
    let back = row == 1 ? #selector(NSResponder.moveUp(_:)) : #selector(NSResponder.moveDown(_:))
    if find.list.selectedRow == row { input.doCommand(by: back) }
    guard find.list.selected?.item.id.workspaceID == home else { throw SyncFailure.invalid }
    input.setSelectedRange(NSRange(location: 1, length: 0))
    input.doCommand(by: forward)
    guard owner.finding.opening == nil, owner.paneLayout == before else { throw SyncFailure.invalid }
    input.doCommand(by: enter)
    guard owner.finding.opening != nil else { throw SyncFailure.invalid }
    input.doCommand(by: back)
    guard owner.finding.opening == nil else { throw SyncFailure.invalid }
    input.doCommand(by: forward)
    input.doCommand(by: enter)
    try await waitForFind { owner.remoteID == workspace && owner.finding.opening == nil }
    guard find.list.selected?.item.id.documentID == document, owner.currentID == document,
          owner.paneLayout.tabIDs == before.tabIDs, owner.editor?.findRanges == [(text as NSString).range(of: "메모")],
          window.firstResponder === input, input.string == "메모",
          input.selectedRange() == NSRange(location: 1, length: 0) else {
        throw WorkspaceIssue("마지막으로 확정한 검색 결과에서 탭이나 검색 입력 위치를 유지하지 못했습니다.")
    }
    input.doCommand(by: back)
    input.doCommand(by: enter)
    try await waitForFind { owner.remoteID == home && owner.finding.opening == nil }
    input.doCommand(by: forward)
    input.doCommand(by: enter)
    guard owner.finding.opening != nil else { throw SyncFailure.invalid }
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    await app.operation?.value
    guard !owner.panel.isSearching, window.firstResponder === original, owner.paneLayout == before else {
        throw WorkspaceIssue("Return으로 요청한 탭 이동을 Esc로 취소하지 못했습니다.")
    }
}
