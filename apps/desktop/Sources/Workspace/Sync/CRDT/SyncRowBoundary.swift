import Foundation

/// Return and Backspace move the row boundary. Keep the original atoms, even
/// when a second writer edited the suffix before learning about the new row.
struct SyncRowBoundary {
    let split: Bool
    let whole: SyncRow
    let head: SyncRow
    let tail: SyncRow
    let cut: SyncTextAnchor
    private let insertedScalars: Int
    var rekeyedHead: String?

    var ids: [String] { [head.id, tail.id] }

    // An autosave can include independent typing in other rows. Only a single
    // added or removed row and a unique, exact counterpart identify a break.
    static func find(previous: [SyncRow], updated: [SyncRow]) -> Self? {
        guard abs(previous.count - updated.count) == 1 else { return nil }
        if max(previous.count, updated.count) <= 2 {
            return Self(previous: previous, updated: updated, includingTyping: true)
        }
        let split = previous.count < updated.count
        let parts = split ? updated : previous
        let joined = split ? previous : updated
        let originals = Dictionary(uniqueKeysWithValues: joined.map { ($0.id, $0) })
        let added = parts.lazy.filter { originals[$0.id] == nil }.prefix(2)
        guard added.count == 1, let tail = added.first else { return nil }
        var match: Self?
        for head in parts where head.id != tail.id {
            guard let whole = originals[head.id], head.sameLocation(as: whole) else { return nil }
            let candidate = split ? Self(previous: [whole], updated: [head, tail], includingTyping: true)
                                  : Self(previous: [head, tail], updated: [whole])
            if let candidate {
                guard match == nil else { return nil }
                match = candidate
            }
        }
        return match
    }

    // Undo needs the exact inverse. A saved split may also contain typing at
    // the new caret, but every original byte must still be accounted for.
    init?(previous: [SyncRow], updated: [SyncRow], includingTyping: Bool = false) {
        let split = previous.count == 1 && updated.count == 2
        guard split || (previous.count == 2 && updated.count == 1) else { return nil }
        let parts = split ? updated : previous
        guard let whole = (split ? previous : updated).first,
              let head = parts.first(where: { $0.id == whole.id }), head.sameLocation(as: whole),
              let tail = parts.first(where: { $0.id != whole.id }),
              tail.parent == head.id || (tail.parent == head.parent && head.rank < tail.rank),
              let first = head.simpleText, let second = tail.simpleText, let joined = whole.simpleText,
              joined.utf8.starts(with: first.utf8),
              head.lineStyle == whole.lineStyle else { return nil }
        let suffix = joined.utf8.dropFirst(first.utf8.count)
        guard !suffix.isEmpty, second.utf8.suffix(suffix.count).elementsEqual(suffix) else { return nil }
        if second.utf8.count == suffix.count {
            insertedScalars = 0
        } else {
            guard split, includingTyping else { return nil }
            insertedScalars = second.unicodeScalars.count - (joined.unicodeScalars.count - first.unicodeScalars.count)
            assert(insertedScalars > 0)
        }
        // Normalizing a split must never overwrite a formatting change
        // saved together with the line break.
        if whole.hasInlineFormatting || head.hasInlineFormatting || tail.hasInlineFormatting {
            guard let parts = Self.textParts(head, tail, skipping: insertedScalars),
                  parts.inlineRuns == whole.content.inlineRuns else { return nil }
        }
        self.split = split
        self.whole = whole
        self.head = head
        self.tail = tail
        // Two Returns at the same position leave an empty line in between.
        cut = first.isEmpty ? SyncTextAnchor(key: nil, preferNext: true)
                            : SyncTextPositions(row: whole).anchor(at: first.utf16.count)
    }

    func normalized() throws -> [SyncRow]? {
        if !split { return combine(head, tail).map { [$0] } }
        guard var rows = try divide(whole) else { return nil }
        if insertedScalars > 0 {
            let suffix = rows[1].spans
            guard suffix.count < CRDTSpan.maxRuns else { return nil }
            var fresh: CRDTSpan?
            guard let added = try? CRDTSpan.inserting(insertedScalars, after: rows[0].spans.last,
                                                      before: suffix.first?.first, continuing: &fresh) else { return nil }
            rows[1] = SyncRow(id: tail.id, parent: tail.parent, rank: tail.rank,
                              content: tail.content, crdt: [added] + suffix)
        }
        return rows
    }

