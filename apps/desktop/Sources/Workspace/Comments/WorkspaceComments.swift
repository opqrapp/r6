import Foundation

/// The active workspace owns one comment log. Pausing sync keeps the same local drafts.
@MainActor
final class WorkspaceComments {
    private var log: CommentStore?
    private var worker: CommentSync?
    private var documentID: String?
    // Keep the last directory of recent documents only for restoring existing mention tokens.
    private var recentDirectories = [(document: String, members: [CommentMember])]()
    private var canEdit = true
    private(set) var canPost = true
    private(set) var members: [CommentMember] = []
    private(set) var syncError: String?
    var beforeDraftComment: ((String) throws -> Void)?
    var didWriteDraftComment: ((String, Int64) -> Void)?
    var onChange: ((CommentChange) -> Void)?
    var userID: String { log?.userID ?? "" }
    var isLocal: Bool { log?.isLocal ?? true }
    var agentEndpoint: SyncEndpoint? { canPost ? worker?.endpoint : nil }

    func open(_ store: WorkspaceStore) {
        stop()
        log = nil
        members = []
        recentDirectories.removeAll()
        canEdit = true
        canPost = true
        syncError = nil
        do { log = try CommentStore(store) }
        catch { syncError = error.localizedDescription }
        documentID = log?.binding?.account?.documentID
    }

    func showDocument(_ documentID: String?) {
        let next = log?.binding?.account?.documentID ?? documentID
        guard next != self.documentID else { return }
        if let previous = self.documentID, !members.isEmpty {
            recentDirectories.removeAll { $0.document == previous }
            recentDirectories.append((previous, members))
            if recentDirectories.count > 8 { recentDirectories.removeFirst() }
        }
        self.documentID = next
        if !members.isEmpty {
            members = []
            onChange?(.status)
        }
        worker?.documentID = next
        refreshMembers()
    }

    func members(for document: String?) -> [CommentMember] {
        document == documentID ? members : []
    }

    func setCanPost(_ allowed: Bool) {
        guard canEdit != allowed || canPost != allowed else { return }
        canEdit = allowed
        updatePermission(allowed)
        refreshMembers()
    }

    private func updatePermission(_ allowed: Bool) {
        guard canPost != allowed else { return }
        canPost = allowed
        worker?.canPost = allowed
        onChange?(.status)
    }

    func start(_ endpoint: SyncEndpoint, accessFailed: @escaping (SyncFailure) -> Void) {
        stop()
        guard let log, log.binding == endpoint.binding, !log.isLocal, endpoint.binding.account != nil else { return }
        let sync = CommentSync(log: log, endpoint: endpoint)
        sync.canPost = canPost
        sync.documentID = documentID
        sync.onAccessFailure = { [weak self, weak sync] failure in
            guard let self, worker === sync else { return }
            if case .rejected(403) = failure { updatePermission(false) }
            else {
                members = []
                recentDirectories.removeAll()
            }
            accessFailed(failure)
        }
        sync.onMembers = { [weak self, weak sync] members in
            guard let self, worker === sync else { return }
            if let role = members.first(where: { $0.userID == self.userID })?.role {
                updatePermission(canEdit && role != .viewer)
            }
            guard self.members != members else { return }
            self.members = members
            self.onChange?(.status)
        }
        sync.onChange = { [weak self, weak sync] change in
            guard let self, worker === sync else { return }
            onChange?(change)
        }
        sync.onError = { [weak self, weak sync] error in
            guard let self, worker === sync, syncError != error else { return }
            syncError = error
            onChange?(.status)
        }
        worker = sync
        // A previous worker may have received a partial batch just before it stopped.
        onChange?(.all)
        sync.wake()
    }

    func stop() {
        guard worker != nil else { return }
        worker?.stop()
        worker = nil
        onChange?(.status)
    }

    func retry() {
        do {
            if canPost, try storage().retry() { onChange?(.all) }
            worker?.wake(refreshMembers: true)
        } catch {
            syncError = error.localizedDescription
            onChange?(.status)
        }
    }

    func refreshMembers() {
        worker?.wake(refreshMembers: true)
    }

    func rowRecipients(for document: String) -> [CommentMention] {
        guard canPost, !isLocal else { return [] }
        return CommentMention.choices(members(for: document), excluding: userID).filter { $0.member.role != .viewer }
    }

    @discardableResult
    func assign(_ person: CommentMention, anchor: CommentAnchor, document: String) throws -> String {
        guard !person.member.isAgent, rowRecipients(for: document).contains(person) else {
            throw WorkspaceIssue("이 문서를 편집할 수 있는 사람을 다시 선택하세요.")
        }
        let draft = CommentDraft(recipient: person, text: "이 항목을 할당했습니다.")
        let id = UUID().uuidString
        try save(CommentOperation(id: id, threadID: id, documentID: document, anchor: anchor,
                                  body: draft.body, mentions: draft.mentions,
                                  mentionRanges: draft.submittedRanges, assignment: true))
        return id
    }

    private func storage() throws -> CommentStore {
        guard let log else { throw WorkspaceIssue(syncError ?? "토의를 불러올 수 없습니다.") }
        return log
    }

