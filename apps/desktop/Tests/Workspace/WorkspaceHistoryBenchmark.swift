import AppKit

private let historyText = String(repeating: "다음 회의 준비", count: 5)

@MainActor
private func historySource(_ count: Int) throws -> Outline {
    try Outline(preorder: (1...count).map { Row(id: UInt64($0), depth: 0, text: historyText) })
}

@MainActor
func benchmarkRetainedHistory() throws {
    var versions = [try historySource(10_000)]
    for _ in 0..<100 {
        let next = try versions.last!.editing(.split, 0...0, historyText + "\n")!
        versions.append(next.0)
    }
    precondition(versions.enumerated().allSatisfy { $0.element.rows.count == 10_000 + $0.offset })
    print("보존한 버전", versions.count)
}

@MainActor
func benchmarkHistory() throws {
    func report(_ label: String, _ samples: [Double]) {
        let times = samples.sorted()
        print(String(format: "%@ %d회 중앙값 %.4f ms p95 %.4f ms", label, times.count,
                     times[(times.count - 1) / 2], times[times.count * 95 / 100 - 1]))
    }
    for size in [10_000, 100_000] {
        let source = try historySource(size)
        let text = historyText + "\n"
        var splits: [Double] = [], joins: [Double] = []
        for i in 0..<60 {
            let index = [0, size / 2, size - 1][i % 3]
            let start = CACurrentMediaTime()
            let (split, id) = try source.editing(.split, index...index, text)!
            let middle = CACurrentMediaTime()
            let after = index + 1
            let (joined, _) = try split.editing(.backspace, after...after)!
            let end = CACurrentMediaTime()
            precondition(split.rows[after].id == id && joined.rows.count == size)
            precondition(joined.rows[index].id == source.rows[index].id && joined.rows[index].text == historyText)
            splits.append((middle - start) * 1000)
            joins.append((end - middle) * 1000)
        }
        report("\(size)행 코어 분할", splits)
        report("\(size)행 코어 병합", joins)
    }

    // A tiny row and a large subtree swap places. Neither changes depth.
    let source = try Outline(preorder: (1...10_000).map {
        Row(id: UInt64($0), depth: $0 <= 2 ? 0 : 1, text: historyText)
    })
    var moves: [Double] = []
    for i in 0..<60 {
        let down = i.isMultiple(of: 2)
        let index = down ? 0 : 1
        let start = CACurrentMediaTime()
        let (moved, id) = try source.editing(down ? .down : .up, index...index)!
        moves.append((CACurrentMediaTime() - start) * 1000)
        precondition(id == source.rows[index].id && moved.rows[0].id == 2 && moved.rows[9_999].id == 1)
    }
    report("1만 행 코어 가지 교환", moves)

    for numbered in [false, true] {
        let label = numbered ? "1만 행 번호 포함" : "1만 행"
        let (inserts, undos, redos) = try editorHistory(numbered: numbered)
        report("\(label) 편집기 분할", inserts)
        report("\(label) 실행 취소", undos)
        report("\(label) 다시 실행", redos)
    }
}

@MainActor
private func editorHistory(numbered: Bool) throws -> ([Double], [Double], [Double]) {
    let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 540),
                        styleMask: .titled, backing: .buffered, defer: false)
    let editor = OutlineEditor(frame: host.contentView!.bounds)
    editor.allowsMotion = false
    editor.workspaceID = UUID().uuidString
    host.contentView = editor.makeScrollView()
    host.makeFirstResponder(editor)
    let rows = (0..<10_000).map { i in
        var parts = [WorkspacePart(type: .text, text: historyText)]
        if numbered && i == 2_200 { parts.insert(.init(type: .style, style: .numbered), at: 0) }
        return WorkspaceRow(depth: 0, content: parts)
    }
    try editor.loadWorkspace(rows)
    let undo = host.undoManager!
    undo.groupsByEvent = false
    var inserts: [Double] = [], undos: [Double] = [], redos: [Double] = []
    func measure(_ action: () -> Void) -> Double {
        autoreleasepool {
            let start = CACurrentMediaTime()
            action()
            let time = (CACurrentMediaTime() - start) * 1000
            CATransaction.flush()
            return time
        }
    }
    for i in 0..<60 {
        let index = [0, 5_000, 9_999][i % 3]
        let offset = editor.lines[index].start + editor.outline.rows[index].text.utf16.count
        editor.setSelectedRange(NSRange(location: offset, length: 0))
        inserts.append(measure { editor.insertNewline(nil) })
    }
    let expanded = try editor.workspaceRows()
    precondition(expanded.count == rows.count + 60)
    for _ in 0..<60 { undos.append(measure { editor.undo(nil) }) }
    let restored = try editor.workspaceRows()
    precondition(restored == rows && !undo.canUndo)
    for _ in 0..<60 { redos.append(measure { editor.redo(nil) }) }
    let replayed = try editor.workspaceRows()
    precondition(replayed == expanded && !undo.canRedo)
    return (inserts, undos, redos)
}
