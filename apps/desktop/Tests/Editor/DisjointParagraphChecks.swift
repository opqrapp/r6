import AppKit

@MainActor
func checkDisjointParagraphs() throws {
    let previous = editor.workspaceID
    defer { editor.workspaceID = previous }
    editor.workspaceID = UUID().uuidString
    let title = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .heading1),
                                                .init(type: .text, text: "제목")])
    let middle = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "사이")])
    let code = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code, language: "swift"),
                                               .init(type: .text, text: "A\n\t코드\n    x"),
                                               .init(type: .file, assetID: "a", name: "A.txt")])
    let tail = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .checked),
                                               .init(type: .text, text: "끝")])
    let blank = WorkspaceRow(depth: 0, content: [])
    try checkLastBody([title, middle, code], blank: blank)
    let nested = WorkspaceRow(depth: 1, content: tail.content)
    try checkLastBody([title, middle, code, nested], blank: blank)
    let source = [title, middle, code, tail]
    let board = editor.editingPasteboard
    func select() {
        let ranges = [0, 2].map { NSValue(range: editor.textRange($0...$0, includingBreak: true)) }
        editor.setSelectedRanges(ranges, affinity: .downstream, stillSelecting: false)
    }

    for cutting in [false, true] {
        try editor.loadWorkspace(source)
        select()
        let ranges = editor.selectedRanges
        if cutting {
            editor.cut(nil)
        } else {
            editor.copy(nil)
            editor.deleteBackward(nil)
        }
        let removed = try editor.workspaceRows()
        precondition(removed == [middle, tail])
        precondition(editor.selectedRange() == NSRange(location: editor.lines[1].start, length: 0))
        precondition(board.string(forType: .string) == "제목\nA\n\t코드\n    x[A.txt]\n")
        editor.undo(nil)
        let restored = try editor.workspaceRows()
        precondition(restored == source && editor.selectedRanges == ranges)
        editor.redo(nil)
        let repeated = try editor.workspaceRows()
        precondition(repeated == removed)

        try editor.loadWorkspace([blank])
        editor.paste(nil)
        let pasted = try editor.workspaceRows()
        precondition(pasted.map(\.content) == [title.content, code.content, blank.content])
        precondition(pasted.map(\.depth) == [0, 0, 0] && pasted.last?.id == blank.id)
        editor.undo(nil)
        let undone = try editor.workspaceRows()
        precondition(undone == [blank])
    }

    // Disjoint paragraphs paste once. Adjacent ranges share one final newline.
    try editor.loadWorkspace(source)
    select()
    editor.copy(nil)
    for indices in [[0, 2], [0, 1, 2]] {
        try editor.loadWorkspace(source)
        let parts = indices.map { NSValue(range: editor.textRange($0...$0, includingBreak: true)) }
        editor.setSelectedRanges(parts, affinity: .downstream, stillSelecting: false)
        let ranges = editor.selectedRanges
        editor.paste(nil)
        let pasted = try editor.workspaceRows()
        precondition(pasted.prefix(2).map(\.content) == [title.content, code.content])
        precondition(Array(pasted.dropFirst(2)) == (indices.count == 2 ? [middle, tail] : [tail]))
        precondition(editor.selectedRange() == NSRange(location: editor.lines[2].start, length: 0))
        editor.undo(nil)
        let restored = try editor.workspaceRows()
        precondition(restored == source && editor.selectedRanges == ranges)
        editor.redo(nil)
        let repeated = try editor.workspaceRows()
        precondition(repeated == pasted)
    }

    try editor.loadWorkspace(source)
    select()
    board.clearContents()
    precondition(board.setString("첫째\r\n둘째\r\n", forType: .string))
    editor.paste(nil)
    let plain = try editor.workspaceRows()
    precondition(editor.string == "첫째\n둘째\n사이\n끝" && Array(plain.dropFirst(2)) == [middle, tail])
    precondition(editor.selectedRange() == NSRange(location: editor.lines[2].start, length: 0))

    // A paste replaces all selected bodies, inserting only at the first.
    for copied in [[code], [title, code]] {
        try editor.loadWorkspace(copied)
        editor.selectAll(nil)
        editor.copy(nil)
        let target = [middle, title, tail]
        try editor.loadWorkspace(target)
        let ranges = [0, 2].map { NSValue(range: editor.textRange($0...$0)) }
        editor.setSelectedRanges(ranges, affinity: .downstream, stillSelecting: false)
        editor.paste(nil)
        let pasted = try editor.workspaceRows()
        precondition(pasted.count == copied.count + 2)
        precondition(pasted.prefix(copied.count).map(\.content) == copied.map(\.content))
        precondition(pasted[copied.count] == title && pasted.last?.id == tail.id)
        precondition(editor.outline.rows.last?.style == .checked && editor.outline.rows.last?.text == "")
        precondition(editor.selectedRange() == NSRange(location: editor.lines[copied.count].start - 1, length: 0))
        editor.undo(nil)
        let restored = try editor.workspaceRows()
        precondition(restored == target && editor.selectedRanges == ranges)
        editor.redo(nil)
        let repeated = try editor.workspaceRows()
        precondition(repeated == pasted)
    }

    // A partial selection or a code destination keeps its surrounding style.
    try editor.loadWorkspace([title])
    editor.selectAll(nil)
    editor.copy(nil)
    for first in [middle, code] {
        try editor.loadWorkspace([first, tail])
        let body = first == code ? editor.textRange(0...0) : NSRange(location: 0, length: 1)
        let ranges = [body, editor.textRange(1...1)].map(NSValue.init(range:))
        editor.setSelectedRanges(ranges, affinity: .downstream, stillSelecting: false)
        editor.paste(nil)
        let row = editor.outline.rows[0]
        precondition(row.style == (first == code ? .code : .normal))
        precondition(row.text == (first == code ? "제목" : "제목이"))
    }

    let child = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "숨김")])
    let folded = [title, child, middle, code, tail]
    for cutting in [false, true] {
        try editor.loadWorkspace(folded)
        editor.collapseRow(nil)
        select()
        let change = board.changeCount
        if cutting { editor.cut(nil) } else { editor.deleteForward(nil) }
        let expanded = try editor.workspaceRows()
        precondition(expanded == folded && editor.lines.count == folded.count)
        precondition(board.changeCount == change && window.undoManager?.canUndo == false)
    }
}