    func threads(documentID: String? = nil, threadID: String? = nil) throws -> [CommentThread] {
        try storage().threads(documentID: documentID, threadID: threadID)
    }

    private func thread(_ id: String) throws -> CommentThread {
        guard let thread = try storage().threads(threadID: id).first else {
            throw WorkspaceIssue("토의를 찾을 수 없습니다.")
        }
        return thread
    }

    @discardableResult
    func add(documentID: String, anchor: CommentAnchor, body: String, mentions: [String] = [],
             mentionRanges: [CommentMentionRange]? = nil, agentRevisions: [String: String]? = nil) throws -> String {
        let id = UUID().uuidString
        try save(CommentOperation(id: id, threadID: id, documentID: documentID,
                                  anchor: anchor, body: body, mentions: mentions, mentionRanges: mentionRanges,
                                  agentRevisions: agentRevisions))
        return id
    }

    @discardableResult
    func reply(to threadID: String, body: String, mentions: [String] = [],
               mentionRanges: [CommentMentionRange]? = nil, agentRevisions: [String: String]? = nil) throws -> String {
        let target = try thread(threadID)
        guard !target.deleted else { throw WorkspaceIssue("삭제된 토의에 답글을 남길 수 없습니다.") }
        guard !target.resolved else { throw WorkspaceIssue("답글을 남기려면 토의를 다시 여세요.") }
        let id = UUID().uuidString
        try save(CommentOperation(id: id, threadID: target.id, documentID: target.documentID,
                                  body: body, mentions: mentions, mentionRanges: mentionRanges,
                                  agentRevisions: agentRevisions))
        return id
    }

    func resolve(_ threadID: String, resolved: Bool) throws {
        let target = try thread(threadID)
        guard !target.deleted else { throw WorkspaceIssue("삭제된 토의입니다.") }
        guard target.resolved != resolved else { return }
        try save(CommentOperation(id: UUID().uuidString, threadID: target.id, documentID: target.documentID,
                                  resolved: resolved))
    }

    func editDraft(for message: CommentMessage, document: String) -> CommentDraft {
        guard documentID == document, message.authorID == userID, !message.mentions.isEmpty else {
            return CommentDraft(body: message.body)
        }
        let directory = members.isEmpty ? recentDirectories.first { $0.document == document }?.members : members
        return CommentDraft(message: message, members: directory ?? [])
    }

    func edit(_ messageID: String, in threadID: String, body: String, mentions: [String] = [],
              mentionRanges: [CommentMentionRange]? = nil, agentRevisions: [String: String]? = nil) throws {
        let target = try ownMessage(messageID, in: threadID)
        try save(CommentOperation(id: UUID().uuidString, threadID: threadID, documentID: target.documentID,
                                  body: body, mentions: mentions, mentionRanges: mentionRanges,
                                  agentRevisions: agentRevisions, targetID: messageID),
                 preserving: target.mentions)
    }

    func delete(_ messageID: String, in threadID: String) throws {
        let target = try ownMessage(messageID, in: threadID)
        try save(CommentOperation(id: UUID().uuidString, threadID: threadID, documentID: target.documentID,
                                  targetID: messageID, deleted: true))
    }

    func discardFailedOperation(_ operationID: String, in threadID: String) throws {
        try storage().discardFailedOperation(operationID, in: threadID)
        onChange?(.thread(threadID))
    }

    private func ownMessage(_ id: String, in threadID: String) throws -> (documentID: String, mentions: [String]) {
        let target = try thread(threadID)
        guard let message = target.messages.first(where: { $0.id == id }), !message.deleted,
              message.authorID == userID else { throw WorkspaceIssue("내가 작성한 댓글만 변경할 수 있습니다.") }
        guard message.delivery == .sent else { throw WorkspaceIssue("댓글 전송 후 다시 시도하세요.") }
        return (target.documentID, message.mentions)
    }

    func markRead(_ threadID: String) throws {
        if try storage().markRead(threadID) { onChange?(.thread(threadID)) }
    }

    private func save(_ operation: CommentOperation, preserving previous: [String] = []) throws {
        guard canPost else { throw AccountError.rejected(403) }
        let log = try storage()
        if !members.isEmpty {
            for id in operation.mentions {
                let current = members.first { $0.userID == id }?.agentRevision
                guard current == operation.agentRevisions?[id] else {
                    throw WorkspaceIssue("에이전트 설정이 바뀌었습니다. @ 목록에서 다시 선택해 주세요.")
                }
            }
        }
        guard operation.mentions.isEmpty || documentID == nil || operation.documentID == documentID,
              operation.mentions.allSatisfy({ id in
                  members.isEmpty ? previous.contains(id) : members.contains(where: { $0.userID == id })
              }) else {
            throw WorkspaceIssue("멘션한 사용자가 이 공간에 있는지 확인하세요.")
        }
        let author = members.first(where: { $0.userID == userID }) ?? CommentMember(userID: userID, email: "")
        try beforeDraftComment?(operation.documentID)
        if let revision = try log.write(operation, author: author) {
            didWriteDraftComment?(operation.documentID, revision)
        }
        worker?.wake()
        onChange?(.thread(operation.threadID))
    }
}
