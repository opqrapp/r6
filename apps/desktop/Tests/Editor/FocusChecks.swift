import AppKit

@MainActor
func checkFocus() throws {
    try checkIndentShortcutFocus()
    try checkFocusAfterUndo()
    let data = Data(#"{"version":1,"rows":[{"id":1,"parent":0,"text":"전"},{"id":2,"parent":0,"text":"결정"},{"id":3,"parent":2,"text":"발송"},{"id":4,"parent":3,"text":"목요일"},{"id":5,"parent":0,"text":"후"}]}"#.utf8)
    try editor.load(data)
    editor.setSelectedRange(NSRange(location: 2, length: 0))
    editor.collapseRow(nil)
    editor.focusInRow(nil)
    precondition(editor.string == "결정\n발송\n목요일")
    editor.deleteBackward(nil)
    editor.moveRowUp(nil)
    editor.insertNewline(nil)
    editor.setSelectedRange(NSRange(location: 3, length: 0))
    editor.outdentRow(nil)
    try editor.verifySaved(data)
    editor.focusInRow(nil)
    precondition(editor.string == "발송\n목요일")

    // Focusing a leaf leaves the tree untouched until Return adds a child.
    editor.setSelectedRange(NSRange(location: 3, length: 0))
    editor.focusInRow(nil)
    precondition(editor.string == "목요일" && window.undoManager?.canUndo == false)
    try editor.verifySaved(data)
    editor.moveToEndOfLine(nil)
    editor.focusInRow(nil)
    precondition(editor.string == "목요일" && editor.selectedRange().location == 3)
    editor.insertNewline(nil)
    precondition(editor.string == "목요일\n")
    let withChild = try Outline(data: editor.fileData())
    precondition(withChild.rows.map(\.depth) == [0, 0, 1, 2, 3, 0])
    editor.undo(nil)
    precondition(editor.string == "목요일")
    editor.focusOutRow(nil)
    precondition(editor.string == "발송\n목요일")
    editor.focusOutRow(nil)
    precondition(editor.string == "결정\n발송\n목요일")
    editor.focusOutRow(nil)
    precondition(editor.string == "전\n결정\n후")
    try editor.verifySaved(data)
    precondition(window.undoManager?.canUndo == false)

    editor.expandRow(nil)
    editor.setSelectedRange(NSRange(location: 5, length: 0))
    editor.focusInRow(nil)
    precondition(editor.string == "발송\n목요일")
    editor.moveToEndOfLine(nil)
    editor.insertNewline(nil)
    type("금요일")
    editor.goHome(nil)
    precondition(editor.string == "전\n결정\n발송\n금요일\n목요일\n후")
    editor.undo(nil)
    editor.undo(nil)
    try editor.verifySaved(data)

    try editor.load(Outline().data())
    type("제목\n자식")
    editor.insertTab(nil)
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    editor.focusInRow(nil)
    editor.undo(nil)
    editor.undo(nil)
    type("다시")
    try check("다시")
    print("중첩 집중, 접힘 복원, 숨은 형제 보호와 실행 취소 통과")
}

@MainActor
private func checkIndentShortcutFocus() throws {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 480),
                          styleMask: .titled, backing: .buffered, defer: false)
    let editor = OutlineEditor(frame: NSRect(x: 160, y: 0, width: 440, height: 480))
    let search = NSSearchField(frame: NSRect(x: 0, y: 0, width: 160, height: 24))
    window.contentView?.addSubview(search)
    window.contentView?.addSubview(editor)
    let first = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞")])
    let code = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code),
                                                .init(type: .text, text: "한\n둘")])
    try editor.loadWorkspace([first, code])
    editor.setSelectedRange(NSRange(location: editor.lines[1].start, length: 0))
    for (key, keyCode, depth) in [("]", UInt16(30), 1), ("[", UInt16(33), 0)] {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                     windowNumber: window.windowNumber, context: nil, characters: key,
                                     charactersIgnoringModifiers: key, isARepeat: false, keyCode: keyCode)!
        let before = try editor.workspaceRows()
        precondition(window.makeFirstResponder(search))
        _ = window.performKeyEquivalent(with: event)
        let unchanged = try editor.workspaceRows()
        precondition(unchanged == before)
        precondition(window.makeFirstResponder(editor))
        precondition(window.performKeyEquivalent(with: event))
        precondition(editor.outline.rows[1].depth == depth)
    }
}

@MainActor
private func checkFocusAfterUndo() throws {
    try editor.load(Outline().data())
    type("P\nX\nQ\nY")
    for index in [1, 3] {
        editor.setSelectedRange(NSRange(location: editor.lines[index].start, length: 0))
        editor.indentRow(nil)
    }
    let ranges = [NSRange(location: 0, length: 1), NSRange(location: 4, length: 1)]
    editor.setSelectedRanges(ranges.map(NSValue.init(range:)), affinity: .downstream, stillSelecting: false)
    editor.lowercaseWord(nil)
    editor.focus(on: 0)
    editor.undo(nil)
    precondition(editor.focusID == nil && editor.selectedRanges.map(\.rangeValue) == ranges)

    editor.setSelectedRange(NSRange(location: 2, length: 0))
    let (tree, _) = try editor.outline.placingBranch(at: 1, .firstChild, target: 2, copy: false)!
    editor.replaceTree(tree, at: editor.selection(), name: "가지 이동")
    editor.focusInRow(nil)
    editor.undo(nil)
    precondition(editor.string == "X")
    editor.focusOutRow(nil)
    precondition(editor.string == "P\nX")
}
