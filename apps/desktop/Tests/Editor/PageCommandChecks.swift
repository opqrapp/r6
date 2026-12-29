import AppKit

@MainActor
func checkPageCommand() throws {
    try checkRowRequests()
    let frame = NSRect(x: 0, y: 0, width: 320, height: 156)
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
    func reset() throws {
        try editor.loadWorkspace([WorkspaceRow(depth: 0, content: [])])
    }
    var requests = [NSRange]()
    editor.onCreatePage = { requests.append($0) }

    try reset()
    type("/")
    precondition(editor.pageCommand?.superview === editor && window.firstResponder === editor)
    type("page")
    editor.insertNewline(nil)
    precondition(requests == [NSRange(location: 0, length: 5)])
    precondition(editor.pageCommand == nil && editor.outline.rows.count == 1)

    try reset()
    let prefix = "기록 🗒️ "
    type(prefix + "/pa")
    editor.deleteBackward(nil)
    guard let button = editor.pageCommand else { throw WorkspaceIssue("페이지 명령이 사라졌습니다.") }
    precondition(editor.visibleRect.contains(button.frame))
    button.performClick(nil)
    precondition(requests.count == 2 && requests.last == NSRange(location: prefix.utf16.count, length: 2))
    precondition(editor.pageCommand == nil && window.firstResponder === editor)

    try reset()
    editor.insertNewline(nil)
    editor.insertNewline(nil)
    type("/")
    guard let above = editor.pageCommand, let slash = editor.presenceCaret(at: above.start) else {
        throw WorkspaceIssue("패널 아래쪽에서 페이지 명령이 보이지 않습니다.")
    }
    let center = NSPoint(x: above.frame.midX, y: above.frame.midY)
    precondition(above.frame.maxY <= slash.minY && editor.visibleRect.contains(above.frame))
    precondition(editor.hitTest(editor.convert(center, to: editor.superview)) === above)

    try reset()
    type("/page")
    editor.cancelOperation(nil)
    precondition(!editor.isOutlineMode && editor.pageCommand == nil)
    editor.insertNewline(nil)
    precondition(editor.string == "/page\n")
    type("/page")
    editor.moveLeft(nil)
    editor.moveRight(nil)
    precondition(editor.pageCommand == nil)

    try reset()
    type("/")
    editor.setMarkedText("ㅍ", selectedRange: .init(location: 1, length: 0), replacementRange: here)
    precondition(editor.hasMarkedText() && editor.pageCommand == nil)
    editor.insertText("페", replacementRange: here)
    precondition(editor.string == "/페")

    for literal in ["https://example.org/page", "/pages", "앞/page"] {
        try reset()
        type(literal)
        editor.insertNewline(nil)
        precondition(editor.string == literal + "\n")
    }
    try reset()
    editor.editingPasteboard.clearContents()
    editor.editingPasteboard.setString("/page", forType: .string)
    editor.paste(nil)
    editor.insertNewline(nil)
    precondition(editor.string == "/page\n")
    try reset()
    editor.changeStyle(.code, at: 0)
    type("/page")
    editor.insertNewline(nil)
    precondition(editor.string == "/page\u{2028}")
    try reset()
    type("/page")
    editor.onCreatePage = nil
    precondition(editor.pageCommand == nil)
    editor.insertNewline(nil)
    type("/page")
    editor.insertNewline(nil)
    precondition(editor.string == "/page\n/page\n" && requests.count == 2)
    print("페이지 명령 입력·클릭, 취소, 조합, 코드와 붙여넣기 보호 통과")
}
