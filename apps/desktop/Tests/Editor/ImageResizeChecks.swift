import AppKit

@MainActor
func checkImageResize(_ editor: OutlineEditor, window: NSWindow) throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try clipboardImageData(.png).write(to: url)
    let image = WorkspacePart(type: .image, assetID: "photo", name: "참고.png")
    let rows = [
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞", marks: 1), image, .init(type: .text, text: "뒤")]),
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "표의 수치 확인")]),
        WorkspaceRow(depth: 0, content: [image])
    ]
    var edits = 0
    var opened: WorkspacePart?
    editor.resolveAsset = { _ in url }
    editor.onOpenPart = { opened = $0 }
    editor.onWorkspaceChange = { _ in edits += 1 }
    defer {
        editor.resolveAsset = nil
        editor.onOpenPart = nil
        editor.onWorkspaceChange = nil
        editor.isEditable = true
        try? FileManager.default.removeItem(at: url)
    }
    try editor.loadWorkspace(rows)
    precondition(window.makeFirstResponder(editor))
    let original = editor.imageAttachment(at: 1)!
    let duplicate = editor.lines[2].start
    precondition(editor.imageAttachment(at: duplicate) === original)
    let word = (editor.string as NSString).range(of: "수치")
    editor.setSelectedRange(word)

    func frame() -> NSRect {
        editor.layoutSubtreeIfNeeded()
        editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
        return editor.attachmentFrame(at: 1)!
    }
    func event(_ type: NSEvent.EventType, _ point: NSPoint, count: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: editor.convert(point, to: nil), modifierFlags: [],
                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                           context: nil, eventNumber: 1, clickCount: count, pressure: 1)!
    }
    func hover() -> NSPoint {
        let box = frame()
        let point = NSPoint(x: box.midX, y: box.midY)
        editor.mouseMoved(with: event(.mouseMoved, point))
        precondition(editor.imageControls?.index == 1)
        return point
    }
    func begin() -> NSPoint {
        _ = hover()
        let tools = editor.imageControls!
        let handle = tools.grip
        precondition(!handle.isEmpty && !handle.intersects(tools.toolbar))
        let point = NSPoint(x: handle.midX, y: handle.midY)
        editor.mouseDown(with: event(.leftMouseDown, point))
        precondition(editor.imageResize != nil && editor.rowDrag == nil)
        return point
    }

    let initial = frame()
    let start = begin()
    let destination = NSPoint(x: start.x + 130, y: start.y)
    editor.mouseDragged(with: event(.leftMouseDragged, destination))
    let preview = frame()
    precondition(initial.width == 190 && preview.width == 320 && preview.minX == initial.minX)
    precondition(editor.imageAttachment(at: duplicate) === original)
    let during = try editor.workspaceRows()
    precondition(during == rows && edits == 0 && editor.selectedRange() == word)
    editor.cancelOperation(nil)
    editor.mouseUp(with: event(.leftMouseUp, destination))
    precondition(editor.imageResize == nil && editor.imageAttachment(at: 1) === original)
    precondition(frame().width == 190 && editor.selectedRange() == word && window.firstResponder === editor)
    precondition(window.undoManager?.canUndo == false && edits == 0)

    _ = begin()
    editor.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x + 50, y: start.y)))
    editor.mouseDragged(with: event(.leftMouseDragged, destination))
    editor.mouseUp(with: event(.leftMouseUp, destination))
    var expected = rows
    expected[0].content[1].width = 320
    let changed = try editor.workspaceRows()
    precondition(changed == expected && edits == 1 && editor.selectedRange() == word)
    let size = window.contentView!.frame.size
    window.setContentSize(NSSize(width: 312, height: size.height))
    let narrow = frame()
    precondition(narrow.width < 320 && narrow.width == CGFloat(editor.maximumImageWidth(at: 1)))
    window.setContentSize(size)
    precondition(frame().width == 320 && edits == 1)
    editor.undo(nil)
    let restored = try editor.workspaceRows()
    precondition(restored == rows && editor.selectedRange() == word && window.undoManager?.canUndo == false)
    editor.redo(nil)
    let redone = try editor.workspaceRows()
    precondition(redone == expected && editor.selectedRange() == word)

    let point = hover()
    editor.mouseDown(with: event(.leftMouseDown, point))
    precondition(editor.selectedImageIndex == 1 && opened == nil)
    editor.mouseDown(with: event(.leftMouseDown, point, count: 2))
    precondition(opened == expected[0].content[1])
    let handle = begin()
    editor.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: handle.x - 1000, y: handle.y)))
    precondition(editor.imageResize?.width == 48)
    editor.isEditable = false
    editor.mouseUp(with: event(.leftMouseUp, handle))
    let readOnly = try editor.workspaceRows()
    precondition(editor.imageResize == nil && readOnly == expected)
    _ = hover()
    precondition(editor.imageControls?.grip.isNull == true)
    editor.isEditable = true

    let last = begin()
    editor.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: last.x + 1000, y: last.y)))
    precondition(editor.imageResize?.width == editor.maximumImageWidth(at: 1))
    try editor.loadWorkspace(rows)
    editor.mouseUp(with: event(.leftMouseUp, last))
    let reloaded = try editor.workspaceRows()
    precondition(editor.imageResize == nil && reloaded == rows)
}
