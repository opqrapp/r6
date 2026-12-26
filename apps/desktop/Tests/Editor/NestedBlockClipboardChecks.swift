import AppKit

@MainActor
func checkNestedBlockClipboard() throws {
    try checkParagraphReplacement()
    try checkCopyBeforeFinalBlank()
    try checkCutBeforeEmptyBlock()
    try checkPartialCodeCopy()
    try checkMixedParagraphCuts()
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
private func checkCopyBeforeFinalBlank() throws {
    let code = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code, language: "swift"),
                                               .init(type: .text, text: "한글\n\t코드")])
    let title = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .heading1), .init(type: .text, text: "제목")])
    let next = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "다음")])
    let other = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "대상")])
    let tail = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "끝")])
    for depth in [0, 1] {
        let blank = WorkspaceRow(depth: depth, content: [])
        try editor.loadWorkspace([code, blank])
        editor.selectParagraph(nil)
        editor.copy(nil)
        try editor.loadWorkspace([title, next])
        editor.paste(nil)
        let inserted = try editor.workspaceRows()
        precondition(inserted.first?.content == code.content && Array(inserted.dropFirst()) == [title, next])
        for multiple in [false, true] {
            let target = multiple ? [title, next, other, tail] : [title, next]
            try editor.loadWorkspace(target)
            let indices = multiple ? [0, 2] : [0]
            let ranges = indices.map { NSValue(range: editor.textRange($0...$0, includingBreak: true)) }
            editor.setSelectedRanges(ranges, affinity: .downstream, stillSelecting: false)
            editor.paste(nil)
            let rows = try editor.workspaceRows()
            precondition(rows.first?.content == code.content)
            precondition(Array(rows.dropFirst()) == (multiple ? [next, tail] : [next]))
            precondition(editor.selectedRange() == NSRange(location: editor.lines[1].start, length: 0))
            editor.undo(nil)
            let restored = try editor.workspaceRows()
            precondition(restored == target && editor.selectedRanges == ranges)
            editor.redo(nil)
            let repeated = try editor.workspaceRows()
            precondition(repeated == rows)
        }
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

@MainActor
private func checkCutBeforeEmptyBlock() throws {
    let previous = editor.workspaceID
    defer { editor.workspaceID = previous }
    editor.workspaceID = UUID().uuidString
    let title = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .heading2), .init(type: .text, text: "제목")])
    let task = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .checked),
                                                .init(type: .text, text: "완료"),
                                                .init(type: .file, assetID: "id", name: "첨부.pdf")])
    let header = WorkspacePart(type: .style, style: .code, language: "swift")
    let destination = [WorkspaceRow(depth: 0, content: [header, .init(type: .text, text: "\tA\nB")]),
                       WorkspaceRow(depth: 1, content: [.init(type: .text, text: "자식")])]
    for depth in [0, 1] {
        let blank = WorkspaceRow(depth: depth, content: [header])
        try editor.loadWorkspace([title, task, blank])
        editor.setSelectedRange(NSRange(location: editor.lines[1].start, length: 0))
        editor.selectParagraph(nil)
        editor.cut(nil)
        let cut = try editor.workspaceRows()
        precondition(cut.count == 2 && cut[1].id == blank.id)
        precondition(editor.editingPasteboard.string(forType: .string) == "완료[첨부.pdf]\n")

        try editor.loadWorkspace(destination)
        editor.paste(nil)
        let pasted = try editor.workspaceRows()
        precondition(pasted.first?.content == task.content && Array(pasted.dropFirst()) == destination)
        editor.undo(nil)
        let restored = try editor.workspaceRows()
        precondition(restored == destination)
        editor.redo(nil)
        let repeated = try editor.workspaceRows()
        precondition(repeated == pasted)
    }
}

@MainActor
private func checkMixedParagraphCuts() throws {
    let previous = editor.workspaceID
    let motion = editor.allowsMotion
    editor.workspaceID = UUID().uuidString
    editor.allowsMotion = false
    defer {
        editor.workspaceID = previous
        editor.allowsMotion = motion
    }
    func row(_ depth: Int, _ style: RowStyle, _ text: String, _ attachment: WorkspacePart? = nil) -> WorkspaceRow {
        var parts: [WorkspacePart] = []
        if style != .normal {
            parts.append(.init(type: .style, style: style, language: style == .code ? "swift" : nil))
        }
        if !text.isEmpty || style == .code { parts.append(.init(type: .text, text: text)) }
        if let attachment { parts.append(attachment) }
        return WorkspaceRow(depth: depth, content: parts)
    }
    let image = WorkspacePart(type: .image, assetID: "image", name: "그림.png")
    let pdf = WorkspacePart(type: .file, assetID: "pdf", name: "문서.pdf")
    let endings = [row(0, .normal, "끝"), row(0, .code, ""), row(0, .code, "끝\n"), row(0, .normal, "")]
    var cases = 0
    for depth in [0, 1] {
        for last in endings {
            let rows = [row(0, .heading1, "제목"), row(0, .numbered, "하나"), row(depth, .quote, "인용", image),
                        row(depth, .code, "ab\n\tc\n"), row(0, .numbered, "둘", pdf), last]
            for start in rows.indices {
                for stop in (start + 1)...rows.count {
                    try editor.loadWorkspace(rows)
                    let a = editor.lines[start].start
                    let b = stop == rows.count ? editor.string.utf16.count : editor.lines[stop].start
                    guard a < b else { continue }
                    let selection = NSRange(location: a, length: b - a)
                    editor.setSelectedRange(selection)
                    editor.cut(nil)
                    let cut = try editor.workspaceRows()
                    precondition(cut != rows)
                    editor.paste(nil)
                    let restored = try editor.workspaceRows()
                    precondition(restored == rows, "depth \(depth), \(start)..<\(stop), \(last)")
                    precondition(editor.selectedRange() == NSRange(location: b, length: 0))
                    editor.undo(nil)
                    let undone = try editor.workspaceRows()
                    precondition(undone == cut)
                    editor.undo(nil)
                    let original = try editor.workspaceRows()
                    precondition(original == rows && editor.selectedRange() == selection)
                    cases += 1
                }
            }
        }
    }
    precondition(cases == 164)
}
