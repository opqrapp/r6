import AppKit
import UniformTypeIdentifiers

@MainActor
func checkWorkspaceImagePaste() async throws {
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    let store = try fixture.store("이미지 붙여넣기")
    defer { clearNavigationHistory(store) }
    let original = [
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞기존안뒤")]),
        WorkspaceRow(depth: 1, content: [.init(type: .text, text: "자식")]),
        WorkspaceStore.blankRow()
    ]
    let document = try store.create(.document, name: "시안", parent: nil, rows: original)
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    let window = owner.window!
    defer { window.close() }
    let editor = owner.editor!
    editor.allowsMotion = false
    precondition(window.makeFirstResponder(editor))
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let png = clipboardImageData(.png)
    let selected = NSRange(location: 1, length: 3)
    editor.setSelectedRange(selected)

    func start() throws -> Task<Void, Never> {
        precondition(editor.canPasteImage)
        editor.readClipboardImage(from: board)
        guard let task = editor.imagePasteTask else { throw WorkspaceIssue("이미지 준비를 시작하지 못했습니다.") }
        return task
    }

    board.clearContents()
    precondition(board.setData(Data([0]), forType: .png))
    try await start().value
    precondition(editor.selectedRange() == selected && !editor.isPreparingImagePaste)
    precondition(!window.subtitle.isEmpty && !owner.current!.dirty)

    // An explicit image paste ignores the URL. Changing the board afterward cannot redirect the paste.
    board.clearContents()
    let mixed = NSPasteboardItem()
    precondition(mixed.setData(png, forType: .png))
    precondition(mixed.setString("https://example.org/a.png", forType: .string))
    precondition(board.writeObjects([mixed]))
    let paste = try start()
    board.clearContents()
    await paste.value
    precondition(!editor.isPreparingImagePaste && editor.string.hasPrefix("앞\u{fffc}뒤\n"))
    precondition(editor.selectedRange() == NSRange(location: 2, length: 0) && window.firstResponder === editor)
    try owner.saveCurrent()
    let saved = try store.load(document.id).rows
    precondition(saved[0].content.map(\.type) == [.text, .image, .text] && saved[0].id == original[0].id)
    let image = saved[0].content[1]
    let bytes = try Data(contentsOf: owner.attachmentURL(image))
    precondition(bytes == png && saved.dropFirst() == original.dropFirst())
    editor.undo(nil)
    let restored = try editor.workspaceRows()
    precondition(restored == original && editor.selectedRange() == selected)
    editor.redo(nil)
    let redone = try editor.workspaceRows()
    precondition(redone == saved)
    try checkPastedImageMenu(owner, image: image, png: png, board: board)

    board.clearContents()
    precondition(board.setData(png, forType: .png))
    editor.setSelectedRange(NSRange(location: 1, length: 1))
    try await start().value
    precondition(editor.selectedRange() == NSRange(location: 2, length: 0))
    let repeated = try editor.workspaceRows()
    precondition(repeated == saved)
    editor.setSelectedRange(NSRange(location: editor.lines[2].start, length: 0))
    try await start().value
    let filled = try editor.workspaceRows()
    precondition(filled.count == 3 && filled[2].id == original[2].id && filled[2].content == [image])
    editor.undo(nil)
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    editor.toggleOutlineMode(nil)
    try await start().value
    let branch = try editor.workspaceRows()
    precondition(branch[0].content == [image] && branch[0].depth == 0 && branch.dropFirst().elementsEqual(saved))
    precondition(editor.isOutlineMode && editor.workspaceRowID == branch[0].id)
    editor.undo(nil)
    precondition(editor.isOutlineMode && editor.workspaceRowID == saved[0].id)
    editor.toggleOutlineMode(nil)

    // Cancel synchronously before any worker can run, then drain it to detect late insertion.
    let before = editor.string
    let caret = editor.selectedRange()
    let escape = try start()
    editor.cancelOperation(nil)
    await escape.value
    precondition(!editor.isOutlineMode && editor.selectedRange() == caret && editor.string == before)
    let undo = try start()
    editor.undo(nil)
    await undo.value
    precondition(editor.selectedRange() == caret && editor.string == before)
    let move = try start()
    editor.setSelectedRange(NSRange(location: 1, length: 0))
    editor.setSelectedRange(caret)
    await move.value
    precondition(editor.selectedRange() == caret && editor.string == before)
    let revoked = try start()
    editor.isEditable = false
    await revoked.value
    precondition(!editor.canPasteImage && editor.string == before)
    editor.isEditable = true
    precondition(window.makeFirstResponder(editor))
    editor.setSelectedRange(caret)
    let typing = try start()
    let here = NSRange(location: NSNotFound, length: 0)
    editor.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    await typing.value
    precondition(editor.hasMarkedText() && !editor.isPreparingImagePaste)
    editor.insertText("한", replacementRange: here)
    precondition(editor.string == "한" + before)
    print("이미지 붙여넣기, 원본 저장, 개요·실행 취소, 조합·선택 이동과 권한 변경 중 취소 통과")
}