@MainActor
private func checkLastBody(_ source: [WorkspaceRow], blank: WorkspaceRow) throws {
    try checkLastBodyPaste(source)
    for cutting in [false, true] {
        try editor.loadWorkspace(source)
        let ranges = [0...0, 2...(source.count - 1)].map {
            NSValue(range: editor.textRange($0, includingBreak: true))
        }
        editor.setSelectedRanges(ranges, affinity: .downstream, stillSelecting: false)
        if cutting {
            editor.cut(nil)
        } else {
            editor.copy(nil)
            editor.deleteForward(nil)
        }
        let removed = try editor.workspaceRows()
        precondition(removed.count == 2 && removed[0] == source[1] && removed[1].id == source[2].id)
        let code = editor.outline.rows[1]
        precondition(code.style == .code && code.language == "swift" && code.text.isEmpty)
        precondition(editor.selectedRange() == NSRange(location: editor.lines[1].start, length: 0))
        editor.undo(nil)
        let restored = try editor.workspaceRows()
        precondition(restored == source && editor.selectedRanges == ranges)
        editor.redo(nil)
        let repeated = try editor.workspaceRows()
        precondition(repeated == removed)

        try editor.loadWorkspace([blank])
        editor.paste(nil)
        let pasted = try editor.workspaceRows()
        let copied = [source[0]] + source.dropFirst(2)
        precondition(pasted.map(\.content) == copied.map(\.content))
        precondition(pasted.map(\.depth) == copied.map(\.depth))
    }
}

@MainActor
private func checkLastBodyPaste(_ source: [WorkspaceRow]) throws {
    let child = WorkspaceRow(depth: 1, content: [.init(type: .image, assetID: "image", name: "그림.png")])
    let target = [source[0], source[1], child] + source.dropFirst(2)
    for plain in [false, true] {
        if plain {
            let board = editor.editingPasteboard
            board.clearContents()
            precondition(board.setString("첫째\r\n둘째\r\n", forType: .string))
        } else {
            try editor.loadWorkspace([source[2], source[1]])
            editor.selectParagraph(nil)
            editor.copy(nil)
        }

        for folded in [false, true] {
            try editor.loadWorkspace(target)
            if folded { editor.fold(true, at: 1) }
            let last = (folded ? 2 : 3)...(editor.lines.count - 1)
            let ranges = [0...0, last].map { NSValue(range: editor.textRange($0, includingBreak: true)) }
            editor.setSelectedRanges(ranges, affinity: .downstream, stillSelecting: false)
            editor.paste(nil)
            let result = try editor.workspaceRows()
            let inserted = plain ? 2 : 1
            precondition(result.count == inserted + 3 && result.suffix(3).dropLast() == target[1...2])
            precondition(result.last?.id == source[2].id && editor.outline.rows.last?.text == "")
            precondition(editor.outline.rows.last?.language == "swift")
            if plain {
                precondition(editor.outline.rows.prefix(2).map(\.text) == ["첫째", "둘째"])
            } else {
                precondition(result[0].content == source[2].content)
            }
            precondition(editor.lines[inserted].controls.collapsed == folded)
            precondition(editor.selectedRange() == NSRange(location: editor.lines[inserted].start, length: 0))
            editor.undo(nil)
            let restored = try editor.workspaceRows()
            precondition(restored == target && editor.selectedRanges == ranges)
            editor.redo(nil)
            let repeated = try editor.workspaceRows()
            precondition(repeated == result)
        }
    }
}
