import AppKit

enum CommentFilter: Int {
    case open, resolved, inbox

    func conversations(_ all: [CommentThread], here: [CommentThread]) -> [CommentThread] {
        let items = switch self {
        case .open: here.filter { !$0.resolved }
        case .resolved: here.filter(\.resolved)
        case .inbox: all.filter(\.received)
        }
        func latest(_ thread: CommentThread) -> (Date, Int64) {
            guard let message = thread.lastVisibleMessage else { return (.distantPast, 0) }
            // The server timestamps messages to the second. Local drafts follow confirmed events.
            return (message.createdAt, message.sequence == 0 ? .max : message.sequence)
        }
        return items.sorted { latest($0) > latest($1) }
    }

    @MainActor
    func empty(_ rows: CommentRows) -> NSView {
        switch self {
        case .open: rows.note("진행 중인 댓글이 없습니다", "본문을 선택하고 댓글 버튼을 누르거나 ⇧⌘M을 누르세요.")
        case .resolved: rows.note("해결된 댓글이 없습니다", "대화를 해결하면 이곳에서 다시 열 수 있습니다.")
        case .inbox: rows.note("받은 댓글이 없습니다", "이 워크스페이스에서 나를 멘션한 댓글과 참여한 대화의 답글이 표시됩니다.")
        }
    }
}
