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

    try checkRepeatedReplacements()
    try checkInlineFormattingMerge()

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

private func checkRepeatedReplacements() throws {
    let id = UUID().uuidString
    func row(_ text: String, spans: [CRDTSpan]? = nil) -> SyncRow {
        SyncRow(id: id, parent: nil, rank: "8", content: [.init(type: .text, text: text)], crdt: spans)
    }
    func keys(_ row: SyncRow) -> [String] {
        row.spans.flatMap { span in (0..<span.count).map(span.key) }
    }

    // Each save replaces the last scalar of the previous run with four new
    // scalars. Nesting another UUID there used to fail on the eleventh save.
    for suffix in ["", "!"] {
        var live = row(suffix)
        var last: CRDTSpan?
        var deleted = Set<String>()
        for index in 1...32 {
            let text = String(repeating: "한글 ", count: index) + (index.isMultiple(of: 2) ? "가" : "나")
            let before = keys(live)
            let head = before.dropLast(suffix.count)
            if let removed = head.last { deleted.insert(removed) }
            live = try row(text + suffix).edited(from: live, continuing: &last)
            let after = keys(live)
            let inserted = try row(text.dropLast() + "!" + text.suffix(1) + suffix).edited(from: live)
            precondition(keys(inserted).filter { after.contains($0) } == after)
            precondition(after.starts(with: head.dropLast()))
            precondition(after.suffix(suffix.count) == before.suffix(suffix.count))
            precondition(deleted.isDisjoint(with: after))
        }
    }

    // A reopened document may already have a deeply nested final run.
    let saved = CRDTSpan(prefix: String(repeating: "8", count: 489), start: 12, count: 4)
    let reopened = row("가나다라", spans: [saved])
    let updated = try row("가나다한글 나").edited(from: reopened)
    let restored = keys(updated)
    precondition(restored.starts(with: keys(reopened).dropLast()) && !restored.contains(saved.last))
    for text in ["가나다!한글 나", "가나다한!글 나"] {
        let inserted = try row(text).edited(from: updated)
        precondition(keys(inserted).filter { restored.contains($0) } == restored)
    }

    // Concurrent insertions must survive the wider replacement gap on either peer.
    var peerRun: CRDTSpan? = saved
    let peer = try row("가나다라?").edited(from: reopened, continuing: &peerRun)
    let forward = try CRDTMerge.body(base: reopened, local: updated, peer: peer)
    let reverse = try CRDTMerge.body(base: reopened, local: peer, peer: updated)
    precondition(forward == reverse)
    precondition(forward.content.first?.text == "가나다한글 나?")

    // A pure insertion cannot cross either surviving neighbor.
    do {
        _ = try row("가나다!라").edited(from: reopened)
        preconditionFailure("남아 있는 두 글자 사이의 순서 한계를 무시했습니다.")
    } catch SyncFailure.textPosition {}
}

