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
    let down = #selector(NSResponder.moveDown(_:))

    func search(_ query: String, first id: String, selected: Bool = false) async throws {
        owner.quickMove(nil)
        input.insertText(query, replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitForFind { !owner.finding.isLoading && find.searchTask == nil }
        guard find.list.items.first?.item.id.workspaceID == id, find.list.selectedRow == (selected ? 0 : -1),
              window.firstResponder === input,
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
    try await search(text, first: workspace)
    guard owner.paneLayout == before, owner.editor === original else { throw SyncFailure.invalid }
    input.doCommand(by: enter)
    try await waitForFind { owner.finding.opening != nil }
    guard find.list.selected?.item.id.documentID == document else { throw SyncFailure.invalid }
    try await search(original.string, first: home, selected: true)
    gate.continuation.finish()
    await app.operation?.value
    guard owner.paneLayout == before, owner.editor === original else { throw SyncFailure.invalid }

    // With no local hit, the first Down previews the first match, preserving the search selection.
    try await search(text, first: workspace)
    let selection = NSRange(location: 1, length: 2)
    input.setSelectedRange(selection)
    input.doCommand(by: down)
    try await waitForFind { owner.remoteID == workspace && owner.finding.opening == nil }
    let match = NSRange(location: 0, length: text.utf16.count)
    guard let target = owner.paneLayout.previewTabID, let editor = owner.editor,
          owner.paneLayout.activeTab?.id == target, owner.paneLayout.tabIDs == [initial, target],
          find.list.selectedRow == 0, owner.currentID == document, editor.string == text,
          editor.findRanges == [match], owner.panel.isSearching, input.string == text,
          window.firstResponder === input, input.selectedRange() == selection else {
        throw WorkspaceIssue("다른 공간의 첫 결과를 임시 탭에 표시하며 검색 위치를 잃었습니다.")
    }
    input.doCommand(by: enter)
    try await waitForFind { owner.paneLayout.previewTabID == nil && owner.finding.opening == nil }
    guard owner.paneLayout.activeTab?.id == target, owner.paneLayout.tabIDs == [initial, target],
          owner.editor === editor, editor.findRanges == [match], editor.selectedRange().location == 0,
          window.firstResponder === input, input.selectedRange() == selection else {
        throw WorkspaceIssue("Return으로 확정할 때 검색 임시 탭이나 검색 입력 위치가 바뀌었습니다.")
    }

    // A committed tab switch must not move its document above the starting document.
    try await search("메모", first: home)
    guard find.list.items.count == 2, owner.editor === editor else { throw SyncFailure.invalid }
    input.doCommand(by: down)
    try await waitForFind { owner.remoteID == home && owner.finding.opening == nil }
    guard owner.editor === original, owner.paneLayout.activeTab?.id == initial,
          owner.paneLayout.tabIDs == [initial, target], owner.panes.contents[target]?.editor === editor,
          original.findRanges == [(original.string as NSString).range(of: "메모")] else {
        throw WorkspaceIssue("검색 결과에서 이미 열린 탭으로 돌아오지 못했습니다.")
    }
    input.doCommand(by: enter)
    try await waitForFind { owner.finding.opening == nil }
    try await search(text, first: workspace)
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    await app.operation?.value
    guard !owner.panel.isSearching, window.firstResponder === original,
          owner.editor === original, owner.paneLayout.tabIDs == [initial, target] else {
        throw WorkspaceIssue("검색을 취소하자 다른 공간의 탭으로 이동했습니다.")
    }
}

// Both tabs are open. Changing the selection or pressing Esc cancels a pending workspace switch.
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
    let forward = #selector(NSResponder.moveDown(_:))
    let back = #selector(NSResponder.moveUp(_:))
    input.insertText("메모", replacementRange: NSRange(location: NSNotFound, length: 0))
    try await waitForFind { find.list.items.count == 2 && !owner.finding.isLoading && find.searchTask == nil }
    guard find.list.items.map({ $0.item.id.workspaceID }) == [home, workspace],
          let target = before.tabIDs.first(where: { owner.panes.contents[$0]?.session.id == document }),
          let editor = owner.panes.contents[target]?.editor else { throw SyncFailure.invalid }
    // A foreign-only first batch leaves the panel unselected even after the home results arrive.
    if find.list.selected == nil { input.doCommand(by: forward) }
    guard find.list.selectedRow == 0 else { throw SyncFailure.invalid }
    let originalRange = editor.selectedRange()
    input.setSelectedRange(NSRange(location: 1, length: 0))
    input.doCommand(by: forward)
    try await waitForFind { owner.remoteID == workspace && owner.finding.opening == nil }
    guard find.list.selected?.item.id.documentID == document, owner.currentID == document,
          owner.paneLayout.tabIDs == before.tabIDs, owner.paneLayout.activeTab?.id == target,
          owner.editor === editor, editor.selectedRange() == originalRange,
          editor.findRanges == [(text as NSString).range(of: "메모")],
          window.firstResponder === input, input.string == "메모",
          input.selectedRange() == NSRange(location: 1, length: 0) else {
        throw WorkspaceIssue("열린 탭에서 검색 결과를 미리 볼 때 편집기나 검색 입력 위치가 바뀌었습니다.")
    }
    input.doCommand(by: back)
    try await waitForFind { owner.remoteID == home && owner.finding.opening == nil }
    guard owner.paneLayout == before, owner.editor === original, editor.findRanges.isEmpty,
          editor.selectedRange() == originalRange else { throw SyncFailure.invalid }

    await app.operation?.value
    let gate = AsyncStream<Void>.makeStream()
    defer { gate.continuation.finish() }
    app.runOperation { _ in
        for await _ in gate.stream {}
    }
    input.doCommand(by: forward)
    guard owner.finding.opening != nil, owner.paneLayout == before else { throw SyncFailure.invalid }
    input.doCommand(by: back)
    guard owner.finding.opening == nil, find.list.selectedRow == 0 else { throw SyncFailure.invalid }
    input.doCommand(by: forward)
    input.doCommand(by: enter)
    guard owner.finding.opening != nil else { throw SyncFailure.invalid }
    input.doCommand(by: back)
    guard owner.finding.opening == nil, owner.paneLayout == before else { throw SyncFailure.invalid }
    input.doCommand(by: forward)
    input.doCommand(by: enter)
    guard owner.finding.opening != nil else { throw SyncFailure.invalid }
    input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    gate.continuation.finish()
    await app.operation?.value
    guard !owner.panel.isSearching, owner.finding.opening == nil,
          window.firstResponder === original, owner.paneLayout == before else {
        throw WorkspaceIssue("Return으로 요청한 탭 이동을 Esc로 취소하지 못했습니다.")
    }
}
