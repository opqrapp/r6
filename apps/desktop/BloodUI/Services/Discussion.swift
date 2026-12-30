import Foundation

@MainActor
final class DesktopDiscussions {
    struct Composer {
        let document: String
        let row: String
        let ranges: [DesktopCommentRange]?
        let revision: Int64
        let recipient: CommentMention?
    }

    let comments = WorkspaceComments()
    private var cachedUnread: Int?
    var unread: Int {
        if let cachedUnread { return cachedUnread }
        guard let threads = try? comments.threads() else { return 0 }
        let count = threads.count { $0.inboxItem?.unread == true }
        cachedUnread = count
        return count
    }
    func invalidateInbox() { cachedUnread = nil }

    let drafts = WorkspaceComments()
    let agents = DiscussionAgents()
    var draftStore: WorkspaceStore?
    var actions = [UInt64: DiscussionAction]()
    var composers = [UInt64: Composer]()

    func stop() {
        agents.stop()
        comments.stop()
        drafts.stop()
    }
}

extension DesktopService {
    func bindDiscussions(to store: WorkspaceStore) {
        discussions.stop()
        discussions = DesktopDiscussions()
        discussions.comments.open(store)
        discussions.comments.onChange = { [weak self, weak source = discussions] _ in
            source?.invalidateInbox()
            self?.changed = true
        }
        discussions.drafts.didWriteDraftComment = { [weak self] id, revision in
            self?.documents[id]?.revision = revision
            self?.privateSpace?.privateSync.wake()
            self?.changed = true
        }
        discussions.agents.onChange = { [weak self] in self?.changed = true }
    }

    private func comments(for entry: WorkspaceEntry) throws -> WorkspaceComments {
        guard entry.isPrivateEntry else { return discussions.comments }
        let store = try documentStore(entry)
        if discussions.draftStore !== store {
            discussions.drafts.open(store)
            discussions.draftStore = store
        }
        return discussions.drafts
    }

    func discussion(panel: UInt64, document: UInt64, command: UInt64,
                    target: UInt64, text: String, ranges: [DesktopCommentRange]? = nil) throws -> [DesktopRow] {
        let store = try requireStore()
        let inbox = panel == 5
        if command == 0 || command == 173 {
            discussions.agents.stop()
            if inbox { return try inboxRows(store) }
            if document == 0 { return [DesktopRow("토의를 열 문서를 선택하세요.")] }
            let item = try entry(document)
            return try threadList(item, row: ranges?.first?.row ?? (command == 0 ? target : 0), ranges: ranges)
        }
        let source = try inbox ? discussions.comments : comments(for: entry(document))
        if command == 174 {
            source.retry()
            return try discussion(panel: panel, document: document, command: 173, target: 0, text: "")
        }

        let thread: CommentThread
        if command == 150 || command == 533 {
            guard !inbox else { throw WorkspaceStoreError.invalidEntry }
            let item = try entry(document)
            thread = try post(item, source: source, target: target, body: text, ranges: ranges, assign: command == 533)
        } else {
            let agent = [176, 178, 179].contains(command)
            let action = discussions.actions[target]
            let threadID = agent ? discussions.agents.threadID(for: target) : action?.threadID
            let current = try source.threads(threadID: threadID).first {
                threadID != nil ? $0.id == threadID : number($0.id) == target
            }
            guard let current, !current.deleted, inbox || number(current.documentID) == document else {
                throw WorkspaceIssue("토의가 바뀌었습니다. 목록에서 다시 선택하세요.")
            }
            let item = try entry(number(current.documentID))
            guard item.kind == .document, !inbox || current.inboxItem != nil else { throw AccountError.notFound }
            source.showDocument(item.id)
            if command != 170 && command != 175 {
                _ = try requireStore(write: true)
                try checkRevision(item)
            }
            switch command {
            case 530...532:
                guard let action else { throw WorkspaceStoreError.invalidEntry }
                try action.perform(command, thread: current, source: source, text: text)
                discussions.actions.removeValue(forKey: target)
            case 170: try source.markRead(current.id)
            case 151: try source.reply(to: current.id, body: text.trimmingCharacters(in: .whitespacesAndNewlines))
            case 171, 172: try source.resolve(current.id, resolved: command == 171)
            case 175: discussions.agents.refresh(current, source: source)
            case 176, 178, 179:
                try discussions.agents.perform(command, target: target, text: text, thread: current,
                                               current: document, source: source)
            default: throw WorkspaceStoreError.invalidEntry
            }
            guard let refreshed = try source.threads(threadID: current.id).first, !refreshed.deleted else {
                return try discussion(panel: panel, document: document, command: 173, target: 0, text: "")
            }
            thread = refreshed
        }
        return try detail(thread, source: source)
    }

    private func checkRevision(_ item: WorkspaceEntry) throws {
        if let document = documents[item.id], document.revision != item.revision {
            throw WorkspaceStoreError.conflict
        }
    }

