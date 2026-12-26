import Foundation

/// Network offsets describe the sender's copy. Resolve the original atom IDs
/// against this window's saved row and its in-memory edits before drawing.
@MainActor
final class PresenceCursors {
    private var saved: [String: SyncTextPositions] = [:]
    private var live: [String: PresenceTextPositions] = [:]
    private var sent: (location: PresenceLocation, anchored: PresenceLocation)?

    func reset() {
        saved.removeAll()
        edited(row: nil)
    }

    func edited(row id: String?) {
        if let id { live[id] = nil } else { live.removeAll() }
        sent = nil
    }

    private func positions(_ id: String, in owner: WorkspaceWindow) -> PresenceTextPositions? {
        if let cached = live[id] { return cached }
        guard let document = owner.currentID, let editor = owner.editor, let workspace = editor.workspace,
              let index = owner.detail.presence.rowIndex(id) else { return nil }
        if saved[id] == nil {
            // Never join an asynchronous disk write to paint or publish a cursor.
            guard !owner.store.hasPendingWrite,
                  let stored = try? owner.store.syncTextPositions(in: document, row: id) else { return nil }
            if saved.count >= 64 { reset() }
            saved[id] = stored
        }
        guard let base = saved[id], let row = try? workspace.export.row(editor.outline.rows[index]),
              row.id == id else { return nil }
        let result = PresenceTextPositions(saved: base, live: row.content, hint: owner.textEditHint(at: index))
        live[id] = result
        return result
    }

    func anchored(_ location: PresenceLocation, in owner: WorkspaceWindow) -> PresenceLocation {
        if let sent, sent.location == location { return sent.anchored }

        func anchor(_ id: String, _ column: inout Int, preferNext: Bool = false) -> SyncTextAnchor? {
            guard let value = positions(id, in: owner)?.anchor(at: column, preferNext: preferNext) else { return nil }
            // A full replacement has no shared atom until the draft is saved.
            guard value.key != nil else {
                column = 0
                return nil
            }
            return value
        }

        var result = location
        if !location.outline {
            result.endAnchor = anchor(location.endRowID, &result.endOffset)
            if location.hasSelection {
                result.anchor = anchor(location.rowID, &result.offset, preferNext: true)
            } else {
                result.offset = result.endOffset
            }
        }
        if let id = location.pointerRowID, var column = location.pointerOffset {
            // A pointer resting on the leading selection edge follows the same character.
            let leading = location.hasSelection && location.rowID == id && column == location.offset
            result.pointerAnchor = anchor(id, &column, preferNext: leading)
            result.pointerOffset = column
        }
        if !owner.store.hasPendingWrite { sent = (location, result) }
        return result
    }

    func projected(_ peer: PresencePeer, in owner: WorkspaceWindow) -> PresencePeer {
        let source = peer.location
        var result = peer
        if let end = source.endAnchor, let row = positions(source.endRowID, in: owner) {
            result.location.endOffset = row.offset(for: end)
            if !source.hasSelection { result.location.offset = result.location.endOffset }
        }
        if let start = source.anchor, let row = positions(source.rowID, in: owner) {
            result.location.offset = row.offset(for: start)
        }
        // If a local replacement erased the entire selection the ends can cross.
        if source.rowID == source.endRowID && result.location.offset > result.location.endOffset {
            result.location.offset = result.location.endOffset
        }
        if let pointer = source.pointerAnchor, let id = source.pointerRowID, let row = positions(id, in: owner) {
            result.location.pointerOffset = row.offset(for: pointer)
        }
        return result
    }
}
