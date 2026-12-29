import AppKit

@MainActor
func checkVisibleLines() throws {
    let source = (0..<275).map { i in
        WorkspaceRow(depth: i == 10 ? 1 : 0, content: [.init(type: .text, text: "가🙂\(i)")])
    } + [WorkspaceRow(depth: 0, content: [])]
    let reference = OutlineEditor(frame: NSRect(x: 0, y: 0, width: 600, height: 480))
    try editor.loadWorkspace(source)

    // Compare incremental edits to a fresh load with no paragraph reuse.
    func verify(line: UInt = #line) throws {
        let rows = editor.outline.rows
        let lines = editor.lines
        precondition(lines.direct != nil && lines.count == rows.count)
        try reference.loadWorkspace(editor.workspaceRows())
        let expected = reference.textStorage!, actual = editor.textStorage!
        precondition(expected.string.utf8.elementsEqual(actual.string.utf8), "문단 본문 \(line)")
        var offset = 0
        for i in rows.indices {
            let row = rows[i]
            let parent = i + 1 < rows.count && rows[i + 1].depth > row.depth
            precondition(lines[i].controls.parent == parent && lines[i].controls.style == row.style)
            precondition(lines[i].controls.number == reference.lines[i].controls.number)
            precondition(lines[i].row == i && lines[i].start == offset && editor.line(at: offset) == i)
            precondition(editor.visibleIndex(ofID: row.id) == i)
            if offset < actual.length {
                for key in [NSAttributedString.Key.font, .paragraphStyle, .strikethroughStyle] {
                    let a = actual.attribute(key, at: offset, effectiveRange: nil) as? NSObject
                    let b = expected.attribute(key, at: offset, effectiveRange: nil) as? NSObject
                    precondition(a == b, "문단 서식 \(line), 행 \(i)")
                }
            }
            offset += row.text.utf16.count
            precondition(editor.line(at: offset) == i)
            offset += 1
        }
        precondition(offset == actual.length + 1 && editor.deepestLevel == 1)
    }

    func select(_ index: Int, _ column: Int = 0) {
        editor.setSelectedRange(NSRange(location: editor.lines[index].start + column, length: 0))
    }
    try verify()
    select(127, 1)
    let caret = editor.selectedRange()
    editor.insertNewline(nil)
    try verify()
    editor.undo(nil)
    precondition(editor.selectedRange() == caret)
    try verify()
    editor.redo(nil)
    try verify()
    editor.deleteBackward(nil)
    try verify()
    select(1, 1)
    mark("ㅎ")
    type("가🙂")
    try verify()
    editor.undo(nil)
    try verify()
    editor.redo(nil)
    try verify()

    // The preceding row must pick up the code header gap and lose it again on undo.
    editor.changeStyle(.code, at: 192)
    try verify()
    editor.undo(nil)
    try verify()
    editor.redo(nil)
    try verify()
    select(editor.lines.count - 1)
    editor.insertNewline(nil)
    try verify()
    editor.undo(nil)
    try verify()
    editor.deleteBackward(nil)
    try verify()
    editor.undo(nil)
    try verify()

    // A single numbered row keeps direct lookup for edits elsewhere in the document.
    editor.changeStyle(.numbered, at: 2)
    precondition(editor.lines.direct != nil && editor.lines[2].controls.number == 1)
    select(194, 1)
    type("가🙂")
    try verify()
    editor.undo(nil)
    try verify()
    editor.redo(nil)
    try verify()
    editor.undo(nil)
    editor.insertNewline(nil)
    try verify()
    editor.undo(nil)
    let moved = editor.outline.rows[194].id
    editor.moveRowUp(nil)
    precondition(editor.visibleIndex(ofID: moved) == 193)
    try verify()
    editor.undo(nil)
    try verify()
    editor.undo(nil)
    try verify()
    select(9)
    editor.collapseRow(nil)
    precondition(editor.lines.direct == nil && editor.lines[10].row == 11)
    editor.expandRow(nil)
    try verify()
    editor.focusInRow(nil)
    precondition(editor.lines.direct == nil && editor.lines[0].row == 9)
    editor.focusOutRow(nil)
    try verify()
    try checkProjectedBranches(source)
    try checkSparseNumbering()
    try checkCompletedProjection()
    try editor.load(Outline().data())
    print("줄 위치와 문단 서식, 한글 조합·구조 편집 실행 취소·다시 실행 통과")
}

