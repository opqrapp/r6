import Foundation

enum CommentScreen: Equatable {
    case list
    case new(CommentAnchor, agent: CommentMention? = nil)
    case thread(String)
    case edit(thread: String, message: String)

    var threadID: String? {
        switch self {
        case .thread(let id), .edit(let id, _): id
        case .new, .list: nil
        }
    }

    func allowsAction(in id: String, popup: Bool) -> Bool {
        switch self {
        case .thread(let selected): return !popup || selected == id
        case .list: return !popup
        case .edit, .new: return false
        }
    }

    func hasTarget(in thread: CommentThread?) -> Bool {
        guard let thread else { return false }
        if case .edit(_, let message) = self {
            return thread.messages.contains { $0.id == message && !$0.deleted }
        }
        return true
    }

    // Keep the recipient out of editable text. Only this explicit pick is a mention.
    func submission(_ input: CommentDraft, members: [CommentMember]) throws -> CommentDraft {
        guard case .new(let anchor, let agent?) = self else { return input }
        guard anchor.withoutSelection != true, anchor.segments.count == 1, anchor.emptyRow != true else {
            throw WorkspaceIssue("에이전트에게 보낼 행을 다시 선택하세요.")
        }
        let instruction = input.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty else { throw WorkspaceIssue("지시문을 입력하세요.") }
        if let error = agent.instructionError(instruction, members: members) { throw WorkspaceIssue(error) }
        return CommentDraft(recipient: agent, text: instruction)
    }
}

extension CommentMention {
    func instructionError(_ instruction: String, members: [CommentMember]) -> String? {
        guard member.isAgent, members.contains(member) else { return "본문에서 에이전트를 다시 선택하세요" }
        // Reserve one byte for the space between the picked token and the instruction.
        let (bytes, overflow) = instruction.utf8.count.addingReportingOverflow(token.utf8.count)
        return overflow || bytes >= 16 << 10 ? "멘션을 포함해 16 KiB를 초과했습니다" : nil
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
        let selection: NSRange
    }

    private var entries = [Entry]()
    private let composer: CommentComposer
    private var editSource: CommentDraft?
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

    var newComments: [(CommentAnchor, CommentMention?, String)] {
        entries.compactMap { entry in
            guard current(entry), case .new(let anchor, let agent) = entry.screen else { return nil }
            return (anchor, agent, entry.input.body)
        }
    }

    var readOnlyDrafts: [String] {
        entries.compactMap { current($0) && $0.screen != screen ? $0.input.body : nil }
    }

    func replyBody(_ id: String) -> String? {
        if screen == .thread(id) { return composer.input.string }
        return entries.first { current($0) && $0.screen == .thread(id) }?.input.body
    }

    func hasDraft(workspace: String, document: String) -> Bool {
        entries.contains { $0.workspace == workspace && $0.document == document }
    }

    var hasUnsubmittedChanges: Bool {
        hasUnsubmittedChanges(workspace: nil, documents: nil)
    }

    func hasUnsubmittedChanges(workspace target: String?, documents: Set<String>?) -> Bool {
        func affected(_ space: String, _ id: String?) -> Bool {
            guard let target, let documents else { return true }
            return space == target && id.map(documents.contains) == true
        }
        // The editor supersedes any older saved draft for this same reply.
        if entries.contains(where: { affected($0.workspace, $0.document) && (!current($0) || $0.screen != screen) }) {
            return true
        }
        guard affected(workspace, document), screen != .list else { return false }
        if composer.input.hasMarkedText() { return true }
        let input = composer.draft
        return !input.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasChanges(input)
    }

    func missingDrafts(in threads: [CommentThread]) -> [(body: String, editing: Bool)] {
        let byID = Dictionary(uniqueKeysWithValues: threads.map { ($0.id, $0) })
        return entries.compactMap { entry in
            guard current(entry), let id = entry.screen.threadID,
                  !entry.screen.hasTarget(in: byID[id]) else { return nil }
            return (entry.input.body, entry.screen != .thread(id))
        }
    }

