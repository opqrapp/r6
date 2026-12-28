import AppKit

@MainActor
func checkWorkspaceContent() throws {
    try checkWorkspaceImport()
    try checkExportingWorkspaceRows()
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 480),
                          styleMask: .titled, backing: .buffered, defer: false)
    let editor = TestEditor(frame: window.contentView!.bounds)
    defer { editor.editingPasteboard.releaseGlobally() }
    editor.workspaceID = UUID().uuidString
    editor.allowsMotion = false
    window.contentView = editor
    window.makeFirstResponder(editor)
    try checkWorkspaceAttachmentMenu(editor, window: window)
    checkImageControlLayout()
    checkImageAttachmentLayout()
    try checkImageResize(editor, window: window)
    try checkPageLinks(editor, window: window)
    let file = WorkspacePart(type: .file, assetID: "one", name: "견적서.pdf")
    let image = WorkspacePart(type: .image, assetID: "two", name: "시안.png", width: 96, caption: "1안")
    let link = WorkspacePart(type: .link, fileID: "latest", name: "최신본")
    let audio = WorkspacePart(type: .audio, assetID: "three", name: "회의.m4a")
    let first = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞"), file, .init(type: .text, text: "뒤")])
    let second = WorkspaceRow(depth: 0, content: [image])
    let original = [first, second]
    var edits = 0
    editor.onWorkspaceChange = { _ in edits += 1 }
    try editor.loadWorkspace(original)
    precondition(edits == 0 && editor.workspaceRowID == first.id)
    precondition(editor.attributedString().attribute(.attachment, at: 1, effectiveRange: nil) != nil)
    precondition(editor.attributedString().attribute(.cursor, at: 1, effectiveRange: nil) as? NSCursor === NSCursor.pointingHand)
    let here = NSRange(location: NSNotFound, length: 0)
    editor.setSelectedRange(NSRange(location: 2, length: 0))
    editor.setMarkedText("ㄱ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    let marked = try editor.workspaceRows()
    precondition(marked == original && edits == 0)
    editor.insertText("값", replacementRange: here)
    precondition(editor.attributedString().attribute(.cursor, at: 2, effectiveRange: nil) == nil)
    var saved = try editor.workspaceRows()
    precondition(edits == 1 && saved[0].content[1] == file && saved[0].content.last?.text == "값뒤")
    editor.undo(nil)
    saved = try editor.workspaceRows()
    precondition(saved == original)
    editor.setSelectedRange(NSRange(location: 1, length: 1))
    try editor.insertPart(link)
    try editor.insertPart(audio)
    saved = try editor.workspaceRows()
    precondition(saved[0].content.map(\.type) == [.text, .link, .audio, .text])
    editor.undo(nil)
    editor.undo(nil)
    saved = try editor.workspaceRows()
    precondition(saved == original)
    editor.setSelectedRange(NSRange(location: 4, length: 0))
    editor.moveRowUp(nil)
    saved = try editor.workspaceRows()
    precondition(saved == [second, first] && editor.workspaceRowID == second.id)
    editor.duplicateRows(nil)
    let duplicated = try editor.workspaceRows()
    precondition(duplicated[1].content == second.content && duplicated[1].id != second.id)
    editor.undo(nil)
    editor.redo(nil)
    saved = try editor.workspaceRows()
    precondition(saved == duplicated)
    editor.undo(nil)
    editor.duplicateRows(nil)
    saved = try editor.workspaceRows()
    precondition(saved[1].id != duplicated[1].id)
    try editor.loadWorkspace(original)
    editor.setSelectedRange(NSRange(location: 0, length: 5))
    editor.cut(nil)
    precondition(editor.editingPasteboard.string(forType: .string) == "앞[견적서.pdf]뒤\n[시안.png]")
    editor.paste(nil)
    saved = try editor.workspaceRows()
    precondition(saved.map(\.content) == original.map(\.content))
    editor.setSelectedRange(NSRange(location: 1, length: 0))
    editor.insertNewline(nil)
    saved = try editor.workspaceRows()
    precondition(saved[1].content.first == file)
    editor.deleteBackward(nil)
    saved = try editor.workspaceRows()
    precondition(saved.map(\.content) == original.map(\.content))
    // A literal private-use character and a literal replacement character are never files.
    let exact = "\u{e000}\u{fffc}가👩🏽‍💻"
    editor.setSelectedRange(NSRange(location: 2, length: 0))
    editor.insertText(exact, replacementRange: here)
    saved = try editor.workspaceRows()
    precondition(saved[0].content[1] == file && saved[0].content.last?.text?.utf8.elementsEqual((exact + "뒤").utf8) == true)
    try editor.loadWorkspace(saved)
    let reopened = try editor.workspaceRows()
    precondition(saved == reopened)
    let mixed = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "abc"), file, .init(type: .text, text: "def")])
    try editor.loadWorkspace([mixed])
    editor.setSelectedRange(NSRange(location: 0, length: 7))
    editor.uppercaseWord(nil)
    saved = try editor.workspaceRows()
    precondition(saved[0].content[1] == file && saved[0].content[2].text == "DEF")
    editor.setSelectedRange(NSRange(location: 4, length: 0))
    editor.deleteBackward(nil)
    saved = try editor.workspaceRows()
    precondition(saved[0].content == [.init(type: .text, text: "ABCDEF")])
    editor.undo(nil)
    saved = try editor.workspaceRows()
    precondition(saved[0].content[1] == file)

    // A style-only edit must retain all original part boundaries and the row ID.
    let style = WorkspacePart(type: .style, style: .unchecked)
    let styled = WorkspaceRow(depth: 0, content: [style] + first.content)
    try editor.loadWorkspace([styled, second])
    precondition(editor.outline.rows.map(\.style) == [.unchecked, .normal])
    precondition(styled.navigationTitle == first.navigationTitle)
    precondition(editor.string == "앞\u{fffc}뒤\n\u{fffc}")
    editor.toggleTask(at: 0)
    saved = try editor.workspaceRows()
    precondition(saved[0].id == styled.id && saved[0].content == [.init(type: .style, style: .checked)] + first.content)
    editor.undo(nil)
    saved = try editor.workspaceRows()
    precondition(saved == [styled, second])
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    editor.deleteBackward(nil)
    saved = try editor.workspaceRows()
    precondition(saved[0].content == first.content)
    try editor.loadWorkspace(saved)
    precondition(editor.outline.rows[0].style == .normal)

    // Unknown language IDs must survive edits on clients without a matching highlighter.
    let code = WorkspacePart(type: .style, style: .code, language: "custom-lang_1")
    let block = WorkspaceRow(depth: 0, content: [
        code, .init(type: .text, text: "\n  첫 "),
        .init(type: .text, text: "줄  \n\t"), file, .init(type: .text, text: "\n\n")
    ])
    try editor.loadWorkspace([block, second])
    precondition(block.navigationTitle == "첫 줄")
    precondition(editor.outline.rows[0].style == .code && editor.lines.count == 2)
    precondition(editor.outline.rows[0].language == code.language)
    saved = try editor.workspaceRows()
    precondition(saved == [block, second])
    editor.insertText("시작", replacementRange: here)
    saved = try editor.workspaceRows()
    precondition(saved[0].id == block.id && saved[0].content == [
        code, .init(type: .text, text: "시작\n  첫 줄  \n\t"),
        file, .init(type: .text, text: "\n\n")
    ])
    editor.undo(nil)
    saved = try editor.workspaceRows()
    precondition(saved == [block, second])
    try checkWorkspaceTokenRollback()
    try checkWorkspaceBlockCut(editor)
    print("워크스페이스 첨부, 행 ID, 여러 줄 코드, 한글 조합, 잘라내기와 실행 취소 통과")
}