    private func inboxRows(_ store: WorkspaceStore) throws -> [DesktopRow] {
        let source = discussions.comments
        let names = Dictionary(uniqueKeysWithValues: try store.entries().map { ($0.id, $0.name) })
        let items = try source.threads().compactMap(\.inboxItem).sorted { $0.latest.order > $1.latest.order }
        var result = [DesktopRow]()
        for item in items {
            guard let name = names[item.documentID] else { continue }
            let prefix = item.unread ? "● " : ""
            let detail = item.assignedQuote ?? item.message.body
            result.append(DesktopRow(prefix + name, detail, op: 170, a: number(item.threadID)))
        }
        if let issue = source.syncError { result.append(DesktopRow("다시 시도", issue, op: 174)) }
        return result
    }

    private func threadList(_ item: WorkspaceEntry, row: UInt64, ranges: [DesktopCommentRange]?) throws -> [DesktopRow] {
        let source = try comments(for: item)
        source.showDocument(item.id)
        if discussions.composers.count >= 512 { discussions.composers.removeAll(keepingCapacity: true) }
        var result = [DesktopRow]()
        if source.canPost, (try? requireStore(write: true)) != nil {
            let document = documents[item.id]
            let location: String?
            if row != 0 { location = document?.content.ids[row] }
            else { location = try documentStore(item).load(item.id).rows.first?.id }
            if let location {
                func add(_ recipient: CommentMention?) {
                    let key = issueID()
                    let pick = DesktopDiscussions.Composer(document: item.id, row: location, ranges: ranges,
                                                           revision: item.revision, recipient: recipient)
                    discussions.composers[key] = pick
                    let title = recipient.map { $0.token + ($0.member.isAgent ? "에게 요청" : " 멘션") } ?? "댓글 추가"
                    let selected = ranges?.first?.len ?? 0 > 0
                    let scope = selected ? "선택한 구절" : "현재 행"
                    result.append(DesktopRow(title, scope, op: 150, a: key))
                    if let recipient, !recipient.member.isAgent, (ranges?.count ?? 1) == 1 {
                        result.append(DesktopRow(recipient.token + "에게 할당", scope + " · 인박스로 전달", op: 533, a: key))
                    }
                }
                add(nil)
                for person in source.rowRecipients(for: item.id) { add(person) }
            }
        }
        for thread in try source.threads(documentID: item.id).reversed() {
            guard let message = thread.lastVisibleMessage else { continue }
            let prefix = thread.resolved ? "해결됨 · " : (thread.unread ? "● " : "")
            result.append(DesktopRow(prefix + message.body, thread.anchor.quote, op: 170, a: number(thread.id)))
        }
        if let issue = source.syncError { result.append(DesktopRow("다시 시도", issue, op: 174)) }
        return result.isEmpty ? [DesktopRow("표시할 토의가 없습니다.")] : result
    }

    private func post(_ item: WorkspaceEntry, source: WorkspaceComments,
                      target: UInt64, body: String, ranges: [DesktopCommentRange]?, assign: Bool) throws -> CommentThread {
        let store = try documentStore(item, write: true)
        try checkRevision(item)
        let value = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let pick = discussions.composers[target], pick.document == item.id, !value.isEmpty,
              pick.ranges == ranges, pick.revision == item.revision else {
            throw WorkspaceIssue("댓글 대상이 바뀌었습니다. 본문에서 구절을 다시 선택하세요.")
        }
        let anchor = try pick.anchor(store: store, ids: documents[item.id]?.content.ids)
        if let recipient = pick.recipient, !source.rowRecipients(for: item.id).contains(recipient) {
            throw WorkspaceIssue("멘션 대상을 다시 선택하세요.")
        }
        let id: String
        if assign {
            guard value == "할당", let recipient = pick.recipient, !recipient.member.isAgent,
                  anchor.segments.count == 1, anchor.emptyRow != true else {
                throw WorkspaceIssue("한 행을 선택한 뒤 ‘할당’을 입력하세요.")
            }
            id = try source.assign(recipient, anchor: anchor, document: item.id)
        } else {
            let draft = pick.recipient.map { CommentDraft(recipient: $0, text: value) } ?? CommentDraft(body: value)
            id = try source.add(documentID: item.id, anchor: anchor, body: draft.body,
                                mentions: draft.mentions, mentionRanges: draft.submittedRanges,
                                agentRevisions: draft.selectedAgents())
        }
        discussions.composers.removeValue(forKey: target)
        guard let thread = try source.threads(threadID: id).first else { throw AccountError.notFound }
        return thread
    }

    private func detail(_ thread: CommentThread, source: WorkspaceComments) throws -> [DesktopRow] {
        let id = number(thread.id)
        let document = number(thread.documentID)
        let item = try entry(document)
        var result = [DesktopRow("토의 목록", op: 173), DesktopRow(item.name, thread.anchor.quote, op: 100, a: document)]
        let writable = source.canPost && (try? requireStore(write: true)) != nil
        result += messageRows(thread, source: source, writable: writable)
        if writable {
            if thread.resolved { result.append(DesktopRow("토의 다시 열기", op: 172, a: id)) }
            else {
                result.append(DesktopRow("답글 쓰기", op: 151, a: id))
                result.append(DesktopRow("해결하기", op: 171, a: id))
            }
            if thread.delivery == .failed { result.append(DesktopRow("전송 다시 시도", op: 174)) }
        }
        result += discussions.agents.rows(thread, id: id, source: source, name: item.name)
        return result
    }
}
