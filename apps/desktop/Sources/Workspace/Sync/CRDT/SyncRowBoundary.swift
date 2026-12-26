import Foundation

/// Return and Backspace move the row boundary. Keep the original atoms, even
/// when a second writer edited the suffix before learning about the new row.
struct SyncRowBoundary {
    let split: Bool
    let whole: SyncRow
    let head: SyncRow
    let tail: SyncRow
    let cut: SyncTextAnchor

    var ids: [String] { [head.id, tail.id] }

    // Only an exact split or its inverse qualifies. A paste over a selection
    // or an unrelated deletion must still use the ordinary row merge.
    init?(previous: [SyncRow], updated: [SyncRow]) {
        let split = previous.count == 1 && updated.count == 2
        guard split || (previous.count == 2 && updated.count == 1) else { return nil }
        let parts = split ? updated : previous
        guard let whole = (split ? previous : updated).first,
              let head = parts.first(where: { $0.id == whole.id }), head.sameLocation(as: whole),
              let tail = parts.first(where: { $0.id != whole.id }),
              tail.parent == head.id || (tail.parent == head.parent && head.rank < tail.rank),
              let first = head.simpleText, let second = tail.simpleText, let joined = whole.simpleText,
              !second.isEmpty, joined.utf8.starts(with: first.utf8),
              joined.utf8.dropFirst(first.utf8.count).elementsEqual(second.utf8),
              head.lineStyle == whole.lineStyle else { return nil }
        self.split = split
        self.whole = whole
        self.head = head
        self.tail = tail
        // Two Returns at the same position leave an empty line in between.
        cut = first.isEmpty ? SyncTextAnchor(key: nil, preferNext: true)
                            : SyncTextPositions(row: whole).anchor(at: first.utf16.count)
    }

    func normalized() throws -> [SyncRow]? {
        if split { return try divide(whole) }
        return combine(head, tail).map { [$0] }
    }

    // Receiving a pair of ordinary edits that happens to spell the same text
    // does not constitute a split. Check the writer's IDs against the old row.
    func matches(_ updated: [SyncRow]) throws -> Bool {
        guard let expected = try normalized() else { return false }
        return expected.allSatisfy(updated.contains)
    }

    func divide(_ value: SyncRow) throws -> [SyncRow]? {
        guard value.sameLocation(as: whole), value.lineStyle == whole.lineStyle,
              let text = value.simpleText else { return nil }
        let length = SyncTextPositions(row: value).index(for: cut)
        let scalars = text.unicodeScalars
        let boundary = scalars.index(scalars.startIndex, offsetBy: length)
        var keys = SpanCursor(value)
        var left: [CRDTSpan] = []
        var right: [CRDTSpan] = []
        try keys.take(length, into: &left)
        try keys.take(scalars.count - length, into: &right)
        return [head.withText(String(scalars[..<boundary]), spans: left),
                tail.withText(String(scalars[boundary...]), spans: right)]
    }

    // Both rows can start with exactly the same IDs. Namespace the halves
    // before concatenating so even simultaneous inserts remain distinguishable.
    func combine(_ first: SyncRow, _ second: SyncRow) -> SyncRow? {
        guard first.sameLocation(as: head), second.sameLocation(as: tail),
              first.lineStyle == head.lineStyle, second.lineStyle == tail.lineStyle,
              let a = first.simpleText, let b = second.simpleText else { return nil }
        var spans: [CRDTSpan] = []
        for row in [first, second] {
            let prefix = namespace(row.id)
            for run in row.spans {
                guard run.prefix.utf8.count < CRDTSpan.maxPrefix, spans.count < CRDTSpan.maxRuns else {
                    return nil
                }
                spans.append(CRDTSpan(prefix: prefix + run.prefix, start: run.start, count: run.count))
            }
        }
        return whole.withText(a + b, spans: spans)
    }

    func namespace(_ id: String) -> String { id == head.id ? "4" : "c" }

    private init(dividing source: SyncRow, into first: SyncRow, and second: SyncRow, at anchor: SyncTextAnchor) {
        split = true
        whole = source
        head = first
        tail = second
        cut = anchor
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
        guard let pieces = try earlier.divide(later[0]) else { return nil }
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
        guard content.count == (lineStyle == nil ? 1 : 2), let last = content.last,
              let text = last.text, last == WorkspacePart(type: .text, text: text) else { return nil }
        return text
    }

    func sameLocation(as other: SyncRow) -> Bool {
        id == other.id && parent == other.parent && rank == other.rank
    }

    func withRank(_ value: String) -> SyncRow {
        SyncRow(id: id, parent: parent, rank: value, content: content, crdt: crdt)
    }

    func withText(_ text: String, spans: [CRDTSpan]) -> SyncRow {
        var parts = content
        parts[parts.count - 1].text = text
        return SyncRow(id: id, parent: parent, rank: rank, content: parts, crdt: spans)
    }
}
