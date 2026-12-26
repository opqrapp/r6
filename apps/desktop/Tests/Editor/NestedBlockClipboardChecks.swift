import AppKit

@MainActor
func checkNestedBlockClipboard() throws {
    try checkParagraphReplacement()
    try checkPartialCodeCopy()
    let shape: [(Int, RowStyle, String)] = [
        (0, .heading1, "제목"), (0, .numbered, "목록"), (1, .unchecked, "하위"),
        (2, .numbered, "가"), (2, .numbered, "나"), (0, .numbered, "다음"),
        (1, .code, "\t코드\n\tx"), (1, .quote, "인용"), (0, .normal, "본문")
    ]
    let source = shape.map { depth, style, text in
        let header = WorkspacePart(type: .style, style: style, language: style == .code ? "swift" : nil)
        let body = WorkspacePart(type: .text, text: text)
        return WorkspaceRow(depth: depth, content: style == .normal ? [body] : [header, body])
    }
    let blank = try Outline().data()
    for outlineMode in [false, true] {
        try editor.loadWorkspace(source)
        let start = editor.lines[2].start
        let end = editor.string.utf16.count
        editor.setSelectedRange(NSRange(location: start, length: end - start))
        if outlineMode { editor.toggleOutlineMode(nil) }
        editor.copy(nil)
        let text = editor.editingPasteboard.string(forType: .string)
        precondition(text == "하위\n\t가\n\t나\n다음\n\t\t코드\n\tx\n\t인용\n본문")
        if !outlineMode {
            editor.paste(nil)
            let same = try editor.workspaceRows()
            precondition(same == source && editor.selectedRange() == NSRange(location: end, length: 0))
            precondition(window.undoManager?.canUndo == false)
        }
        for destinationOutline in [false, true] {
            try editor.load(blank)
            if destinationOutline { editor.toggleOutlineMode(nil) }
            editor.paste(nil)
            let copied = editor.outline.rows.prefix(7)
            precondition(copied.map(\.depth) == [0, 1, 1, 0, 1, 1, 0])
            precondition(copied.map(\.storedText) == shape.dropFirst(2).map { $0.2 })
            precondition(copied.map(\.style) == shape.dropFirst(2).map { $0.1 } && copied[4].language == "swift")
            editor.undo(nil)
            try editor.verifySaved(blank)
        }
    }

    // Identical text at different depths is still a real hierarchy edit.
    var flat = Array(source.dropFirst(2))
    for index in flat.indices { flat[index].depth = 0 }
    try editor.loadWorkspace(flat)
    editor.selectAll(nil)
    editor.paste(nil)
    precondition(editor.outline.rows.map(\.depth) == [0, 1, 1, 0, 1, 1, 0])
    editor.undo(nil)
    let restored = try editor.workspaceRows()
    precondition(restored == flat)
}

@MainActor
private func checkParagraphReplacement() throws {
    let code = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code, language: "javascript"),
                                               .init(type: .text, text: "const x = 1;\n\tlog(x);\n")])
    let title = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .heading2),
                                                .init(type: .text, text: "제목")])
    let child = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "하위")])
    for next in [title, code] {
        let original = [code, WorkspaceRow(depth: 0, content: next.content), child]
        try editor.loadWorkspace(original)
        editor.selectParagraph(nil)
        editor.copy(nil)
        editor.paste(nil)
        let same = try editor.workspaceRows()
        precondition(same == original && window.undoManager?.canUndo == false)
        precondition(editor.selectedRange() == NSRange(location: editor.lines[1].start, length: 0))

        let other = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "대상")])
        let target = [title, other, WorkspaceRow(depth: 0, content: next.content), child]
        try editor.loadWorkspace(target)
        let selection = NSRange(location: 0, length: editor.lines[2].start)
        editor.setSelectedRange(selection)
        editor.paste(nil)
        let result = try editor.workspaceRows()
        precondition(result.count == 3 && result[0].content == code.content)
        precondition(result.dropFirst() == target.suffix(2))
        precondition(editor.selectedRange() == NSRange(location: editor.lines[1].start, length: 0))
        editor.undo(nil)
        let undo = try editor.workspaceRows()
        precondition(undo == target && editor.selectedRange() == selection)
        editor.redo(nil)
        let redo = try editor.workspaceRows()
        precondition(redo == result)
    }
}

@MainActor
private func checkPartialCodeCopy() throws {
    let rows = [
        WorkspaceRow(depth: 0, content: [.init(type: .style, style: .heading1), .init(type: .text, text: "시작")]),
        WorkspaceRow(depth: 1, content: [.init(type: .style, style: .code, language: "swift"),
                                         .init(type: .text, text: "ab\n\tx\n    y")]),
        WorkspaceRow(depth: 0, content: [.init(type: .style, style: .checked), .init(type: .text, text: "완료")])
    ]
    try editor.loadWorkspace(rows)
    let length = editor.string.utf16.count
    for start in 0..<length {
        for end in (start + 1)...length {
            let range = NSRange(location: start, length: end - start)
            editor.setSelectedRange(range)
            editor.copy(nil)
            editor.paste(nil)
            let saved = try editor.workspaceRows()
            precondition(saved == rows && window.undoManager?.canUndo == false, "range \(range)")
            precondition(editor.selectedRange() == NSRange(location: end, length: 0))
        }
    }
}