    // Two independent edits can spell the same text. Only replay a boundary
    // when the writer transferred the original IDs to the corresponding row.
    static func recorded(previous: [SyncRow], updated: [SyncRow]) throws -> Self? {
        guard let value = find(previous: previous, updated: updated), try value.matches(updated) else { return nil }
        return value
    }

    private func matches(_ updated: [SyncRow]) throws -> Bool {
        if insertedScalars > 0 {
            guard let original = try divide(whole), original[0] == head,
                  let spans = tail.crdt, let added = spans.first,
                  added.count == insertedScalars, added.first > (cut.key ?? "") else { return false }
            return spans.dropFirst().elementsEqual(original[1].spans)
        }
        guard let expected = try normalized() else { return false }
        return expected.allSatisfy(updated.contains)
    }

    // Replaying my split over another writer's text must also replay the
    // characters I typed after Return, with their already allocated IDs.
    func divideForReplay(_ value: SyncRow) throws -> [SyncRow]? {
        guard var rows = try divide(value) else { return nil }
        if insertedScalars > 0 {
            guard let original = try divide(whole) else { return nil }
            let merged = try CRDTMerge.body(base: original[1], local: tail, peer: rows[1])
            rows[1] = SyncRow(id: tail.id, parent: tail.parent, rank: tail.rank,
                              content: merged.content, crdt: merged.spans)
        }
        return rows
    }

    func divide(_ value: SyncRow) throws -> [SyncRow]? {
        guard value.sameLocation(as: whole), value.lineStyle == whole.lineStyle,
              let text = value.simpleText else { return nil }
        let length = SyncTextPositions(row: value).index(for: cut)
        let suffix = text.unicodeScalars.count - length
        var body = CRDTBody(value.content)
        var first: [WorkspacePart] = []
        var second: [WorkspacePart] = []
        try body.take(length, retain: true, into: &first)
        try body.take(suffix, retain: true, into: &second)
        var keys = SpanCursor(value)
        var left: [CRDTSpan] = []
        var right: [CRDTSpan] = []
        try keys.take(length, into: &left)
        try keys.take(suffix, into: &right)
        return [head.withBody(first, spans: left), tail.withBody(second, spans: right)]
    }

    // Both rows can start with exactly the same IDs. Namespace the halves
    // before concatenating so even simultaneous inserts remain distinguishable.
    func combine(_ first: SyncRow, _ second: SyncRow) -> SyncRow? {
        guard first.sameLocation(as: head), second.sameLocation(as: tail),
              first.lineStyle == head.lineStyle, second.lineStyle == tail.lineStyle else { return nil }
        return Self.joined(first, second)
    }

    private static func textParts(_ first: SyncRow, _ second: SyncRow, skipping added: Int = 0) -> [WorkspacePart]? {
        var head = CRDTBody(first.content)
        var tail = CRDTBody(second.content)
        var result: [WorkspacePart] = []
        let count = CRDTBody.count(second.content)
        guard added <= count else { return nil }
        do {
            try head.take(CRDTBody.count(first.content), retain: true, into: &result)
            try tail.take(added, retain: false, into: &result)
            try tail.take(count - added, retain: true, into: &result)
            return result
        } catch { return nil }
    }

    private static func joined(_ first: SyncRow, _ second: SyncRow) -> SyncRow? {
        guard first.simpleText != nil, second.simpleText != nil, let parts = textParts(first, second) else { return nil }
        var spans: [CRDTSpan] = []
        for (prefix, row) in [("4", first), ("c", second)] {
            for run in row.spans {
                guard run.prefix.utf8.count < CRDTSpan.maxPrefix, spans.count < CRDTSpan.maxRuns else {
                    return nil
                }
                spans.append(CRDTSpan(prefix: prefix + run.prefix, start: run.start, count: run.count))
            }
        }
        return first.withBody(parts, spans: spans)
    }

    func namespace(_ id: String) -> String { id == head.id ? "4" : "c" }

