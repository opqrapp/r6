import Foundation

enum CommentScreen: Equatable {
    case list
    case new(CommentAnchor)
    case thread(String)
    case edit(thread: String, message: String)

    var threadID: String? {
        switch self {
        case .thread(let id), .edit(let id, _): id
        case .new, .list: nil
        }
    }
}

/// Unsent text belongs to the window, document and specific reply or edit.
@MainActor
final class CommentDrafts {
    private struct Entry {
        let workspace: String
        let document: String
        let screen: CommentScreen
        let input: CommentDraft
    }

    private var entries = [Entry]()
    private let composer: CommentComposer
    private(set) var screen = CommentScreen.list
    private(set) var workspace = ""
    private(set) var document: String?

    init(composer: CommentComposer) { self.composer = composer }

    func visit(workspace: String, document: String?) {
        show(.list)
        self.workspace = workspace
        self.document = document
    }

    private func current(_ entry: Entry) -> Bool {
        entry.workspace == workspace && entry.document == document
    }

    var newComments: [(CommentAnchor, String)] {
        entries.compactMap { entry in
            guard current(entry), case .new(let anchor) = entry.screen else { return nil }
            return (anchor, entry.input.body)
        }
    }

    func hasReply(_ id: String) -> Bool {
        entries.contains { $0.workspace == workspace && $0.screen == .thread(id) }
    }

    func repliesMissingFrom(_ threads: [CommentThread]) -> [String] {
        let ids = Set(threads.map(\.id))
        return entries.compactMap { entry in
            guard current(entry), case .thread(let id) = entry.screen, !ids.contains(id) else { return nil }
            return entry.input.body
        }
    }

    func removeThread(_ id: String) {
        assert(screen.threadID == id)
        // Unsubmitted replies stay private, separate from any new comment on the same quote.
        entries.removeAll { current($0) && $0.screen.threadID == id && $0.screen != .thread(id) }
        show(.list, discardCurrent: screen != .thread(id))
    }

    func show(_ next: CommentScreen, initial: CommentDraft = CommentDraft(), discardCurrent: Bool = false) {
        guard next != screen || discardCurrent else { return }
        if screen != .list, let document {
            entries.removeAll { current($0) && $0.screen == screen }
            let input = composer.draft
            if !discardCurrent && !input.body.isEmpty {
                entries.append(Entry(workspace: workspace, document: document, screen: screen, input: input))
            }
        }
        screen = next
        let draft = entries.first { current($0) && $0.screen == next }?.input ?? initial
        switch next {
        case .thread: composer.restore(draft, reply: true)
        case .edit: composer.restore(draft, reply: false, editing: true)
        case .new, .list: composer.restore(draft, reply: false)
        }
    }
}
