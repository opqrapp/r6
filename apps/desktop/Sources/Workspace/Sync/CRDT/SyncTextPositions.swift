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
        var cursor = CRDTBody(row.content)
        var offset = 0
        var index = 0
        while offset < column, let atom = cursor.next(), atom.utf16Count <= column - offset {
            offset += atom.utf16Count
            index += 1
        }
        let spans = row.spans
        let useRight = index == 0 || (preferNext && index < CRDTBody.count(row.content))
        var target = useRight ? index : index - 1
        for span in spans {
            if target < span.count {
                return SyncTextAnchor(key: span.key(target), preferNext: useRight)
            }
            target -= span.count
        }
        return SyncTextAnchor(key: nil, preferNext: false)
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
        let count = index(for: anchor)
        var cursor = CRDTBody(row.content)
        var result = 0
        for _ in 0..<count {
            guard let atom = cursor.next() else { break }
            result += atom.utf16Count
        }
        return result
    }

    // Apply the same remote edit to each undo snapshot. An undo of my typing
    // must not delete another person's insertions in that same row.
    func rebasedContent(_ history: [WorkspacePart], onto after: Self) throws -> [WorkspacePart] {
        let snapshot = SyncRow(id: row.id, parent: row.parent, rank: row.rank, content: history)
        let local = try snapshot.edited(from: row)
        let peer = try after.row.crdt == nil ? after.row.edited(from: row) : after.row
        return try CRDTMerge.body(base: row, local: local, peer: peer).content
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