@MainActor
private func checkCompletedProjection() throws {
    let rows: [(Int, RowStyle, String)] = [
        (0, .numbered, "첫 항목"),
        (0, .checked, "완료한 부모"),
        (1, .unchecked, "미완료 자식"),
        (2, .heading2, "손자 제목"),
        (1, .checked, "직접 완료한 자식"),
        (2, .normal, "완료한 자식의 메모"),
        (0, .numbered, "다음 항목"),
        (0, .normal, "접힌 가지"),
        (1, .normal, "접힌 메모")
    ]
    try editor.loadWorkspace(rows.map { depth, style, text in
        var content: [WorkspacePart] = []
        if style != .normal { content.append(.init(type: .style, style: style)) }
        content.append(.init(type: .text, text: text))
        return WorkspaceRow(depth: depth, content: content)
    })
    let outline = editor.outline.rows
    precondition(editor.lines.filter(\.controls.inheritedCompletion).map(\.row) == [2, 3, 4, 5])
    precondition(editor.lines[3].controls.style == .heading2)
    precondition(editor.completedBranch(containing: 5) == 1 && editor.completedBranch(containing: 7) == nil)

    editor.fold(true, at: 7)
    editor.setHidesCompletedRows(true)
    precondition(editor.lines.map(\.row) == [0, 6, 7])
    precondition(!editor.lines.contains(where: \.controls.hasHiddenCompletedChildren))
    precondition(editor.lines[1].controls.number == 1 && editor.lines[2].controls.collapsed)
    precondition(editor.string == "첫 항목\n다음 항목\n접힌 가지")
    editor.setHidesCompletedRows(false)
    precondition(editor.lines.map(\.row) == Array(0...7))

    editor.focus(on: 2)
    precondition(editor.lines.map(\.row) == [2, 3] && editor.lines.allSatisfy(\.controls.inheritedCompletion))
    editor.setHidesCompletedRows(true)
    precondition(editor.completionScopeIsEmpty && editor.focusID == outline[2].id)
    editor.setHidesCompletedRows(false)
    precondition(!editor.completionScopeIsEmpty && editor.lines.map(\.row) == [2, 3])
    editor.goHome(nil)

    editor.toggleTask(at: 1)
    precondition(editor.lines.filter(\.controls.inheritedCompletion).map(\.row) == [5])
    precondition(editor.outline.rows[2].style == .unchecked && editor.outline.rows[4].style == .checked)
    editor.setHidesCompletedRows(true)
    precondition(editor.lines.map(\.row) == [0, 1, 2, 3, 6, 7])
    precondition(editor.lines.filter(\.controls.hasHiddenCompletedChildren).map(\.row) == [1])
    precondition(editor.lines[1].controls.hiddenCompletedChildCount == 1 && !editor.lines[1].controls.allChildrenHidden)

    // The checked grandchild must not increase the count of two hidden direct children.
    editor.changeStyle(.checked, at: 3)
    editor.changeStyle(.checked, at: 2)
    precondition(editor.lines.map(\.row) == [0, 1, 6, 7] && editor.lines[1].controls.allChildrenHidden)
    precondition(editor.lines[1].controls.hiddenCompletedChildCount == 2)
    editor.fold(true, at: 1)
    precondition(editor.lines[1].controls.collapsed && editor.lines[1].controls.hiddenCompletedChildCount == 0)
    editor.fold(false, at: 1)
    precondition(editor.lines.map(\.row) == [0, 1, 6, 7] && editor.lines[1].controls.hiddenCompletedChildCount == 2)
    editor.setHidesCompletedRows(false)
    precondition(editor.lines.map(\.row) == Array(0...7))
    precondition(editor.lines.allSatisfy { $0.controls.hiddenCompletedChildCount == 0 })

    // A visible sibling after a hidden one keeps the parent's disclosure available.
    editor.changeStyle(.unchecked, at: 4)
    editor.setHidesCompletedRows(true)
    precondition(editor.lines[1].controls.hiddenCompletedChildCount == 1 && !editor.lines[1].controls.allChildrenHidden)
    editor.changeStyle(.unchecked, at: 2)
    precondition(editor.lines.filter(\.controls.hasHiddenCompletedChildren).map(\.row) == [2])
    editor.focus(on: 2)
    precondition(editor.lines.count == 1 && editor.lines[0].controls.hiddenCompletedChildCount == 1)
    editor.goHome(nil)
    editor.setHidesCompletedRows(false)
}

