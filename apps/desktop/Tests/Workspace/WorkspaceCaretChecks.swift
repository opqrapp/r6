import AppKit

@MainActor
func checkReopenedCaret(in directory: URL) throws {
    let url = directory.appendingPathComponent("이어 쓰기.r6workspace")
    let store = try WorkspaceStore(url: url, create: true)
    defer { clearNavigationHistory(store) }
    let document = try store.create(.document, name: "초안", parent: nil)
    let original = WorkspaceWindow(store: store)
    try original.start()
    let here = NSRange(location: NSNotFound, length: 0)
    let editor = original.editor!
    editor.allowsMotion = false
    editor.insertText("첫째\n👩🏽‍💻끝", replacementRange: here)
    editor.setSelectedRange(NSRange(location: "첫째\n👩🏽‍💻".utf16.count, length: 0))
    editor.setMarkedText("값", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(editor.hasMarkedText() && original.prepareToClose())
    let caret = editor.selectedRange()
    precondition(caret.location == "첫째\n👩🏽‍💻값".utf16.count)
    original.close()

    let reopened = WorkspaceWindow(store: try WorkspaceStore(url: url, create: false))
    try reopened.start()
    let view = reopened.editor!
    precondition(reopened.currentID == document.id && view.string == "첫째\n👩🏽‍💻값끝")
    precondition(view.selectedRange() == caret && !view.hasMarkedText())
    precondition(reopened.window?.undoManager?.canUndo == false)
    view.setSelectedRange(NSRange(location: caret.location, length: 1))
    reopened.close()

    let selection = WorkspaceWindow(store: store)
    try selection.start()
    precondition(selection.editor?.selectedRange() == caret)
    selection.close()

    let snapshot = try store.load(document.id)
    var rows = snapshot.rows
    rows[1].content[0].text = "다른 곳에서 바뀐 긴 문장"
    _ = try store.save(document.id, revision: snapshot.revision, rows: rows)
    let changed = WorkspaceWindow(store: store)
    defer { changed.close() }
    try changed.start()
    precondition(changed.editor?.selectedRange() == NSRange(location: 0, length: 0))
    print("창 닫기 전 조합 확정과 같은 판의 커서 복원, 바뀐 판에서 이전 위치 무시 통과")
}
