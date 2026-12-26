import AppKit

@MainActor
func checkCodeReturnAcrossRows() throws {
    try checkParagraphInput()
    try checkParagraphComposition()
    try checkUnwrapParent()
    let body = "\tAB\n    CD"
    let block = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code, language: "swift"),
                                                .init(type: .text, text: body)])
    for depth in [0, 1] {
        let next = WorkspaceRow(depth: depth, content: [.init(type: .text, text: "본문")])
        let source = [block, next]
        for soft in [false, true] {
            try editor.loadWorkspace(source)
            let selections = [
                NSValue(range: NSRange(location: body.utf16.count, length: 0)),
                NSValue(range: NSRange(location: editor.lines[1].start, length: 1))
            ]
            editor.setSelectedRanges(selections, affinity: .downstream, stillSelecting: false)
            if soft { editor.insertLineBreak(nil) } else { editor.insertNewline(nil) }

            let result = try editor.workspaceRows()
            precondition(result.map(\.id) == source.map(\.id) && result[1] == next)
            precondition(result[0].content.first == block.content.first)
            precondition(result[0].content.last?.text == body + "\n    ")
            let shifted = editor.selectedRanges
            precondition(shifted.map(\.rangeValue) == [
                NSRange(location: body.utf16.count + 5, length: 0),
                NSRange(location: editor.lines[1].start, length: 1)
            ])
            editor.undo(nil)
            let restored = try editor.workspaceRows()
            precondition(restored == source && editor.selectedRanges == selections)
            editor.redo(nil)
            let repeated = try editor.workspaceRows()
            precondition(repeated == result && editor.selectedRanges == shifted)
        }
    }
}

@MainActor
private func checkParagraphInput() throws {
    let quote = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .quote), .init(type: .text, text: "인용")])
    let block = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code, language: "swift"),
                                                .init(type: .text, text: "x\n\ty")])
    let task = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .checked), .init(type: .text, text: "완료")])
    for depth in [0, 1] {
        for first in [quote, block] {
            for next in [block, task] {
                let following = WorkspaceRow(depth: depth, content: next.content)
                let child = WorkspaceRow(depth: depth + 1, content: [.init(type: .file, assetID: "pdf", name: "첨부.pdf")])
                let rows = [first, following, child]
                for mode in ["type", "mark", "paste"] {
                    try editor.loadWorkspace(rows)
                    let range = NSRange(location: 1, length: editor.lines[1].start - 1)
                    editor.setSelectedRange(range)
                    let input = "한\r\n" + (mode == "paste" ? "" : "\t") + "글\r\n"
                    if mode == "paste" {
                        let board = editor.editingPasteboard
                        board.clearContents()
                        precondition(board.setString(input, forType: .string))
                        editor.paste(nil)
                    } else {
                        if mode == "mark" { mark("ㅎ") }
                        type(input)
                    }
                    let saved = try editor.workspaceRows()
                    precondition(saved.suffix(2) == [following, child])
                    precondition(saved.first?.id == first.id && saved.first?.content.first == first.content.first)
                    let second = mode == "paste" ? "글" : "\t글"
                    if first == block {
                        precondition(saved.count == 3 && saved[0].content.last?.text == "x한\n" + second)
                    } else {
                        precondition(saved.count == 4 && saved[0].content.last?.text == "인한")
                        precondition(saved[1].depth == depth && saved[1].content == [.init(type: .text, text: second)])
                    }
                    let offset = editor.lines[saved.count - 2].start
                    precondition(editor.selectedRange() == NSRange(location: offset, length: 0))
                    editor.undo(nil)
                    let original = try editor.workspaceRows()
                    precondition(original == rows && editor.selectedRange() == range)
                    editor.redo(nil)
                    let repeated = try editor.workspaceRows()
                    precondition(repeated == saved)
                }
            }
        }
    }
}

@MainActor
private func checkUnwrapParent() throws {
    let code = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code, language: "swift"),
                                               .init(type: .text, text: "한\n\t글\n")])
    let child = WorkspaceRow(depth: 1, content: [.init(type: .style, style: .checked), .init(type: .text, text: "완료")])
    let file = WorkspaceRow(depth: 2, content: [.init(type: .file, assetID: "doc", name: "설명.pdf")])
    let source = [code, child, file]
    for folded in [false, true] {
        try editor.loadWorkspace(source)
        if folded { editor.collapseRow(nil) }
        let visible = editor.string
        editor.deleteBackward(nil)
        let saved = try editor.workspaceRows()
        precondition(editor.string == "한\n\t글\n\n완료\n\u{fffc}")
        precondition(saved.map(\.depth) == [0, 1, 1, 1, 2])
        precondition(saved[0].id == code.id && saved.suffix(2) == [child, file])
        editor.undo(nil)
        let original = try editor.workspaceRows()
        precondition(original == source && editor.string == visible)
        precondition(editor.lines[0].controls.collapsed == folded)
        editor.redo(nil)
        let repeated = try editor.workspaceRows()
        precondition(repeated == saved && !editor.lines[0].controls.collapsed)
    }
}

@MainActor
private func checkParagraphComposition() throws {
    let first = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞")])
    let block = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code, language: "swift"),
                                                .init(type: .text, text: "a\nb")])
    let next = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "다음")])
    for following in [next, block] {
        let source = [first, following]
        try editor.loadWorkspace(source)
        editor.setSelectedRange(NSRange(location: 1, length: 1))
        mark("ㄱ")
        editor.deleteToBeginningOfLine(nil)
        editor.finishComposition()
        precondition(editor.string == (following == block ? "a\nb" : "다음"), editor.string.debugDescription)
        precondition(editor.selectedRange() == NSRange(location: 0, length: 0))
        editor.undo(nil)
        let restored = try editor.workspaceRows()
        precondition(restored == source)

        editor.setSelectedRange(NSRange(location: 1, length: 1))
        mark("ㄱ")
        mark("\r\n")
        editor.moveRight(nil)
        editor.finishComposition()
        precondition(editor.selectedRange() == NSRange(location: 3, length: 0))
        let unchanged = try editor.workspaceRows()
        precondition(unchanged == source)
    }

    try editor.loadWorkspace([block, first, next])
    editor.setSelectedRange(NSRange(location: 3, length: editor.lines[2].start - 3))
    mark("ㅎ")
    type("한\r\n")
    let saved = try editor.workspaceRows()
    precondition(saved.count == 2 && saved.last == next)
    precondition(saved[0].content.last?.text == "a\nb한")
}
