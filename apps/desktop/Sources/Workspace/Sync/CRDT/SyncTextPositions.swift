import Foundation

extension SyncRow {
    var plainText: String? {
        guard content.count == 1, let part = content.first, let text = part.text,
              part == WorkspacePart(type: .text, text: text),
              !text.unicodeScalars.contains(where: { (0xe000...0xf8ff).contains($0.value) }) else { return nil }
        return text
    }
}

struct SyncTextAnchor: Codable, Equatable, Sendable {
    let key: String?
    let preferNext: Bool
}

/// Capture before applying remote changes. Anchors identify the nearest
/// existing atom, even if the new text shifts by several UTF-16 units.
struct SyncTextPositions: Sendable {
    let row: SyncRow

    func anchor(at column: Int, preferNext: Bool = false) -> SyncTextAnchor {
        anchor(atIndex: CRDTBody.index(at: column, in: row.content), preferNext: preferNext)
    }

    func anchor(atIndex index: Int, preferNext: Bool) -> SyncTextAnchor {
        assert(index >= 0)
        let spans = row.spans
        let useRight = index == 0 || preferNext
        var target = useRight ? index : index - 1
        for span in spans {
            if target < span.count {
                return SyncTextAnchor(key: span.key(target), preferNext: useRight)
            }
            target -= span.count
        }
        // At the trailing edge there is no right-hand neighbor.
        return SyncTextAnchor(key: spans.last?.last, preferNext: false)
    }

    func index(for anchor: SyncTextAnchor) -> Int {
        guard let key = anchor.key else { return 0 }
        var count = 0
        for span in row.spans {
            let preceding = span.before(key)
            count += preceding
            if preceding < span.count {
                if !anchor.preferNext, span.key(preceding) == key { count += 1 }
                break
            }
        }
        return count
    }

    func offset(for anchor: SyncTextAnchor) -> Int {
        CRDTBody.column(at: index(for: anchor), in: row.content)
    }

    // Apply the same remote edit to each undo snapshot. An undo of my typing
    // must not delete another person's insertions in that same row.
    func rebasedContent(_ history: [WorkspacePart], onto after: Self) throws -> [WorkspacePart] {
        try rebasedUndo(history, onto: after, column: 0, replacing: nil).content
    }

    func rebasedUndo(_ history: [WorkspacePart], onto after: Self, column: Int,
                     replacing range: NSRange?) throws -> SyncUndoResult {
        let snapshot = SyncRow(id: row.id, parent: row.parent, rank: row.rank, content: history)
        let hint = CRDTEditHint.inverse(of: range, live: row.content, restoring: history)
        let local = try snapshot.edited(from: row, hint: hint)
        let peer = try after.row.crdt == nil ? after.row.edited(from: row) : after.row
        let anchor = Self(row: local).anchor(at: column)
        return try SyncUndoResult(base: row, edit: local, live: peer, anchor: anchor)
    }
}

// Convert only the relevant text run. Styles consume no units and every
// attachment occupies exactly one UTF-16 unit in TextKit and one CRDT atom.
extension CRDTBody {
    static func index(at column: Int, in parts: [WorkspacePart]) -> Int {
        var remaining = column
        var index = 0
        for part in parts where part.type != .style {
            guard remaining > 0 else { break }
            guard let text = part.text else {
                index += 1
                remaining -= 1
                continue
            }
            let units = text.utf16
            let scalars = text.unicodeScalars
            let length = units.count
            if remaining < length {
                var edge = units.index(units.startIndex, offsetBy: remaining)
                if edge.samePosition(in: scalars) == nil { edge = units.index(before: edge) }
                return index + scalars.distance(from: scalars.startIndex, to: edge)
            }
            remaining -= length
            index += scalars.count
        }
        return index
    }

    static func column(at index: Int, in parts: [WorkspacePart]) -> Int {
        var remaining = index
        var column = 0
        for part in parts where part.type != .style {
            guard remaining > 0 else { break }
            guard let text = part.text else {
                column += 1
                remaining -= 1
                continue
            }
            let scalars = text.unicodeScalars
            let count = scalars.count
            if remaining < count {
                let edge = scalars.index(scalars.startIndex, offsetBy: remaining)
                return column + edge.utf16Offset(in: text)
            }
            remaining -= count
            column += text.utf16.count
        }
        return column
    }
}

extension WorkspaceStore {
    func syncTextPositions(in document: String, row id: String) throws -> SyncTextPositions? {
        guard try syncBinding() != nil, let value = try db.query("""
            SELECT id,parent_id,rank,content FROM rows WHERE document_id=? AND id=?
            """, [document, id], StoredRow.init).first else { return nil }
        return try SyncTextPositions(row: value.syncRow(in: self))
    }
}
