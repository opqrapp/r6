import Foundation

// Positions come from the committed Blood projection. No text (marked or
// otherwise) crosses this bridge. Columns count UTF-16 units within a row.
struct DesktopSelection: Decodable, Equatable {
    let row, endRow, viewport: UInt64
    let offset, endOffset: Int
    let pointerRow: UInt64
    let pointerOffset: Int
    let version, following: UInt64
    let dirty, composing: Bool

    @MainActor
    func location(_ client: String, document: String, ids: WorkspaceIDs, activity: PresenceActivity,
                  positions: (String) -> SyncTextPositions?) -> PresenceLocation? {
        guard let first = ids[row], let last = ids[endRow] else { return nil }
        var here = PresenceLocation(clientID: client, documentID: document, rowID: first, offset: offset,
                                    endRowID: last, endOffset: endOffset, outline: false,
                                    viewport: ids[viewport], activity: activity)
        if !composing, pointerRow != 0, let id = ids[pointerRow] {
            here.pointerRowID = id
            here.pointerOffset = pointerOffset
        }
        guard here.valid else { return nil }
        // Until autosave, the SQLite atom at an offset may be unrelated to the
        // edited text. Keep the fallback instead of manufacturing an anchor.
        if !dirty {
            let end = positions(last)?.anchor(at: endOffset)
            if end?.key != nil { here.endAnchor = end }
            if here.hasSelection {
                let start = positions(first)?.anchor(at: offset, preferNext: true)
                if start?.key != nil { here.anchor = start }
            }
            if let pointer = here.pointerRowID {
                let leading = here.hasSelection && pointer == first && pointerOffset == offset
                let atom = positions(pointer)?.anchor(at: pointerOffset, preferNext: leading)
                if atom?.key != nil { here.pointerAnchor = atom }
            }
        }
        return here
    }
}

struct DesktopPeer: Encodable {
    let name: String
    let row, endRow, viewport, client: UInt64
    let offset, endOffset: Int
    let pointerRow: UInt64
    let pointerOffset: Int
    let outline: Bool
    let color: UInt64
}

@MainActor
final class DesktopPresenceMap {
    private weak var source: DesktopDocument?
    private var revision: Int64?
    private var rows: [String: UInt64]?
    private var positions = [String: SyncTextPositions]()

    func update(_ document: DesktopDocument?) {
        guard document !== source || document?.revision != revision else { return }
        source = document
        revision = document?.revision
        rows = nil
        positions.removeAll()
    }

    func index(_ id: String) -> UInt64? {
        if rows == nil, let source, let outline = try? Outline(data: source.bytes) {
            var table = [String: UInt64]()
            for row in outline.rows {
                if let uuid = source.content.ids[row.id] { table[uuid] = row.id }
            }
            rows = table
        }
        return rows?[id]
    }

    func saved(_ store: WorkspaceStore, document: String, row: String) -> SyncTextPositions? {
        if let result = positions[row] { return result }
        guard !store.hasPendingWrite, let result = try? store.syncTextPositions(in: document, row: row) else {
            return nil
        }
        if positions.count >= 64 { positions.removeAll() }
        positions[row] = result
        return result
    }

    func project(_ peer: PresencePeer, client: UInt64, store: WorkspaceStore) -> DesktopPeer? {
        let cursor = peer.location
        guard cursor.activity != .idle, cursor.valid,
              let start = index(cursor.rowID), let end = index(cursor.endRowID) else { return nil }
        func column(_ row: String, _ offset: Int, _ anchor: SyncTextAnchor?) -> Int {
            guard let anchor else { return offset }
            return saved(store, document: cursor.documentID, row: row)?.offset(for: anchor) ?? offset
        }
        let last = column(cursor.endRowID, cursor.endOffset, cursor.endAnchor)
        let first = cursor.hasSelection ? column(cursor.rowID, cursor.offset, cursor.anchor) : last
        let pointerRow = cursor.pointerRowID.flatMap(index) ?? 0
        var pointerOffset = 0
        if pointerRow != 0, let id = cursor.pointerRowID, let at = cursor.pointerOffset {
            pointerOffset = column(id, at, cursor.pointerAnchor)
        }
        let color = peer.userID.utf8.reduce(UInt64(0)) { ($0 * 31 + UInt64($1)) % 5 }
        let name = peer.email.prefix { $0 != "@" }.prefix(12)
        return DesktopPeer(name: String(name), row: start, endRow: end,
                           viewport: cursor.viewport.flatMap(index) ?? 0, client: client,
                           offset: start == end ? min(first, last) : first, endOffset: last,
                           pointerRow: pointerRow, pointerOffset: pointerOffset,
                           outline: cursor.outline, color: color)
    }
}
