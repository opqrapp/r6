import Foundation

@MainActor
func checkBatchedBoundaries(_ a: WorkspaceStore, _ b: WorkspaceStore, _ c: WorkspaceStore, source: String,
                            edit: (WorkspaceStore, String, (inout [WorkspaceRow]) -> Void) throws -> Void,
                            converge: ([WorkspaceStore]) throws -> Void) throws {
    func row(_ text: String) -> WorkspaceRow {
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: text)])
    }

    // Matching text in a distant row does not prove that Return moved it.
    try edit(a, source) { $0 = [row("abc"), row("사이")] }
    try converge([a, b, c])
    try edit(a, source) {
        $0[0].content[0].text = "a"
        $0.append(row("bc"))
    }
    guard let payload = try a.pendingSync() else { throw SyncFailure.invalid }
    let unrelated = try b.syncRowBoundary(SyncOperation.decode(payload))
    precondition(unrelated == nil)
    try converge([a, b, c])

    for structuralFirst in [true, false] {
        let order = structuralFirst ? [a, b, c] : [b, a, c]
        // An unrelated edit can share the autosave with Return or Backspace.
        // Put it first so the boundary isn't the first change in document order.
        try edit(a, source) { $0 = [row("다른 행"), row("도입🌞다라")] }
        try converge(order)
        try edit(a, source) {
            $0[0].content[0].text = "다른 행!"
            $0[1].content[0].text = "도입🌞"
            $0.append(row("다라"))
        }
        try edit(b, source) { $0[1].content[0].text = "도입🌞다X라" }
        try edit(c, source) { $0[0].content[0].text = "?다른 행" }
        try converge(structuralFirst ? [c, a, b] : [c, b, a])
        let batchedSplit = try c.load(source).rows.map { $0.content.first?.text ?? "" }
        precondition(batchedSplit == ["?다른 행!", "도입🌞", "다X라"], "묶음 분할 \(structuralFirst) \(batchedSplit)")

        try edit(a, source) {
            $0[0].content[0].text = "?다른 행!!"
            $0[1].content[0].text = "도입🌞다X라"
            $0.removeLast()
        }
        try edit(b, source) { $0[2].content[0].text = "다XY라" }
        try converge(order)
        let batchedJoin = try c.load(source).rows.map { $0.content.first?.text ?? "" }
        precondition(batchedJoin == ["?다른 행!!", "도입🌞다XY라"], "묶음 합치기 \(structuralFirst) \(batchedJoin)")

        // Removing the same separator twice must not discard either writer's other changes.
        try edit(a, source) { $0 = [row("메모"), row("첫"), row("끝")] }
        try converge(order)
        for writer in [a, b] {
            try edit(writer, source) {
                $0[0].content[0].text = writer === a ? "메모!" : "?메모"
                $0[1].content[0].text = "첫끝"
                $0.removeLast()
            }
        }
        try converge(order)
        let sameJoin = try c.load(source).rows.map { $0.content.first?.text ?? "" }
        precondition(sameJoin == ["?메모!", "첫끝"], "동일 합치기 \(structuralFirst) \(sameJoin)")

        try edit(a, source) { $0 = [row("abcdef")] }
        try converge(order)
        try edit(a, source) {
            $0[0].content[0].text = "a"
            $0.append(row("앞bcdef"))
        }
        try edit(b, source) {
            $0[0].content[0].text = "abcd"
            $0.append(row("뒤ef"))
        }
        try converge(order)
        let both = try c.load(source).rows.map { $0.content.first?.text ?? "" }
        precondition(both == ["a", "앞bcd", "뒤ef"], "두 분할 \(structuralFirst) \(both)")

        try edit(a, source) { $0 = [row("ab"), row("c")] }
        try converge(order)
        try edit(a, source) {
            $0[0].content[0].text = "a"
            $0[1].content[0].text = "c!"
            $0.insert(row("b"), at: 1)
        }
        try edit(b, source) {
            $0[0].content[0].text = "abc"
            $0.removeLast()
        }
        try converge(order)
        let adjacent = try c.load(source).rows.map { $0.content.first?.text ?? "" }
        precondition(adjacent == ["a", "bc!"], "합친 행의 동시 수정 \(structuralFirst) \(adjacent)")

        // A split before a join moves the join into the new suffix. A queued
        // keystroke on either side of the cut must remain undoable in its row.
        for leading in [false, true] {
            let head = row("앞🌞다라")
            let tail = row("새 다라")
            try edit(a, source) { $0 = [head, row("끝")] }
            try converge(order)
            try edit(a, source) {
                $0[0].content[0].text = "앞🌞"
                $0.insert(tail, at: 1)
            }
            try edit(b, source) {
                $0[0].content[0].text = "앞🌞다라끝"
                $0.removeLast()
            }
            try edit(b, source) { $0[0].content[0].text = leading ? "앞X🌞다라끝" : "앞🌞다X라끝" }
            guard let incoming = try a.pendingSync(),
                  let split = try b.syncRowBoundary(SyncOperation.decode(incoming)),
                  let original = try b.syncTextPositions(in: source, row: head.id) else { throw SyncFailure.invalid }
            try converge(order)
            let actual = try c.load(source).rows.map { $0.content.first?.text ?? "" }
            let expected = leading ? ["앞X🌞", "새 다라끝"] : ["앞🌞", "새 다X라끝"]
            precondition(actual == expected, "분할과 합치기 \(structuralFirst) \(actual)")

            guard structuralFirst else { continue }
            let before = [head.id: original]
            var after: [String: SyncTextPositions] = [:]
            for id in split.ids { after[id] = try b.syncTextPositions(in: source, row: id) }
            try split.alignHead(before: before, after: &after)
            let column = (leading ? "앞X" : "앞🌞다X").utf16.count
            let cursor = split.destination(row: head.id, column: column, before: before, after: after)
            let target = leading ? head.id : tail.id
            let offset = (leading ? "앞X" : "새 다X").utf16.count
            precondition(cursor?.row == target && cursor?.column == offset)
            let undo = try split.undo(row: head.id, content: row("앞🌞다라끝").content, column: column - 1,
                                      before: before, after: after)
            precondition(undo?.row == target && undo?.column == offset - 1)
            precondition(undo?.content == row(leading ? "앞🌞" : "새 다라끝").content)
        }
    }
}
