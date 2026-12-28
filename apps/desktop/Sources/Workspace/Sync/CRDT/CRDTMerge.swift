import Foundation

/// Join an observed-remove sequence against its causal predecessor. The
/// ordered log supplies that predecessor, so deleted IDs can be discarded
/// after the outbox receipt rather than accumulating tombstones indefinitely.
enum CRDTMerge {
    static func body(base: SyncRow, local: SyncRow, peer: SyncRow) throws -> (content: [WorkspacePart], spans: [CRDTSpan]) {
        guard base.id == local.id, base.id == peer.id else { throw SyncFailure.invalid }
        var prior = SpanCursor(base)
        var lhs = SpanCursor(local)
        var rhs = SpanCursor(peer)
        let formatted = base.hasInlineFormatting || local.hasInlineFormatting || peer.hasInlineFormatting
        var original = CRDTBody(base.content)
        var ours = CRDTBody(local.content)
        var theirs = CRDTBody(peer.content)
        var content: [WorkspacePart] = []
        var spans: [CRDTSpan] = []
        while lhs.first != nil || rhs.first != nil {
            let available = [prior.first, lhs.first, rhs.first].compactMap { $0 }
            guard let first = available.min(by: { $0.first < $1.first }) else { throw SyncFailure.invalid }
            let key = first.first
            var count = first.count
            for span in available {
                count = min(count, span.first == key ? span.count : first.before(span.first))
            }
            guard count > 0 else { throw SyncFailure.invalid }
            let existing = prior.first?.first == key
            let left = lhs.first?.first == key
            let right = rhs.first?.first == key
            // New insertions form a union. An observed deletion removes only
            // IDs in the base, never a concurrent insertion in the same gap.
            let keep = (left && right) || !existing
            if existing { _ = prior.pop(count) }
            if left { _ = lhs.pop(count) }
            if right { _ = rhs.pop(count) }
            if formatted && existing && left && right {
                try ours.merge(count, base: &original, peer: &theirs, into: &content)
            } else {
                if formatted && existing { try original.take(count, retain: false, into: &content) }
                if left { try ours.take(count, retain: keep, into: &content) }
                if right { try theirs.take(count, retain: keep && !left, into: &content) }
            }
            if keep { spans.appendRun(CRDTSpan(prefix: first.prefix, start: first.start, count: count)) }
        }
        if content.isEmpty { content = [WorkspacePart(type: .text, text: "")] }
        let multiline = content.contains { $0.text?.contains("\n") == true }
        if let style = mergedStyle(base: base, local: local, peer: peer, multiline: multiline) {
            content.insert(style, at: 0)
        }
        try CRDTSpan.validate(spans, content: content)
        return (content, spans)
    }

    // Style and position are independent registers. Only genuinely concurrent
    // writes to one register need a stable tie-break.
    private static func mergedStyle(base: SyncRow, local: SyncRow, peer: SyncRow, multiline: Bool) -> WorkspacePart? {
        func style(_ row: SyncRow) -> WorkspacePart? {
            row.content.first?.type == .style ? row.content.first : nil
        }
        let before = style(base)
        let left = style(local)
        let right = style(peer)
        if multiline, left?.style != .code { return right }
        if multiline, right?.style != .code { return left }
        if left == before { return right }
        if right == before { return left }
        let a = (left?.style?.rawValue ?? 0, left?.language ?? "")
        let b = (right?.style?.rawValue ?? 0, right?.language ?? "")
        return a >= b ? left : right
    }
}
