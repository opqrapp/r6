import Foundation

func checkPresenceTextPositions() throws {
    let id = UUID().uuidString
    func text(_ value: String) -> [WorkspacePart] { [.init(type: .text, text: value)] }
    func row(_ parts: [WorkspacePart]) -> SyncRow {
        SyncRow(id: id, parent: nil, rank: "8", content: parts)
    }
    let saved = SyncTextPositions(row: row(text("갑을")))
    let middle = PresenceTextPositions(saved: saved, live: text("갑한글을"))
    let left = saved.anchor(at: 1)
    let right = saved.anchor(at: 1, preferNext: true)
    for column in 1...3 {
        precondition(middle.anchor(at: column) == left)
        precondition(middle.anchor(at: column, preferNext: true) == right)
    }
    precondition(middle.offset(for: left) == 1 && middle.offset(for: right) == 3)
    let start = PresenceTextPositions(saved: saved, live: text("앞갑을"))
    precondition(start.anchor(at: 1) == saved.anchor(at: 0))
    precondition(start.offset(for: saved.anchor(at: 0)) == 1)
    let end = PresenceTextPositions(saved: saved, live: text("갑을뒤"))
    precondition(end.anchor(at: Int.max, preferNext: true) == saved.anchor(at: 2))
    precondition(end.offset(for: saved.anchor(at: 2)) == 2)
    let empty = PresenceTextPositions(saved: SyncTextPositions(row: row(text(""))), live: text("입력"))
    precondition(empty.anchor(at: 2).key == nil && empty.offset(for: empty.anchor(at: 2)) == 0)
    let replaced = PresenceTextPositions(saved: saved, live: text("완전 치환"))
    precondition(replaced.anchor(at: 4).key == nil && replaced.anchor(at: 1, preferNext: true).key == nil)
    let erased = PresenceTextPositions(saved: saved, live: text(""))
    precondition(erased.offset(for: right) == 0 && erased.anchor(at: 0).key == nil)

    // The sender publishes the real ID after commit. If presence arrives
    // first, it resolves to the gap until the receiver gets the content.
    let committed = try SyncTextPositions(row: row(text("갑한글을")).edited(from: saved.row))
    let typed = PresenceTextPositions(saved: committed, live: text("갑한글을")).anchor(at: 3)
    precondition(typed != left && typed != right)
    precondition(PresenceTextPositions(saved: saved, live: saved.row.content).offset(for: typed) == 1)
    let receiver = PresenceTextPositions(saved: committed, live: text("앞갑한글을"))
    precondition(receiver.offset(for: typed) == 4)
    precondition(receiver.anchor(at: 4) == typed)

    // Before a local autosave, every remote anchor should already be at the
    // position the real saved IDs will give it. Includes deleted neighbors.
    func compare(_ old: [WorkspacePart], _ live: [WorkspacePart]) throws {
        let before = SyncTextPositions(row: row(old))
        let draft = PresenceTextPositions(saved: before, live: live)
        let after = try SyncTextPositions(row: row(live).edited(from: before.row))
        let count = old.reduce(0) { $0 + ($1.type == .style ? 0 : $1.text?.utf16.count ?? 1) }
        for column in 0...count {
            for next in [true, false] {
                let anchor = before.anchor(at: column, preferNext: next)
                precondition(draft.offset(for: anchor) == after.offset(for: anchor))
            }
        }
    }
    try compare(text("ABC"), text("AxyC"))
    try compare(text("ABC"), text("A"))
    try compare(text("ABC"), text("xyz"))
    try compare(text("가나다라마바사"), text("앞가나+라바끝"))
    try compare(text("가👩🏽‍💻다"), text("가👩🏽‍💻다!"))
    let decomposed = PresenceTextPositions(saved: SyncTextPositions(row: row(text("가나"))), live: text("가나"))
    precondition(decomposed.offset(for: SyncTextPositions(row: row(text("가나"))).anchor(at: 2)) == 3)

    let image = WorkspacePart(type: .image, assetID: UUID().uuidString, width: 32)
    let heading = WorkspacePart(type: .style, style: .heading2)
    let prior = [heading, image] + text("😀앞")
    let next = [heading] + text("한") + [image] + text("😀끝")
    try compare(prior, next)
    let base = SyncTextPositions(row: row(prior))
    let mixed = PresenceTextPositions(saved: base, live: next)
    precondition(mixed.anchor(at: 4) == base.anchor(at: 1))
    precondition(mixed.anchor(at: 5) == mixed.anchor(at: 4))
    precondition(mixed.offset(for: base.anchor(at: 3)) == 6)
    try checkPresenceEditHints()
    print("저장 전후 원격 커서·선택 경계, 반복어 삽입·삭제, 한글·이모지·첨부 위치 검사 통과")
}