@MainActor
private func checkWorkspaceBlockCut(_ editor: OutlineEditor) throws {
    let file = WorkspacePart(type: .file, assetID: "pdf", name: "검토\n시안.pdf")
    let header = WorkspacePart(type: .style, style: .code, language: "swift")
    let body = WorkspacePart(type: .text, text: "코드\n\t👩🏽‍💻\u{e000}")
    let block = WorkspaceRow(depth: 0, content: [header, body, file])
    let task = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .checked), .init(type: .text, text: "검토")])
    let empty = WorkspaceRow(depth: 1, content: [header, .init(type: .text, text: "")])
    let child = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "자식")])
    for original in [[block, task, child], [task, empty]] {
        try editor.loadWorkspace(original)
        editor.selectAll(nil)
        editor.cut(nil)
        precondition(editor.string.isEmpty && editor.outline.rows.map(\.style) == [.normal])
        editor.paste(nil)
        let pasted = try editor.workspaceRows()
        precondition(pasted.map(\.depth) == original.map(\.depth))
        precondition(pasted.map(\.content) == original.map(\.content))
        editor.undo(nil)
        editor.undo(nil)
        let restored = try editor.workspaceRows()
        precondition(restored == original)
    }

    let other = WorkspaceRow(depth: 0, content: [header, .init(type: .text, text: "다음")])
    for next in [task, other] {
        let original = [block, next, child]
        try editor.loadWorkspace(original)
        editor.selectParagraph(nil)
        let selected = editor.selectedRange()
        editor.cut(nil)
        editor.paste(nil)
        let pasted = try editor.workspaceRows()
        precondition(pasted.first?.content == block.content && Array(pasted.dropFirst()) == [next, child])
        precondition(!editor.isOutlineMode && editor.selectedRange() == NSRange(location: selected.length, length: 0))
        editor.undo(nil)
        let cut = try editor.workspaceRows()
        precondition(cut == [next, child] && editor.selectedRange().location == 0)
        editor.undo(nil)
        let restored = try editor.workspaceRows()
        precondition(restored == original && editor.selectedRange() == selected)
    }

    // A regular copy at column zero is still literal code, even in the same document.
    try editor.loadWorkspace([task, other])
    editor.selectParagraph(nil)
    editor.copy(nil)
    editor.setSelectedRange(NSRange(location: editor.lines[1].start, length: 0))
    editor.paste(nil)
    precondition(editor.outline.rows.map(\.storedText) == ["검토", "검토\n다음"])

    try editor.loadWorkspace([block, task])
    editor.selectAll(nil)
    editor.copy(nil)
    editor.workspaceID = UUID().uuidString
    try editor.loadWorkspace([WorkspaceRow(depth: 0, content: [])])
    editor.paste(nil)
    let crossSpace = try editor.workspaceRows()
    precondition(crossSpace.count == 2 && crossSpace[1].content == task.content)
    precondition(crossSpace[0].content == [header, .init(type: .text, text: body.text! + "[검토 시안.pdf]")])
}