@MainActor
private func checkPastedImageMenu(_ owner: WorkspaceWindow, image: WorkspacePart, png: Data,
                                  board: NSPasteboard) throws {
    let editor = owner.editor!
    let window = owner.window!
    let command = NSMenuItem(title: "", action: #selector(OutlineEditor.editSelectedImage(_:)), keyEquivalent: "")
    let previous = NSRange(location: 0, length: 1)
    editor.setSelectedRange(previous)
    let selected = NSRange(location: 1, length: 1)
    precondition(!editor.validateUserInterfaceItem(command))
    editor.setSelectedRange(selected)
    precondition(editor.validateUserInterfaceItem(command))
    editor.editSelectedImage(command)
    guard let settings = editor.inlinePanel?.form as? AttachmentDisplayEditor else {
        throw WorkspaceIssue("선택 이미지의 표시 설정이 열리지 않았습니다.")
    }
    precondition(settings.name.currentEditor() === window.firstResponder)
    (settings.name.currentEditor() as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(editor.inlinePanel == nil && editor.selectedRange() == selected && window.firstResponder === editor)

    editor.setSelectedRange(previous)
    editor.editImageCaption(at: 1, part: image)
    guard let captionForm = editor.inlinePanel?.form as? AttachmentDisplayEditor else {
        throw WorkspaceIssue("이미지 설명을 편집할 수 없습니다.")
    }
    precondition(captionForm.caption.currentEditor() === window.firstResponder)
    captionForm.caption.stringValue = "미리보기"
    captionForm.submit()
    let described = try editor.workspaceRows()
    precondition(described[0].content[1].caption == "미리보기" && editor.selectedRange() == previous)
    editor.undo(nil)

    let menu = editor.imageMenu(at: 1, part: image)
    precondition(menu.item(withTitle: "자동 너비")?.state == .on)
    menu.performActionForItem(at: menu.indexOfItem(withTitle: "너비 조절…"))
    guard let widthForm = editor.inlinePanel?.form as? AttachmentDisplayEditor else {
        throw WorkspaceIssue("이미지 너비를 편집할 수 없습니다.")
    }
    precondition(widthForm.width.currentEditor() === window.firstResponder)
    widthForm.width.stringValue = "320"
    widthForm.submit()
    let resized = try editor.workspaceRows()[0].content[1]
    precondition(resized.width == 320 && resized.assetID == image.assetID)
    let reset = editor.imageMenu(at: 1, part: resized)
    precondition(reset.item(withTitle: "자동 너비")?.state == .off)

    editor.isEditable = false
    editor.setSelectedRange(selected)
    let readOnly = editor.imageMenu(at: 1, part: resized)
    precondition(!editor.validateUserInterfaceItem(command))
    precondition(readOnly.item(withTitle: "이미지 복사")?.isEnabled == true)
    precondition(readOnly.item(withTitle: "사본 저장…")?.isEnabled == true)
    precondition(readOnly.item(withTitle: "너비 조절…") == nil && readOnly.item(withTitle: "자동 너비") == nil)
    reset.performActionForItem(at: reset.indexOfItem(withTitle: "자동 너비"))
    let unchanged = try editor.workspaceRows()
    precondition(unchanged[0].content[1] == resized)
    try owner.copyImage(resized, to: board)
    precondition(board.data(forType: .png) == png && board.string(forType: .string) == nil)

    editor.isEditable = true
    precondition(window.makeFirstResponder(editor))
    editor.setSelectedRange(previous)
    let current = editor.imageMenu(at: 1, part: resized)
    current.performActionForItem(at: current.indexOfItem(withTitle: "자동 너비"))
    let restored = try editor.workspaceRows()
    precondition(restored[0].content[1] == image && editor.selectedRange() == previous)
}
