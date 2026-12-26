import Foundation

/// A live reply normally changes one conversation. Catch-up across conversations
/// uses a single ordered scan instead of issuing a query for each one.
enum CommentChange: Equatable {
    case status
    case thread(String)
    case all

    mutating func include(_ other: Self) {
        guard other != .status, self != other else { return }
        self = self == .status ? other : .all
    }

    @MainActor
    func apply(to threads: inout [CommentThread], from comments: WorkspaceComments) throws {
        switch self {
        case .status:
            return
        case .all:
            threads = try comments.threads()
        case .thread(let id):
            let updated = try comments.threads(threadID: id).first
            if let index = threads.firstIndex(where: { $0.id == id }) {
                if let updated { threads[index] = updated }
                else { threads.remove(at: index) }
            } else if let updated {
                threads.append(updated)
            }
            assert(threads.count(where: { $0.id == id }) == (updated == nil ? 0 : 1))
        }
    }
}
