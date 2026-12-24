import AppKit

// Exercise AppKit's focus path without taking keyboard focus from the user's window.
private final class CaretWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

@MainActor
func checkCaret() throws {
    let frame = NSRect(x: 0, y: 0, width: 600, height: 300)
    let window = CaretWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    let view = OutlineEditor(frame: frame)
    window.contentView = view
    window.makeFirstResponder(view)
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    view.insertText("한글을 부드럽게\n목요일 발송", replacementRange: here)
    view.setSelectedRange(NSRange(location: 0, length: 0))
    window.displayIfNeeded()

    guard let caret = view.subviews.first(where: { $0 is NSTextInsertionIndicator }),
          let layer = caret.layer else { preconditionFailure("TextKit 삽입점을 찾지 못함") }
    func slides() -> Int {
        layer.animationKeys()?.filter { $0.hasPrefix("r6.caret.") }.count ?? 0
    }
    func anchor() -> NSRect {
        let rect = view.firstRect(forCharacterRange: view.selectedRange(), actualRange: nil)
        return view.convert(window.convertFromScreen(rect), from: nil)
    }
    let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let original = try view.fileData()
    let start = layer.position
    view.moveRight(nil)
    precondition(view.selectedRange().location == 1 && layer.position.x > start.x)
    precondition(abs(anchor().minX - layer.position.x) < 1)
    precondition(slides() == (motion ? 1 : 0))
    view.moveRight(nil)
    precondition(slides() == (motion ? 2 : 0))
    view.moveLeft(nil)
    precondition(view.selectedRange().location == 1)
    let firstLine = anchor()
    view.moveDown(nil)
    precondition(anchor().minY > firstLine.minY && (slides() > 0) == motion)
    view.moveUp(nil)
    precondition(anchor() == firstLine)
    try view.verifySaved(original)

    view.setMarkedText("ㅅ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(slides() == 0)
    let marked = anchor()
    view.setMarkedText("소", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    view.insertText("송", replacementRange: here)
    precondition(anchor() == marked && slides() == 0)
    view.moveLeft(nil)
    view.moveRight(nil)
    precondition(anchor() == marked)
    view.selectAll(nil)
    precondition(slides() == 0)
    view.setSelectedRange(NSRange(location: 0, length: 0))
    view.moveToEndOfLine(nil)
    view.moveRight(nil)
    precondition(slides() == 0 && anchor().minY > marked.minY)
    view.insertTab(nil)
    precondition(slides() == 0)
    let rows = view.visibleRows()
    precondition(rows.count == 2 && rows[0].arrow != nil && rows[1].arrow == nil)
    precondition(rows[0].first.maxX < rows[0].arrow!.minX)
    precondition(rows[1].handle.midX == rows[0].handle.midX + 24)
    let indented = anchor()
    precondition(abs(indented.minY - caret.frame.minY) < 1)
    view.insertText("A", replacementRange: here)
    precondition(slides() == (motion ? 1 : 0))
    let typed = anchor()
    let range = view.selectedRange()
    precondition(typed.minY == indented.minY)
    try view.load(view.fileData())
    view.setSelectedRange(range)
    window.displayIfNeeded()
    precondition(anchor() == typed)
    window.makeFirstResponder(nil)
    precondition(slides() == 0)
    print("커서 연속 이동, 조합·확정 위치, 선택과 줄 경계 검사 통과")
}
