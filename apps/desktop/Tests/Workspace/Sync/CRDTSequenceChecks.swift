import Foundation

func checkCRDTSequence() throws {
    let id = UUID().uuidString
    func row(_ text: String) -> SyncRow {
        SyncRow(id: id, parent: nil, rank: "8", content: [.init(type: .text, text: text)])
    }
    func merge(_ base: SyncRow, _ lhs: SyncRow, _ rhs: SyncRow) throws -> SyncRow {
        let result = try CRDTMerge.body(base: base, local: lhs, peer: rhs)
        return SyncRow(id: id, parent: nil, rank: "8", content: result.content, crdt: result.spans)
    }
    let base = row("가나다라")
    let a = try row("가A나다라!").edited(from: base)
    let b = try row("가B나다라").edited(from: base)
    let c = try row("가라").edited(from: base)
    let ab = try merge(base, a, b)
    let ba = try merge(base, b, a)
    let aa = try merge(base, a, a)
    let abc = try merge(base, ab, c)
    let cab = try merge(base, c, ba)
    let bca = try merge(base, b, merge(base, c, a))
    precondition(ab == ba && aa == a && abc == cab && abc == bca)
    precondition(["가AB라!", "가BA라!"].contains(abc.content[0].text ?? ""))

    // Replacing a range leaves a peer's insertion after that range intact.
    let replaced = try row("가끝").edited(from: base)
    let append = try row("가나다라?").edited(from: base)
    let combined = try merge(base, append, replaced)
    precondition(combined.content == row("가끝?").content)

    let jamo = try row("가나다라").edited(from: base)
    let retained = try merge(base, jamo, append)
    precondition(retained.content.first?.text?.utf8.elementsEqual("가나다라?".utf8) == true)
    let emoji = row("가👩🏽‍💻다")
    let prepend = try row("한글가👩🏽‍💻다").edited(from: emoji)
    let insertion = try row("가👩🏽‍💻中다").edited(from: emoji)
    let final = try merge(emoji, prepend, insertion)
    let before = SyncTextPositions(row: insertion)
    let after = SyncTextPositions(row: final)
    let end = "가👩🏽‍💻中".utf16.count
    precondition(after.offset(for: before.anchor(at: end)) == end + 2)
    let undone = try before.rebasedContent(emoji.content, onto: after)
    precondition(undone == prepend.content)

    // The writer may extend its own most recent run but never reuse a
    // deleted character's identity after Backspace and a new insertion.
    var last: CRDTSpan?
    let one = try row("가1나다라").edited(from: base, continuing: &last)
    let two = try row("가12나다라").edited(from: one, continuing: &last)
    let erased = try row("가1나다라").edited(from: two, continuing: &last)
    let retyped = try row("가13나다라").edited(from: erased, continuing: &last)
    precondition(two.spans.count == 3 && two.spans[1].count == 2)
    precondition(two.spans[1].last != retyped.spans[2].first)

    // Repeated inserts at one position alternate writers. Their runs cannot
    // coalesce, yet a gap must not exhaust the fractional precision budget.
    var authors = [CRDTSpan?](repeating: nil, count: 2)
    let left = CRDTSpan(prefix: "8", start: 0, count: 1)
    var right = CRDTSpan(prefix: "8", start: 1, count: 1)
    for i in 0..<3_000 {
        let added = try CRDTSpan.inserting(1, after: left, before: right.first, continuing: &authors[i % 2])
        precondition(left.last < added.first && added.last < right.first && added.prefix.count < 64)
        right = added
    }

    let text = String(repeating: "한", count: 4_096)
    let long = row("a" + text + text + "z")
    let sides = try row("A" + text + text + "Z").edited(from: long)
    let inside = try row("a" + text + "!" + text + "z").edited(from: long)
    let sparse = try merge(long, sides, inside)
    precondition(sparse.content[0].text == "A" + text + "!" + text + "Z")

    let invalid = [
        [CRDTSpan(prefix: "8", start: 0, count: 5)],
        [CRDTSpan(prefix: "g", start: 0, count: 4)],
        [CRDTSpan(prefix: "8", start: -1, count: 4)],
        [CRDTSpan(prefix: "8", start: Int.max, count: 4)],
        [CRDTSpan(prefix: "8", start: 1, count: 2), CRDTSpan(prefix: "8", start: 2, count: 2)],
        [CRDTSpan(prefix: "8", start: 0, count: Int.max)]
    ]
    for spans in invalid {
        let bad = SyncRow(id: id, parent: nil, rank: "8", content: base.content, crdt: spans)
        let data = try JSONEncoder().encode(bad)
        precondition((try? JSONDecoder().decode(SyncRow.self, from: data)) == nil)
    }
    print("문자 CRDT 순서 독립성, 관측 삭제, 한글·이모지, 커서와 실행 취소, 잘못된 ID 차단 통과")
}
