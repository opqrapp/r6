import Foundation

extension OutlineEditor {
    /// The same row may still exist after a sync with different UTF-16 offsets.
    func matchingFindRow(_ hit: FindHit) -> Int? {
        let rowID: String
        switch hit.item.id.target {
        case .row(let id, _), .attachment(let id, _, _): rowID = id
        case .title, .comment: return nil
        }
        guard canFollow, let workspace,
              let index = outline.rows.firstIndex(where: { workspace.ids[$0.id] == rowID }),
              let row = try? workspace.export.row(outline.rows[index]) else { return nil }
        var current = FindSnapshot()
        current.append(row, in: hit.item.id.workspaceID, document: hit.item.id.documentID, path: hit.item.path)
        guard current.items.contains(where: { $0.id == hit.item.id && sameUTF8($0.text, hit.item.text) })
        else { return nil }
        return index
    }
}

extension WorkspaceComments {
    func matchingComment(_ hit: FindHit) throws -> CommentThread? {
        guard case .comment(let thread, let message) = hit.item.id.target,
              let current = try threads(documentID: hit.item.id.documentID, threadID: thread).first,
              current.messages.contains(where: {
                  $0.id == message && !$0.deleted && !$0.detachedEdit && sameUTF8($0.body, hit.item.text)
              }) else { return nil }
        return current
    }
}
