import Foundation

@MainActor
func checkCRDTStores() throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let a = try WorkspaceStore(url: root.appending(component: "하나"), create: true)
    let b = try WorkspaceStore(url: root.appending(component: "둘"), create: true)
    let c = try WorkspaceStore(url: root.appending(component: "셋"), create: true)
    func row(_ text: String, depth: Int = 0) -> WorkspaceRow {
        WorkspaceRow(depth: depth, content: [.init(type: .text, text: text)])
    }

    let source = try a.create(.document, name: "공동 편집", parent: nil, rows: [row("가나다"), row("끝")]).id
    let target = try a.create(.document, name: "가지 이동", parent: nil).id
    for (i, store) in [a, b, c].enumerated() {
        let account = WorkspaceAccount(userID: String(i), organizationID: "조직", localOnly: false)
        try store.enableSync(server: AppChannel.dev.server, workspace: a.id, publish: i == 0, account: account)
    }

    func edit(_ store: WorkspaceStore, _ id: String, change: (inout [WorkspaceRow]) -> Void) throws {
        let snapshot = try store.load(id)
        var rows = snapshot.rows
        change(&rows)
        _ = try store.save(id, revision: snapshot.revision, rows: rows)
    }

    // Feed each writer's current queue head to all other replicas, just as
    // the ordered log does. Exercises subsequent edits after a stale base.
    func converge(_ order: [WorkspaceStore]) throws {
        for _ in 0..<30 {
            var empty = true
            for sender in order {
                guard let payload = try sender.pendingSync() else { continue }
                empty = false
                let event = try SyncEvent(seq: sender.syncCursor() + 1, payload: payload, digest: SyncEvent.hash(payload))
                for store in order { try store.receiveSync(event, files: [:]) }
            }
            if empty { break }
        }
        for store in order {
            guard try store.pendingSync() == nil, try store.syncCursor() == a.syncCursor(),
                  try store.db.one("SELECT count(*) FROM sync_previous", [], { try $0.number(0) }) == 0 else {
                throw SyncFailure.invalid
            }
            for id in [source, target] {
                let rows = try a.load(id).rows
                let other = try store.load(id)
                precondition(other.rows == rows)
                for row in rows {
                    let before = try a.syncTextPositions(in: id, row: row.id)?.row
                    let merged = try store.syncTextPositions(in: id, row: row.id)?.row
                    precondition(before == merged && merged != nil)
                }
            }
        }
    }
    try converge([a, b, c])

    try edit(a, source) { $0[0].content[0].text = "가A나다" }
    try edit(a, source) { $0[0].content[0].text = "가AA나다" }
    try edit(b, source) {
        $0[0].content = [.init(type: .style, style: .heading2), .init(type: .text, text: "가B나다")]
    }
    try edit(c, source) { $0[0].content[0].text = "가다" }
    try c.update(source, name: "공동 회의록", parent: nil)
    let reopened = try WorkspaceStore(url: a.url, create: false)
    try converge([c, reopened, b])
    let combined = try a.load(source).rows[0]
    precondition(combined.content.first?.style == .heading2)
    precondition(["가AAB다", "가BAA다"].contains(combined.content.last?.text ?? ""))
    let renamed = try b.entries().first { $0.id == source }
    precondition(renamed?.name == "공동 회의록")

    // A simultaneous edit follows the row into another document, including
    // a later offline change in that destination.
    try a.transfer(row: combined.id, from: source, revision: a.load(source).revision,
                   to: target, targetRevision: a.load(target).revision, copy: false)
    try edit(a, target) { $0[0].content[0].text = "도착" }
    try edit(b, source) { $0[0].content[1].text = "이동 중 편집" }
    let incoming = try SyncOperation.decode(b.pendingSync()!)
    let affected = try a.affectedSyncEntries(incoming)
    precondition(affected == [source, target])
    try converge([b, a, c])
    let moved = try c.load(target).rows
    precondition(moved.first?.content.first?.text == "도착")
    precondition(moved.last?.id == combined.id && moved.last?.content.last?.text == "이동 중 편집")

    // Reverse the delivery order: the editor must now rebase its pending
    // change to an ID whose owner is a different document on the server.
    try b.transfer(row: combined.id, from: target, revision: b.load(target).revision,
                   to: source, targetRevision: b.load(source).revision, copy: false)
    try edit(c, target) { $0[1].content[1].text = "따라간 편집" }
    try converge([b, c, a])
    let returned = try a.load(source).rows
    precondition(returned.last?.id == combined.id && returned.last?.content.last?.text == "따라간 편집")

    // Two otherwise legal moves can form a cycle. Keep both rows reachable.
    try edit(a, source) { $0[1].depth = 1 }
    try edit(b, source) { $0.reverse(); $0[1].depth = 1 }
    try converge([a, b, c])
    let cycle = try c.load(source).rows
    precondition(cycle.map(\.depth) == [0, 1] && Set(cycle.map(\.id)) == Set(returned.map(\.id)))

    let initial = [row("부모"), row("유지")]
    try edit(a, source) { $0 = initial }
    try converge([a, b, c])
    let child = row("새 자식", depth: 1)
    try edit(a, source) { $0.removeFirst() }
    try edit(c, source) { $0.insert(child, at: 1) }
    try converge([c, b, a])
    let promoted = try b.load(source).rows
    precondition(promoted.count == 2 && promoted.contains { $0.id == child.id && $0.depth == 0 })

    // A concurrent edit survives deletion. Once observed, it can be removed.
    try edit(a, source) { $0.removeFirst() }
    try edit(c, source) { $0[0].content[0].text = "수정 보존" }
    try converge([a, c, b])
    let kept = try a.load(source).rows
    precondition(kept.count == 2 && kept[0].content[0].text == "수정 보존")
    try edit(a, source) { $0.removeFirst() }
    try edit(b, source) { $0.removeLast() }
    try converge([b, a, c])
    let blank = try b.load(source).rows
    precondition(blank.count == 1 && blank[0].content == row("").content)
    // A legacy peer sent only a replacement body. A second modern author
    // edits that legacy result before the offline queue gets a single receipt.
    try edit(a, source) { $0[0].content[0].text = "ab" }
    try converge([a, b, c])
    try edit(a, source) { $0[0].content[0].text = "abX" }
    try edit(a, source) { $0[0].content[0].text = "abXY" }
    guard let current = try c.syncTextPositions(in: source, row: blank[0].id)?.row,
          let version = try c.syncVersion(source), let name = renamed?.name else { throw SyncFailure.invalid }
    let oldRow = SyncRow(id: current.id, parent: nil, rank: current.rank, content: row("앞ab").content)
    let legacy = SyncChange(id: source, base: version, kind: "document", parent: nil,
                            name: name, asset: nil, rows: [oldRow], removed: [])
    let raw = try c.outgoing([legacy], workspace: a.id, seed: false).encoded()
    let event = try SyncEvent(seq: c.syncCursor() + 1, payload: raw, digest: SyncEvent.hash(raw))
    for store in [a, b, c] { try store.receiveSync(event, files: [:]) }
    try edit(c, source) { $0[0].content[0].text = "앞a!b" }
    try converge([c, a, b])
    let upgraded = try a.load(source).rows
    precondition(upgraded[0].content[0].text == "앞a!bXY")
    try checkBatchedBoundaries(a, b, c, source: source, edit: edit, converge: converge)

    // Return moves the suffix into another row and Backspace merges it back.
    // Try both arrival orders, including multiple queued edits on either half.
    func positions(_ ids: [String]) throws -> [String: SyncTextPositions] {
        var values: [String: SyncTextPositions] = [:]
        for id in ids { values[id] = try b.syncTextPositions(in: source, row: id) }
        return values
    }
    for structuralFirst in [true, false] {
        let head = row("A😀BC")
        let tail = row("BC")
        let order = structuralFirst ? [a, b, c] : [b, a, c]
        try edit(a, source) { $0 = [head] }
        try converge(order)
        try edit(a, source) {
            $0[0].content[0].text = "A😀"
            $0.append(tail)
        }
        try edit(b, source) { $0[0].content[0].text = "A😀B한C" }
        try edit(b, source) { $0[0].content[0].text = "A😀B한글C" }
        guard let split = try b.syncRowBoundary(SyncOperation.decode(a.pendingSync()!)), split.split else {
            throw SyncFailure.invalid
        }
        let whole = try positions(split.ids)
        try converge(order)
        let pieces = try positions(split.ids)
        precondition(pieces[head.id]?.row.content == row("A😀").content)
        precondition(pieces[tail.id]?.row.content == row("B한글C").content)
        let caret = split.destination(row: head.id, column: 6, before: whole, after: pieces)
        precondition(caret?.row == tail.id && caret?.column == 3)
        let left = split.destination(row: head.id, column: 3, before: whole, after: pieces)
        let right = split.destination(row: head.id, column: 3, before: whole, after: pieces, preferNext: true)
        precondition(left?.row == head.id && left?.column == 3 && right?.row == tail.id && right?.column == 0)
        let undo = try split.undo(row: head.id, content: row("A😀B한C").content, column: 5,
                                  before: whole, after: pieces)
        precondition(undo?.row == tail.id && undo?.content == row("B한C").content && undo?.column == 2)

        try edit(a, source) {
            $0[0].content[0].text = "A😀B한글C"
            $0.removeLast()
        }
        try edit(b, source) { $0[1].content[0].text = "B글C" }
        try edit(b, source) { $0[0].content[0].text = "+A😀" }
        try edit(b, source) { $0[1].content[0].text = "B글C!" }
        guard let joined = try b.syncRowBoundary(SyncOperation.decode(a.pendingSync()!)), !joined.split else {
            throw SyncFailure.invalid
        }
        let separate = try positions(joined.ids)
        try converge(order)
        let combined = try positions(joined.ids)
        precondition(combined.count == 1 && combined[head.id]?.row.content == row("+A😀B글C!").content)
        let moved = joined.destination(row: tail.id, column: 2, before: separate, after: combined)
        precondition(moved?.row == head.id && moved?.column == 6)
        let restored = try joined.undo(row: tail.id, content: row("B글C").content, column: 3,
                                       before: separate, after: combined)
        precondition(restored?.row == head.id && restored?.content == row("+A😀B글C").content && restored?.column == 7)

        // Two Returns must distribute the text only once. Subsequent typing in
        // a local suffix should follow that atom past the other writer's break.
        try edit(a, source) { $0 = [row("abcdef")] }
        try converge(order)
        let early = row("bcdef")
        let late = row("ef")
        try edit(a, source) {
            $0[0].content[0].text = "a"
            $0.append(early)
        }
        try edit(b, source) {
            $0[0].content[0].text = "abcd"
            $0.append(late)
        }
        try edit(a, source) { $0[1].content[0].text = "bcdef!" }
        try edit(b, source) { $0[0].content[0].text = "ab+cd" }
        try converge(order)
        let splitBoth = try c.load(source).rows
        let visible = splitBoth.map { $0.content[0].text ?? "" }
        precondition(visible == ["a", "b+cd", "ef!"], "분할 순서 \(structuralFirst) \(visible)")
        precondition(splitBoth[1].id == early.id && splitBoth[2].id == late.id)

        try edit(a, source) { $0 = [row("abcd")] }
        try converge(order)
        for writer in [a, b] {
            try edit(writer, source) {
                $0[0].content[0].text = "ab"
                $0.append(row("cd"))
            }
        }
        try edit(a, source) { $0[1].content[0].text = "cdA" }
        try edit(b, source) { $0[1].content[0].text = "cdB" }
        try converge(order)
        let same = try c.load(source).rows.map { $0.content[0].text ?? "" }
        precondition(same == ["ab", "", "cdAB"] || same == ["ab", "", "cdBA"])

        try edit(a, source) { $0 = [row("ab"), row("cd")] }
        try converge(order)
        for writer in [a, b] {
            try edit(writer, source) {
                $0[0].content[0].text = "abcd"
                $0.removeLast()
            }
        }
        try edit(a, source) { $0[0].content[0].text = "abcd!" }
        try edit(b, source) { $0[0].content[0].text = "+abcd" }
        try converge(order)
        let joinedBoth = try c.load(source).rows
        precondition(joinedBoth.count == 1 && joinedBoth[0].content == row("+abcd!").content)
    }
    print("세 계정의 오프라인 입력·서식·제목, 문서 이동과 순환·고아·삭제 복구, 행 분할·합치기·커서·실행 취소 통과")
}
