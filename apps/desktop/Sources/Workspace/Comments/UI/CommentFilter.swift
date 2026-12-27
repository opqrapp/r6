import AppKit

enum CommentFilter {
    case open, resolved

    func conversations(_ here: [CommentThread]) -> [CommentThread] {
        let items = switch self {
        case .open: here.filter { !$0.resolved }
        case .resolved: here.filter(\.resolved)
        }
        func latest(_ thread: CommentThread) -> (Date, Int64) {
            guard let message = thread.lastVisibleMessage else { return (.distantPast, 0) }
            // The server timestamps messages to the second. Local drafts follow confirmed events.
            return (message.createdAt, message.sequence == 0 ? .max : message.sequence)
        }
        return items.sorted { latest($0) > latest($1) }
    }
}