    // Opening an edit pre-fills the saved comment. Only actual edits belong to this window.
    func hasChanges(_ input: CommentDraft) -> Bool {
        guard let editSource else { return true }
        return !input.sameContent(as: editSource)
    }

    func refreshEdit(in threads: [CommentThread], from comments: WorkspaceComments) {
        guard case .edit(let id, let target) = screen, !composer.input.hasMarkedText(),
              let thread = threads.first(where: { $0.id == id }),
              let message = thread.messages.first(where: { $0.id == target && !$0.deleted }) else { return }
        let latest = comments.editDraft(for: message, document: thread.documentID)
        guard hasChanges(latest), !hasChanges(composer.draft) else { return }
        editSource = latest
        composer.restore(latest, reply: false, editing: true)
    }

    private func remember(discard: Bool = false) {
        guard screen != .list, let document else { return }
        entries.removeAll { current($0) && $0.screen == screen }
        let input = composer.draft
        if !discard && !input.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasChanges(input) {
            entries.append(Entry(workspace: workspace, document: document, screen: screen,
                                 input: input, selection: composer.input.selectedRange()))
        }
    }

    // A tab may close its window. Never overwrite a different unsent reply to the same thread.
    func transfer(to target: CommentDrafts, document: (workspace: String, id: String)?) -> Bool {
        assert(target !== self)
        func moving(_ entry: Entry) -> Bool {
            guard let document else { return true }
            return entry.workspace == document.workspace && entry.document == document.id
        }
        remember()
        let incoming = entries.filter(moving)
        guard !incoming.isEmpty else { return true }
        target.remember()
        var additions = [Entry]()
        for item in incoming {
            if let match = target.entries.first(where: {
                $0.workspace == item.workspace && $0.document == item.document && $0.screen == item.screen
            }) {
                guard item.input.sameContent(as: match.input) else { return false }
            } else { additions.append(item) }
        }
        if incoming.contains(where: { current($0) && $0.screen == screen }) { show(.list) }
        entries.removeAll(where: moving)
        target.entries.append(contentsOf: additions)
        if additions.contains(where: { target.current($0) && $0.screen == target.screen }) {
            target.restore(target.editSource ?? CommentDraft())
        }
        assert(!entries.contains(where: moving))
        return true
    }

    func show(_ next: CommentScreen, initial: CommentDraft = CommentDraft(), discardCurrent: Bool = false) {
        guard next != screen || discardCurrent else { return }
        remember(discard: discardCurrent)
        screen = next
        restore(initial)
    }

    private func restore(_ initial: CommentDraft) {
        editSource = nil
        let saved = entries.first { current($0) && $0.screen == screen }
        let draft = saved?.input ?? initial
        switch screen {
        case .thread: composer.restore(draft, reply: true)
        case .edit:
            editSource = initial
            composer.restore(draft, reply: false, editing: true)
        case .new(_, let agent): composer.restore(draft, reply: false, agent: agent)
        case .list: composer.restore(draft, reply: false)
        }
        if let selection = saved?.selection, NSMaxRange(selection) <= draft.body.utf16.count {
            composer.input.setSelectedRange(selection)
            composer.input.scrollRangeToVisible(selection)
        }
    }
}

private extension CommentDraft {
    func sameContent(as other: Self) -> Bool {
        guard body.utf8.elementsEqual(other.body.utf8), marks.count == other.marks.count else { return false }
        // Positions can be grouped by recipient in the editor and sorted by position on the wire.
        let left = marks.sorted { $0.range.location < $1.range.location }
        let right = other.marks.sorted { $0.range.location < $1.range.location }
        return left.elementsEqual(right) { $0.id == $1.id && $0.range == $1.range && $0.revision == $1.revision }
    }
}
