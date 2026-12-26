import Foundation

/// The editor keeps the restored content and its caret, never deleted IDs.
/// After a remote change, the first differing live ID locates the next undo
/// even when the characters on both sides of the edit are identical.
struct SyncUndoResult {
    let row: String
    let content: [WorkspacePart]
    let column: Int
    let replaced: NSRange?

    init(base: SyncRow, edit: SyncRow, live: SyncRow, anchor: SyncTextAnchor) throws {
        let merged = try CRDTMerge.body(base: base, local: edit, peer: live)
        let target = SyncRow(id: base.id, parent: live.parent, rank: live.rank,
                             content: merged.content, crdt: merged.spans)
        row = base.id
        content = target.content
        column = SyncTextPositions(row: target).offset(for: anchor)
        replaced = Self.replacement(in: target, relativeTo: live)
    }

    private static func replacement(in target: SyncRow, relativeTo live: SyncRow) -> NSRange? {
        let difference = CRDTBody.column(at: Int.max, in: target.content) - CRDTBody.column(at: Int.max, in: live.content)
        guard difference != 0 else { return nil }
        var left = SpanCursor(target)
        var right = SpanCursor(live)
        var common = 0
        while let a = left.first, let b = right.first, a.prefix == b.prefix, a.start == b.start {
            let count = min(a.count, b.count)
            _ = left.pop(count)
            _ = right.pop(count)
            common += count
        }
        // The next diff checks both sides before using this single-edit hint.
        let start = CRDTBody.column(at: common, in: target.content)
        return NSRange(location: start, length: max(0, difference))
    }
}
