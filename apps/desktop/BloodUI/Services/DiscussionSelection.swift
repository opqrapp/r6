import Foundation

struct DesktopCommentRange: Decodable, Equatable {
    let row: UInt64
    let start, len: Int
}

extension DesktopDiscussions.Composer {
    @MainActor
    func anchor(store: WorkspaceStore, ids: WorkspaceIDs?) throws -> CommentAnchor {
        let parts = ranges ?? [DesktopCommentRange(row: 0, start: 0, len: 0)]
        guard (1...CommentAnchor.maxSegments).contains(parts.count) else {
            throw WorkspaceStoreError.invalidRows
        }
        let caret = parts.count == 1 && parts[0].len == 0
        var segments = [CommentSegment]()
        for part in parts {
            let key = ranges == nil ? row : ids?[part.row]
            guard let key, !segments.isEmpty || key == row,
                  let header = try store.branchHeader(key), header.documentID == document else {
                throw WorkspaceStoreError.conflict
            }
            let text = header.row.content.filter { $0.type != .style }
                .map { $0.type == .text ? ($0.text ?? "") : "\u{fffc}" }.joined()
            let count = text.utf16.count
            guard (0...count).contains(part.start), (0...(count - part.start)).contains(part.len) else {
                throw WorkspaceStoreError.invalidRows
            }
            if caret && text.isEmpty { return .blank(rowID: key) }
            let range = caret ? NSRange(location: 0, length: count) : NSRange(location: part.start, length: part.len)
            guard let segment = CommentSegment.capture(rowID: key, text: text, range: range) else {
                throw WorkspaceStoreError.invalidRows
            }
            segments.append(segment)
        }
        let result = CommentAnchor(segments: segments, withoutSelection: caret ? true : nil)
        guard result.isValid else { throw WorkspaceIssue("댓글을 붙일 구절을 줄여 주세요.") }
        return result
    }
}