private func checkInlineFormattingMerge() throws {
    let href = "https://example.org/가"
    let id = UUID().uuidString
    func text(_ value: String, _ marks: Int? = nil, _ url: String? = nil) -> WorkspacePart {
        WorkspacePart(type: .text, text: value, marks: marks, href: url)
    }
    func row(_ parts: [WorkspacePart]) -> SyncRow {
        SyncRow(id: id, parent: nil, rank: "8", content: parts)
    }
    func merge(_ base: SyncRow, _ a: SyncRow, _ b: SyncRow) throws -> SyncRow {
        let forward = try CRDTMerge.body(base: base, local: a, peer: b)
        let reverse = try CRDTMerge.body(base: base, local: b, peer: a)
        precondition(forward == reverse)
        return SyncRow(id: id, parent: nil, rank: "8", content: forward.content, crdt: forward.spans)
    }

    let base = row([text("가👩🏽‍💻다라")])
    let bold = try row([text("가👩🏽‍💻다", 1), text("라")]).edited(from: base)
    let link = try row([text("가"), text("👩🏽‍💻", 4, href), text("다라")]).edited(from: base)
    let both = try merge(base, bold, link)
    precondition(both.content == [text("가", 1), text("👩🏽‍💻", 5, href), text("다", 1), text("라")])
    precondition(both.spans == base.spans && bold.spans == base.spans && link.spans == base.spans)
    let column = "가👩🏽‍💻".utf16.count
    let anchor = SyncTextPositions(row: base).anchor(at: column)
    precondition(SyncTextPositions(row: both).offset(for: anchor) == column)
    let undoBold = try SyncTextPositions(row: bold).rebasedContent(base.content, onto: SyncTextPositions(row: both))
    precondition(undoBold == link.content)

    let edited = try row([text("가👩🏽‍💻!라")]).edited(from: base)
    let result = try merge(base, bold, edited)
    precondition(result.content == [text("가👩🏽‍💻", 1), text("!라")])
    let unlink = try row([text("가"), text("👩🏽‍💻", 4), text("다라")]).edited(from: link)
    let italic = try row([text("가"), text("👩🏽‍💻", 2, href), text("다라")]).edited(from: link)
    let changed = try merge(link, unlink, italic)
    precondition(changed.content == [text("가"), text("👩🏽‍💻", 2), text("다라")])
    let newer = try row([text("가"), text("👩🏽‍💻", 4, href + "/b"), text("다라")]).edited(from: link)
    let other = try row([text("가"), text("👩🏽‍💻", 4, href + "/a"), text("다라")]).edited(from: link)
    let conflict = try merge(link, newer, other)
    precondition(conflict == newer)

    // Concurrent explicit links and automatic-link suppression retain the same character IDs.
    let address = "www.example.org"
    let automatic = row([text(address)])
    let plain = try row([text(address, InlineStyle.noAutoLink)]).edited(from: automatic)
    let manual = try row([text(address, InlineStyle.bold, href)]).edited(from: automatic)
    let mergedLink = try merge(automatic, plain, manual)
    precondition(mergedLink.spans == automatic.spans)
    precondition(mergedLink.content == [text(address, InlineStyle.bold | InlineStyle.noAutoLink, href)])
    let undo = try SyncTextPositions(row: plain).rebasedContent(automatic.content, onto: SyncTextPositions(row: mergedLink))
    precondition(undo == manual.content)

    let attachment = WorkspacePart(type: .image, assetID: UUID().uuidString)
    let photo = row([text("앞"), attachment, text("뒤")])
    let a = try row([text("앞", 8), attachment, text("뒤")]).edited(from: photo)
    let b = try row([text("앞"), attachment, text("뒤", 1)]).edited(from: photo)
    let merged = try merge(photo, a, b)
    precondition(merged.content == [text("앞", 8), attachment, text("뒤", 1)])

    let head = row([text("가👩🏽‍💻", 1)])
    let tail = SyncRow(id: UUID().uuidString, parent: nil, rank: "c", content: [text("다", 1), text("라")])
    guard let split = SyncRowBoundary(previous: [bold], updated: [head, tail]),
          let rows = try split.normalized(), let joined = split.combine(rows[0], rows[1]),
          let concurrent = try split.divideForReplay(both) else { preconditionFailure("서식 행 분할 실패") }
    precondition(joined.content == bold.content && rows[0].content == head.content && rows[1].content == tail.content)
    precondition(concurrent[0].content == [text("가", 1), text("👩🏽‍💻", 5, href)])
    precondition(concurrent[1].content == tail.content)
    precondition(SyncRowBoundary(previous: [base], updated: [head, tail]) == nil)
    let typed = SyncRow(id: tail.id, parent: nil, rank: "c", content: [text("새", 2)] + tail.content)
    guard let saved = SyncRowBoundary.find(previous: [bold], updated: [head, typed]),
          let pieces = try saved.normalized() else { preconditionFailure("서식 행 분할과 동시 입력 실패") }
    precondition(pieces[1].content == typed.content)
}
