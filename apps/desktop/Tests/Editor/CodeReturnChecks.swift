import AppKit

@MainActor
func checkCodeReturnAcrossRows() throws {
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