@MainActor
private func checkSparseNumbering() throws {
    // The eighth root and the first nested item both have long subtrees.
    var rows = (0..<1024).map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: "항목 \($0)")]) }
    for i in 9...519 { rows[i].depth = min(i - 8, 4) }
    rows[520].depth = 2
    for i in Array(1...8) + [10, 520, 521] + Array(523...526) {
        rows[i].content.insert(.init(type: .style, style: .numbered), at: 0)
    }
    try editor.loadWorkspace(rows)

    func verify(_ number: Int, shift: Int = 0, projected: Bool = false, line: UInt = #line) {
        let lines = editor.lines
        precondition((lines.direct == nil) == projected, "번호 조회 경로 \(line)")
        precondition(lines[10 + shift].controls.number == 1 && lines[520 + shift].controls.number == 2)
        precondition(lines[523 + shift].controls.number == 1)
        let last = lines[521 + shift]
        precondition(last.controls.number == number, "형제 번호 \(line)")
        let stored = editor.textStorage!.attribute(.paragraphStyle, at: last.start, effectiveRange: nil)
        let paragraph = stored as! NSParagraphStyle
        let width: CGFloat = number == 9 ? 26 : 36
        precondition(paragraph.firstLineHeadIndent == width && paragraph.headIndent == width, "번호 폭 \(line)")
    }

    // Sixteen numbers are exactly 1/64 of the document. The next one switches representation.
    verify(9)
    editor.changeStyle(.numbered, at: 0)
    verify(10)
    editor.undo(nil)
    verify(9)
    editor.redo(nil)
    verify(10)
    editor.changeStyle(.numbered, at: 527)
    verify(10, projected: true)
    editor.undo(nil)
    verify(10)
    editor.undo(nil)
    verify(9)

    // Return inserts a numbered sibling and shifts both the later row and its text offset.
    editor.setSelectedRange(NSRange(location: editor.lines[2].start - 1, length: 0))
    editor.insertNewline(nil)
    verify(10, shift: 1)
    editor.undo(nil)
    verify(9)
    editor.redo(nil)
    verify(10, shift: 1)
    try editor.loadWorkspace(editor.workspaceRows())
    verify(10, shift: 1)

    let dense = (0..<64).map { WorkspaceRow(depth: 0, content: [.init(type: .style, style: .numbered),
                                                               .init(type: .text, text: "번호 \($0)")]) }
    try editor.loadWorkspace(dense)
    precondition(editor.lines.direct == nil && editor.lines.map(\.controls.number) == Array(1...64))
    print("드문 번호 목록의 하위 가지 건너뛰기와 9·10번 들여쓰기, 조밀한 목록 전환 통과")
}

@MainActor
private func checkProjectedBranches(_ source: [WorkspaceRow]) throws {
    var rows = source
    for i in 10...249 { rows[i].depth = 1 }
    for i in 251...274 { rows[i].depth = 1 }
    try editor.loadWorkspace(rows)
    let outline = editor.outline.rows
    editor.setSelectedRange(NSRange(location: editor.lines[9].start, length: 0))
    editor.collapseRow(nil)
    precondition(editor.visibleIndex(ofID: outline[249].id) == nil)
    precondition(editor.visibleIndex(ofID: outline[250].id) == 10)
    precondition(editor.lines[10].start == outline.start(10))
    editor.setSelectedRange(NSRange(location: editor.lines[10].start, length: 0))
    editor.focusInRow(nil)
    precondition(editor.lines.map(\.row) == Array(250...274))
    precondition(editor.visibleIndex(ofID: outline[9].id) == nil)
    let body = editor.string
    let caret = NSRange(location: editor.lines[16].start + 1, length: 0)
    editor.setSelectedRange(caret)
    editor.insertNewline(nil)
    precondition(editor.focusID == outline[250].id && editor.lines.count == 26)
    editor.undo(nil)
    precondition(editor.string.utf8.elementsEqual(body.utf8) && editor.selectedRange() == caret)
    editor.focusOutRow(nil)
    precondition(editor.visibleIndex(ofID: outline[250].id) == 10 && editor.lines[9].controls.collapsed)
}