private func checkPresenceEditHints() throws {
    let id = UUID().uuidString
    func row(_ text: String) -> SyncRow {
        SyncRow(id: id, parent: nil, rank: "8", content: [.init(type: .text, text: text)])
    }
    func hint(_ start: Int, _ length: Int, _ before: Int, _ after: Int) throws -> CRDTEditHint {
        let range = NSRange(location: start, length: length)
        guard let result = CRDTEditHint(replacing: range, before: before, after: after) else {
            throw SyncFailure.invalid
        }
        return result
    }
    let first = try hint(2, 0, 5, 6)
    guard let typing = try first.followed(by: hint(3, 0, 6, 7)),
          let backspace = try hint(3, 1, 7, 6).followed(by: hint(2, 1, 6, 5)) else {
        throw SyncFailure.invalid
    }
    let nonAdjacent = try hint(5, 0, 6, 7)
    precondition(first.followed(by: nonAdjacent) == nil)
    precondition(first.followed(by: first) == nil)
    precondition(CRDTEditHint(replacing: NSRange(location: NSNotFound, length: 1), before: 3, after: 4) == nil)
    precondition(CRDTEditHint(replacing: NSRange(location: 1, length: Int.max), before: 3, after: 4) == nil)
    precondition(CRDTEditHint(replacing: NSRange(location: 1, length: 0), before: 3, after: 2) == nil)

    // The second user selected the original word. Typing another copy just
    // before it must move the selection onto the second copy, even mid-save.
    let saved = SyncTextPositions(row: row("머리단어끝"))
    let duplicate = row("머리단어단어끝")
    let start = saved.anchor(at: 2, preferNext: true)
    let end = saved.anchor(at: 4)
    let live = PresenceTextPositions(saved: saved, live: duplicate.content, hint: typing)
    precondition(live.offset(for: start) == 4 && live.offset(for: end) == 6)
    precondition(live.anchor(at: 4, preferNext: true) == start && live.anchor(at: 6) == end)
    let stored = try SyncTextPositions(row: duplicate.edited(from: saved.row, hint: typing))
    precondition(stored.offset(for: start) == 4 && stored.offset(for: end) == 6)
    let removing = PresenceTextPositions(saved: stored, live: saved.row.content, hint: backspace)
    precondition(removing.offset(for: start) == 2 && removing.offset(for: end) == 4)
    let restored = try saved.row.edited(from: stored.row, hint: backspace)
    precondition(restored.spans == saved.row.spans)

    // Replacing the first copy with two copies must keep the first matching
    // word inside the replacement as well as the untouched final word.
    let pair = SyncTextPositions(row: row("단어단어"))
    let triple = row("단어단어단어")
    let replace = try hint(0, 2, 4, 6)
    let partial = try SyncTextPositions(row: triple.edited(from: pair.row, hint: replace))
    precondition(partial.anchor(at: 2) == pair.anchor(at: 2))
    precondition(partial.anchor(at: 4, preferNext: true) == pair.anchor(at: 2, preferNext: true))
    let composing = try first.followed(by: hint(2, 1, 6, 7))
    precondition(composing == typing)

    let word = "👩🏽‍💻가"
    let units = word.utf16.count
    let emoji = SyncTextPositions(row: row(word))
    let twice = row(word + word)
    let paste = try hint(0, 0, units, units * 2)
    let pasted = try SyncTextPositions(row: twice.edited(from: emoji.row, hint: paste))
    precondition(pasted.offset(for: emoji.anchor(at: 0)) == units)
    let image = WorkspacePart(type: .image, assetID: UUID().uuidString)
    let heading = WorkspacePart(type: .style, style: .heading2)
    let inline = SyncRow(id: id, parent: nil, rank: "8", content: [heading, image])
    let copy = SyncRow(id: id, parent: nil, rank: "8", content: [heading, image, image])
    let inserted = try SyncTextPositions(row: copy.edited(from: inline, hint: hint(0, 0, 1, 2)))
    precondition(inserted.offset(for: SyncTextPositions(row: inline).anchor(at: 0)) == 1)

    // Untrusted ranges, stale content and genuine replacements must preserve
    // the matches that the normal diff found within the edited range.
    func ordinary(_ old: SyncRow, _ new: SyncRow, _ edit: CRDTEditHint) {
        let expected = CRDTEdit.retained(from: old.content, to: new.content)
        let actual = CRDTEdit.retained(from: old.content, to: new.content, hint: edit)
        precondition(expected.elementsEqual(actual) {
            $0.source == $1.source && $0.target == $1.target && $0.count == $1.count
        })
    }
    try ordinary(row("abc"), row("abcc"), hint(0, 0, 3, 4))
    try ordinary(row("abc"), row("aabc"), hint(0, 0, 4, 5))
    try ordinary(emoji.row, twice, hint(1, 0, units, units * 2))
    try ordinary(row("aXbYc"), row("a1b23c"), hint(0, 5, 5, 6))
    try ordinary(row("aXbYc"), row("a1b23c"), hint(1, 3, 5, 6))
}