@MainActor
private func checkWorkspaceImport() throws {
    let parent = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "가")])
    let code = WorkspacePart(type: .style, style: .code, language: "swift")
    let child = WorkspaceRow(depth: 1, content: [code, .init(type: .text, text: "가\n끝")])
    let invalid = WorkspaceRow(depth: 0, content: [code, .init(type: .text, text: "\u{2028}")])
    let control = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "a\u{0}b")])
    var deep = child
    deep.depth = 2
    for rows in [[], [child], [parent, deep], [parent, parent], [invalid], [control]] {
        do {
            _ = try WorkspaceContent().load(rows)
            preconditionFailure("잘못된 워크스페이스 행을 허용함")
        } catch CocoaError.fileReadCorruptFile {}
    }
    let tree = try WorkspaceContent().load([parent, child])
    let copy = try Outline(data: tree.data())
    precondition(copy.rows.map(\.depth) == [0, 1] && copy.rows.last?.language == "swift")
    precondition(copy.rows[1].storedText.utf8.elementsEqual("가\n끝".utf8))
    let (added, id) = try tree.editing(.newRow, 1...1)!
    precondition(id == 3 && added.rows.map(\.id) == [1, 2, 3])
}

@MainActor
private func checkExportingWorkspaceRows() throws {
    let content = WorkspaceContent()
    let original = ["앞", "가", "다음", "끝"].map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: $0)]) }
    let tree = try content.load(original)
    var source = tree.rows
    source[1].text = "가"
    source[2].style = .heading2
    source.insert(Row(id: 5, depth: 0, text: "사이"), at: 1)
    content.updateIDs(source)
    let split = try content.export.rows(source)
    precondition(split[1].content[0].text == "사이" && split[2].content[0].text!.utf8.elementsEqual("가".utf8))
    source.remove(at: 1)
    source[2] = Row(id: source[2].id, depth: 1, text: "다음")
    content.updateIDs(source)
    let joined = try content.export.rows(source)
    precondition(joined[1] == split[2] && joined[2].depth == 1 && joined[2].content.count == 1)

    // The same scalar can be an attachment token in the editor and a literal in saved text.
    let mixed = WorkspaceContent()
    let file = WorkspacePart(type: .file, assetID: "file", name: "견적서")
    let parts = [WorkspacePart(type: .text, text: "가"), WorkspacePart(type: .text, text: "나")]
    let captioned = WorkspacePart(type: .text, text: "설명", name: "이름", width: 80, caption: "유지")
    let attached = [WorkspaceRow(depth: 0, content: [file]), WorkspaceRow(depth: 1, content: parts),
                    WorkspaceRow(depth: 1, content: [captioned])]
    let outline = try mixed.load(attached)
    let result = try mixed.export.rows(outline.rows)
    precondition(result == attached)
}
