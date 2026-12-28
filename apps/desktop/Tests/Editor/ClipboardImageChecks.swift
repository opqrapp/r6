import AppKit
import UniformTypeIdentifiers

@MainActor
func checkClipboardImage() throws {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 420),
                          styleMask: .titled, backing: .buffered, defer: false)
    let editor = TestEditor(frame: window.contentView!.bounds)
    window.contentView = editor
    window.makeFirstResponder(editor)
    let board = editor.editingPasteboard
    defer { board.releaseGlobally() }
    try editor.load(Outline().data())
    let paste = NSMenuItem(title: "", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    let image = NSMenuItem(title: "", action: #selector(OutlineEditor.pasteImage(_:)), keyEquivalent: "")
    let jpeg = NSPasteboard.PasteboardType(UTType.jpeg.identifier)

    func item(_ types: [NSPasteboard.PasteboardType], text: String? = nil) -> NSPasteboardItem {
        let value = NSPasteboardItem()
        for type in types { precondition(value.setData(Data([1]), forType: type)) }
        if let text { precondition(value.setString(text, forType: .string)) }
        return value
    }

    func copy(_ items: NSPasteboardItem...) {
        board.clearContents()
        precondition(board.writeObjects(items))
    }

    copy(item([.tiff, jpeg, .png]))
    precondition(ClipboardImage.format(on: board) == .png && ClipboardImage.prefersImage(on: board))
    precondition(!editor.validateUserInterfaceItem(paste) && !editor.validateUserInterfaceItem(image))
    copy(item([.tiff, jpeg]))
    precondition(ClipboardImage.format(on: board) == .jpeg)
    copy(item([.tiff]))
    precondition(ClipboardImage.format(on: board) == .tiff)
    copy(item([.png]), item([.tiff]))
    precondition(ClipboardImage.format(on: board) == nil)
    copy(item([.png, .fileURL]))
    precondition(ClipboardImage.format(on: board) == nil)
    copy(item([.URL, .html]))
    precondition(!ClipboardImage.prefersImage(on: board) && ClipboardImage.format(on: board) == nil)

    let url = "https://example.org/a.png"
    copy(item([.png], text: url))
    precondition(ClipboardImage.format(on: board) == .png && !ClipboardImage.prefersImage(on: board))
    precondition(editor.validateUserInterfaceItem(paste) && !editor.validateUserInterfaceItem(image))
    editor.paste(nil)
    precondition(editor.string == url)
    let selected = NSRange(location: 0, length: url.utf16.count)
    editor.setSelectedRange(selected)
    copy(item([.png], text: " "))
    precondition(!ClipboardImage.prefersImage(on: board))
    copy(item([.png], text: ""))
    precondition(ClipboardImage.prefersImage(on: board))
    editor.paste(nil)
    precondition(editor.selectedRange() == selected && editor.string == url)
    print("클립보드 이미지 형식 선택, 혼합 텍스트와 단독 개요 붙여넣기 검사 통과")
}
