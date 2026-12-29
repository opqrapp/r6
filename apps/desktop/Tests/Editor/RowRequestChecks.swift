import AppKit

@MainActor
func checkRowRequests() throws {
    checkRowRequestPlacement()
    let frame = NSRect(x: 0, y: 0, width: 420, height: 210)
    let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
    let editor = TestEditor(frame: frame)
    defer { editor.editingPasteboard.releaseGlobally() }
    editor.allowsMotion = false
    window.contentView = editor.makeScrollView()
    window.makeFirstResponder(editor)
    let here = NSRange(location: NSNotFound, length: 0)
    func type(_ text: String) {
        for letter in text { editor.insertText(String(letter), replacementRange: here) }
    }
    func reset(_ text: String = "출시 🗒️ 준비 ") throws {
        let content = text.isEmpty ? [] : [WorkspacePart(type: .text, text: text)]
        try editor.loadWorkspace([WorkspaceRow(depth: 0, content: content)])
        editor.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
    }

    let user = CommentMember(userID: UUID().uuidString, email: "min@example.org", role: .editor)
    let agent = CommentMember(userID: UUID().uuidString, email: "에디터", agentRevision: UUID().uuidString)
    let choices = CommentMention.choices([user, agent], excluding: "")
    let requests = editor.rowRequests
    var opens = 0
    var picks = [(CommentAnchor, CommentMember)]()
    requests.onOpen = { opens += 1 }
    requests.onPick = { picks.append(($0, $1.member)) }

    try reset()
    type("@")
    precondition(opens == 1 && requests.buttons.isEmpty && editor.string == "출시 🗒️ 준비 @")
    requests.choices = choices
    precondition(requests.uniqueAgents == [choices[1]])
    precondition(requests.buttons.count == 2 && requests.selected?.member == user)
    precondition(window.firstResponder === editor && requests.buttons[0].title.contains("할당"))
    guard let picker = requests.buttons[0].superview,
          let caret = editor.presenceCaret(at: editor.selectedRange().location) else {
        throw WorkspaceIssue("본문 멘션 후보를 찾지 못했습니다.")
    }
    precondition(editor.visibleRect.contains(picker.frame) && !picker.frame.intersects(caret))
    editor.moveDown(nil)
    precondition(requests.selected?.member == agent && requests.buttons[1].title.contains("AI"))
    editor.insertNewline(nil)
    precondition(!requests.isOpen && picks.count == 1 && picks[0].1 == agent)
    precondition(editor.string == "출시 🗒️ 준비 @에디터" && picks[0].0.quote == editor.string)
    precondition(picks[0].0.withoutSelection == nil && picks[0].0.segments.first?.rowID == editor.workspaceRowID)
    precondition(picks[0].0.rowMention == NSRange(location: "출시 🗒️ 준비 ".utf16.count, length: "@에디터".utf16.count))
    precondition(editor.selectedRange() == NSRange(location: editor.string.utf16.count, length: 0))
    editor.undo(nil)
    precondition(!requests.isOpen && editor.string == "출시 🗒️ 준비 @" && picks.count == 1)
    editor.redo(nil)
    precondition(!requests.isOpen && editor.string == "출시 🗒️ 준비 @에디터" && picks.count == 1)

    try reset("처음 @min 끝")
    let offset = "처음 @min ".utf16.count
    editor.setSelectedRange(NSRange(location: offset, length: 0))
    type("@MIN")
    editor.insertTab(nil)
    precondition(editor.string == "처음 @min @min 끝" && picks.count == 2 && picks.last?.1 == user)
    precondition(picks[1].0.rowMention == NSRange(location: offset, length: "@min".utf16.count))
    precondition(editor.selectedRange() == NSRange(location: offset + "@min ".utf16.count, length: 0))

    try reset()
    type("@")
    editor.setMarkedText("ㅇ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(editor.hasMarkedText() && picks.count == 2)
    editor.insertNewline(nil)
    precondition(editor.hasMarkedText() && picks.count == 2)
    requests.handleMarkedKey {
        editor.insertText("에", replacementRange: here)
        editor.insertNewline(nil)
    }
    precondition(picks.count == 2 && requests.buttons.count == 1 && requests.selected?.member == agent)
    requests.buttons[0].performClick(nil)
    precondition(picks.count == 3 && picks.last?.1 == agent && editor.string == "출시 🗒️ 준비 @에디터")

    try reset()
    type("@m")
    editor.cancelOperation(nil)
    precondition(!editor.isOutlineMode && !requests.isOpen && editor.string.hasSuffix("@m"))
    type(" @")
    window.makeFirstResponder(nil)
    window.makeFirstResponder(editor)
    precondition(!requests.isOpen && editor.string.hasSuffix("@m @"))

    try reset()
    type("@")
    let stale = requests.buttons[0]
    requests.choices = []
    precondition(requests.buttons.isEmpty)
    requests.choices = [choices[1]]
    stale.performClick(nil)
    editor.insertNewline(nil)
    precondition(requests.selected == nil && picks.count == 3 && editor.string.hasSuffix("@"))
    editor.moveUp(nil)
    precondition(requests.selected?.member == agent)
    requests.canPick = { _ in false }
    editor.insertNewline(nil)
    precondition(!requests.isOpen && picks.count == 3 && editor.string.hasSuffix("@"))
    requests.canPick = nil
    requests.choices = choices

    try reset("")
    type("@m")
    editor.insertNewline(nil)
    precondition(editor.string == "@min" && !requests.isOpen && picks.count == 4)
    precondition(picks[3].0.quote == "@min" && picks[3].0.rowMention == NSRange(location: 0, length: 4))
    try reset("")
    type("@에")
    editor.insertNewline(nil)
    precondition(editor.string == "@에디터" && !requests.isOpen && picks.count == 5)
    precondition(picks[4].0.quote == "@에디터" && picks[4].1 == agent)
    for suffix in [" 확인", ", 확인", "."] {
        try reset(suffix)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        type("@min")
        editor.insertNewline(nil)
        precondition(editor.string == "@min" + suffix && editor.selectedRange().location == 4)
    }
    precondition(picks.count == 8)
    try reset("min")
    type("@example.org")
    precondition(editor.string == "min@example.org" && !requests.isOpen)
    try reset()
    editor.editingPasteboard.clearContents()
    editor.editingPasteboard.setString("@min", forType: .string)
    editor.paste(nil)
    precondition(editor.string.hasSuffix("@min") && !requests.isOpen)
    try reset("")
    editor.changeStyle(.code, at: 0)
    type("@min")
    precondition(!requests.isOpen && editor.string == "@min")
    try reset()
    type("@zz")
    precondition(requests.buttons.isEmpty && requests.selected == nil)
    editor.insertNewline(nil)
    precondition(editor.string.hasSuffix("@zz\n") && !requests.isOpen && picks.count == 8)
    requests.choices = []
    precondition(requests.uniqueAgents.isEmpty)
    print("본문 @ 태그와 인용·간격·후보 위치, 취소, 조합·포커스·권한 보호 통과")
}

private func checkRowRequestPlacement() {
    let area = NSRect(x: 0, y: 820, width: 320, height: 104)
    let bottom = NSRect(x: 84, y: 898, width: 11, height: 25)
    let top = NSRect(x: 4, y: 820, width: 5, height: 25)
    let middle = NSRect(x: 24, y: 856, width: 37, height: 25)
    guard let above = RowRequestPlacement(viewport: area, query: bottom, count: 20),
          let below = RowRequestPlacement(viewport: area, query: top, count: 20),
          let beside = RowRequestPlacement(viewport: area, query: middle, count: 20) else {
        preconditionFailure("좁은 편집 창에서 멘션 후보가 가려졌습니다.")
    }
    precondition(area.contains(above.frame) && above.frame.maxY < bottom.minY)
    precondition(area.contains(below.frame) && below.frame.minY > top.maxY)
    precondition(area.contains(beside.frame) && beside.frame.minX > middle.maxX)
    precondition(RowRequestPlacement(viewport: area, query: middle.offsetBy(dx: 0, dy: 200), count: 1) == nil)
}
