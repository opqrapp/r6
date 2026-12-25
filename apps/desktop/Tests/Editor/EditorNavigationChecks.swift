import AppKit

@MainActor
func checkEditorNavigation() throws {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 480),
                          styleMask: .titled, backing: .buffered, defer: false)
    let editor = OutlineEditor(frame: window.contentView!.bounds)
    editor.allowsMotion = false
    window.contentView = editor
    window.makeFirstResponder(editor)
    let parent = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "상위")])
    let branch = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "가지")])
    let leaf = WorkspaceRow(depth: 2, content: [.init(type: .text, text: "끝")])
    let other = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "별도")])
    let original = [parent, branch, leaf, other]
    var changes: [String?] = []
    var edits = 0
    editor.onFocusChange = { [weak editor] in changes.append(editor?.focusedWorkspaceRow?.id) }
    editor.onWorkspaceChange = { edits += 1 }
    try editor.loadWorkspace(original)
    editor.collapseCompletely(nil)
    precondition(editor.string == "상위\n별도" && changes.isEmpty)

    try editor.navigate(to: branch.id, focus: true)
    precondition(editor.string == "가지\n끝" && editor.focusedWorkspaceRow == branch)
    editor.setSelectedRange(NSRange(location: 3, length: 0))
    precondition(editor.workspaceRowID == leaf.id && editor.selectedHeadingID == branch.id)
    try editor.navigate(to: branch.id, focus: true)
    precondition(editor.selectedRange().location == 0 && changes == [branch.id])
    do {
        try editor.navigate(to: UUID().uuidString, focus: false)
        preconditionFailure("존재하지 않는 행으로 이동했습니다.")
    } catch is WorkspaceIssue {
        precondition(editor.focusedWorkspaceRow == branch && editor.workspaceRowID == branch.id)
    }

    try editor.navigate(to: other.id, focus: true)
    precondition(editor.string == "별도")
    editor.goHome(nil)
    precondition(editor.string == "상위\n별도")
    try editor.navigate(to: leaf.id, focus: true)
    editor.focusOutRow(nil)
    precondition(editor.string == "가지\n끝")
    editor.focusOutRow(nil)
    precondition(editor.string == "상위\n가지")
    editor.focusOutRow(nil)
    precondition(editor.string == "상위\n별도")
    precondition(changes == [branch.id, other.id, nil, leaf.id, branch.id, parent.id, nil])

    try editor.navigate(to: other.id, focus: true)
    try editor.navigate(to: leaf.id, focus: false)
    precondition(editor.string == "상위\n가지\n끝\n별도")
    precondition(editor.workspaceRowID == leaf.id && editor.selectedHeadingID == branch.id && editor.focusedWorkspaceRow == nil)
    let afterJump = try editor.workspaceRows()
    precondition(afterJump == original && edits == 0 && window.undoManager?.canUndo == false)

    changes.removeAll()
    let here = NSRange(location: NSNotFound, length: 0)
    editor.setMarkedText("값", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    try editor.navigate(to: other.id, focus: true)
    let committed = try editor.workspaceRows()
    precondition(!editor.hasMarkedText() && edits == 1 && committed[2].content.first?.text == "값끝")
    editor.undo(nil)
    let undone = try editor.workspaceRows()
    precondition(undone == original && changes == [other.id, nil])
    try editor.navigate(to: branch.id, focus: true)
    editor.redo(nil)
    let redone = try editor.workspaceRows()
    precondition(redone == committed && changes == [other.id, nil, branch.id, nil])
    print("워크스페이스 가지 집중, 목차 이동, 접힘 복원, 조합과 실행 취소 통과")
}
