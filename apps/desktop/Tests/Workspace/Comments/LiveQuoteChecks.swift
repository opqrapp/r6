import AppKit

@MainActor
func checkLiveQuote(_ owner: WorkspaceWindow, thread: String, anchor: CommentAnchor) throws {
    guard let editor = owner.editor, let document = owner.currentID else { throw SyncFailure.invalid }
    let panel = owner.commentUI.panel
    let input = panel.composer.input
    owner.commentUI.open(thread)
    let draft = input.string
    guard let quote = panel.quote, !draft.isEmpty else { throw SyncFailure.invalid }
    func check(found: Bool, line: UInt = #line) throws {
        let status = found ? "본문으로 이동 ↗" : "원문 위치를 찾을 수 없음"
        guard editor.hasCommentTarget(anchor) == found,
              panel.quote?.button === quote.button, quote.button.isDescendant(of: panel),
              quote.status.stringValue == status, quote.button.accessibilityLabel() == status + " · " + anchor.quote,
              input.string == draft else {
            throw WorkspaceIssue("편집 후 댓글 인용 위치나 작성 중인 답글이 다릅니다. 검사 줄 \(line)")
        }
    }
    try check(found: true)
    owner.window?.makeFirstResponder(editor)
    editor.selectAll(nil)
    editor.insertText("새 내용", replacementRange: NSRange(location: NSNotFound, length: 0))
    try check(found: false)
    editor.undo(nil)
    try check(found: true)
    try owner.saveCurrent()

    // The same words in a different row must not acquire the deleted row's comment.
    let rows = try editor.workspaceRows()
    let copy = WorkspaceRow(depth: 0, content: rows[0].content)
    let edit = RemoteEdit(document: document, before: [:], boundary: nil)
    owner.window?.makeFirstResponder(input)
    for replacement in [[copy], rows] {
        let revision = try owner.store.load(document).revision
        _ = try owner.store.save(document, revision: revision, rows: replacement)
        try owner.refreshRemote([document], transitions: [document: edit])
        try check(found: replacement == rows)
        guard owner.window?.firstResponder === input else { throw SyncFailure.invalid }
    }
    panel.close.performClick(nil)
    guard panel.quote == nil else { throw SyncFailure.invalid }
    print("본문 교체·실행 취소와 원격 행 교체·복원 중 댓글 위치 안내와 답글 초안 유지 통과")
}