    // ab | c → a | b | c → a | bc, or ab | c → abc → a | bc.
    // The new suffix owns the join. Splitting the already joined row also
    // moves the cut into the first half's key space.
    func crossing(_ local: Self) throws -> (division: Self, join: Self, left: SyncRow)? {
        guard split != local.split, head.id == local.head.id else { return nil }
        let division = split ? self : local
        let join = split ? local : self
        guard division.whole == join.head,
              let right = Self.joined(division.tail, join.tail),
              let nextJoin = Self(previous: [division.tail, join.tail], updated: [right]),
              let nextSplit = Self(previous: [join.whole], updated: [division.head, right], includingTyping: true),
              let left = try nextSplit.divide(join.whole)?.first else { return nil }
        return (nextSplit, nextJoin, left)
    }

    // A crossing changes the join prefix of the left piece, but never its
    // text. Use its pre-replay IDs for the single cursor and undo translation.
    func alignHead(before: [String: SyncTextPositions], after: inout [String: SyncTextPositions]) throws {
        guard let id = rekeyedHead, let old = before[id], let current = after[id] else { return }
        let left = try split ? divide(old.row)?.first : old.row
        guard let left, let text = left.simpleText, let live = current.row.simpleText,
              text.utf8.elementsEqual(live.utf8) else { return }
        after[id] = SyncTextPositions(row: left)
    }

    private init(dividing source: SyncRow, into first: SyncRow, and second: SyncRow, at anchor: SyncTextAnchor) {
        split = true
        whole = source
        head = first
        tail = second
        cut = anchor
        insertedScalars = 0
    }

    // Two independent Returns create two line breaks. The suffix with the
    // earlier cut precedes the other, regardless of the random sibling ranks.
    func dividingBoth(with local: Self, nextRank: () throws -> String?) throws
        -> (before: [SyncRow], after: [SyncRow], next: Self)? {
        guard split, local.split, head.id == local.head.id, tail.id != local.tail.id,
              tail.parent == local.tail.parent, let remote = try divide(local.whole) else { return nil }
        let localFirst = (local.cut.key ?? "", local.tail.id) < (cut.key ?? "", tail.id)
        let earlier = localFirst ? local : self
        let later = localFirst ? remote : [local.head, local.tail]
        guard let pieces = try localFirst ? earlier.divideForReplay(later[0]) : earlier.divide(later[0]) else {
            return nil
        }
        // Keep the published row's rank intact. Another offline writer can
        // then recognize the resulting operation as an ordinary second split.
        var rank = local.tail.rank
        if localFirst && rank >= tail.rank {
            let lower = tail.parent == head.id ? nil : head.rank
            guard let key = RowRank.keys(between: lower, and: tail.rank, count: 1)?.first else { return nil }
            rank = key
        } else if !localFirst && rank <= tail.rank {
            guard let key = try RowRank.keys(between: tail.rank, and: nextRank(), count: 1)?.first else { return nil }
            rank = key
        }
        let middle = localFirst ? pieces[1].withRank(rank) : pieces[1]
        let last = localFirst ? later[1] : later[1].withRank(rank)
        // The next offline edit on this replica still names a two-line state.
        let next = Self(dividing: localFirst ? local.tail : local.head, into: localFirst ? middle : pieces[0],
                        and: localFirst ? last : middle, at: cut)
        return (remote, [pieces[0], middle, last], next)
    }
}

private extension SyncRow {
    var lineStyle: WorkspacePart? { content.first?.type == .style ? content.first : nil }

    var simpleText: String? {
        let parts = content.dropFirst(lineStyle == nil ? 0 : 1)
        guard !parts.isEmpty else { return nil }
        var result = ""
        for part in parts {
            guard let text = part.text,
                  part == WorkspacePart(type: .text, text: text, marks: part.marks, href: part.href) else { return nil }
            result += text
        }
        return result
    }

    func sameLocation(as other: SyncRow) -> Bool {
        id == other.id && parent == other.parent && rank == other.rank
    }

    func withRank(_ value: String) -> SyncRow {
        SyncRow(id: id, parent: parent, rank: value, content: content, crdt: crdt)
    }

    func withBody(_ body: [WorkspacePart], spans: [CRDTSpan]) -> SyncRow {
        var parts = body.isEmpty ? [WorkspacePart(type: .text, text: "")] : body
        if let lineStyle { parts.insert(lineStyle, at: 0) }
        return SyncRow(id: id, parent: parent, rank: rank, content: parts, crdt: spans)
    }
}
