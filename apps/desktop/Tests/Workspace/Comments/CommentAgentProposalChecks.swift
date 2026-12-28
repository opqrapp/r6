import Foundation

@MainActor
func checkCommentAgentProposals(_ store: WorkspaceStore, document: String, anchor: CommentAnchor) throws {
    let log = try CommentStore(store)
    let author = CommentMember(userID: log.userID, email: "me@example.invalid")
    let revision = UUID().uuidString
    let agent = CommentMember(userID: UUID().uuidString, email: "봇", agentRevision: revision)
    let first = UUID().uuidString
    let second = UUID().uuidString
    let current = CommentPage(events: [], hasMore: false, supportsMentionRanges: true, supportsAgents: true,
                              supportsAgentEdits: true)
    let previous = CommentPage(events: [], hasMore: false, supportsMentionRanges: true, supportsAgents: true)

    func publish(_ seq: Int64) throws {
        guard let payload = try store.pendingSync() else { throw SyncFailure.invalid }
        try store.receiveSync(SyncEvent(seq: seq, payload: payload, digest: SyncEvent.hash(payload)), files: [:])
    }
    func wire(_ operation: CommentOperation, on page: CommentPage) throws -> [String: Any] {
        let bytes = try JSONEncoder().encode(CommentSubmission(operation, on: page))
        guard let fields = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { throw SyncFailure.invalid }
        return fields
    }
    func receipt(_ operation: CommentOperation, seq: Int) throws -> CommentEvent {
        var fields = try wire(operation, on: current)
        fields["seq"] = seq
        fields["createdAt"] = 0
        fields["authorID"] = author.userID
        fields["authorEmail"] = author.email
        return try JSONDecoder().decode(CommentEvent.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    try publish(1)
    let root = CommentOperation(id: first, threadID: first, documentID: document, anchor: anchor, body: "검토")
    let other = CommentOperation(id: second, threadID: second, documentID: document, anchor: anchor, body: "별도 대화")
    try log.receive([receipt(root, seq: 1), receipt(other, seq: 2)])
    let ask = CommentOperation(id: UUID().uuidString, threadID: first, documentID: document, body: "@봇 첫 행 삭제",
                               mentions: [agent.userID],
                               mentionRanges: [.init(range: NSRange(location: 0, length: 2), recipient: 0)],
                               agentRevisions: [agent.userID: revision])
    var edit = ask
    edit.targetID = first
    guard try wire(ask, on: current)["agentEdits"] as? Bool == true,
          try wire(ask, on: previous)["agentEdits"] == nil, try wire(edit, on: current)["agentEdits"] == nil,
          try wire(root, on: current)["agentEdits"] == nil else {
        throw WorkspaceIssue("새 에이전트 요청과 일반 댓글의 편집 도구 협상이 다릅니다.")
    }

    let snapshot = try store.load(document)
    var rows = snapshot.rows
    rows.append(WorkspaceRow(depth: 1, content: [.init(type: .text, text: "전송 대기 중")]))
    _ = try store.save(document, revision: snapshot.revision, rows: rows)
    let later = CommentOperation(id: UUID().uuidString, threadID: first, documentID: document, body: "후속 답글")
    let independent = CommentOperation(id: UUID().uuidString, threadID: second, documentID: document, body: "다른 답글")
    for operation in [ask, later, independent] { try log.write(operation, author: author) }
    guard try log.pending(readyOnly: true) == independent else {
        throw WorkspaceIssue("게시 전 본문에 대한 AI 요청이 먼저 전송되거나 다른 대화가 차단됐습니다.")
    }
    try log.receive([receipt(independent, seq: 3)])
    guard try log.pending(readyOnly: true) == nil else { throw SyncFailure.invalid }
    try publish(2)
    guard try log.pending(readyOnly: true) == ask else { throw SyncFailure.invalid }
    try log.receive([receipt(ask, seq: 4)])
    guard try log.pending(readyOnly: true) == later, let base = try store.syncVersion(document),
          let thread = try log.threads(threadID: first).first,
          let message = thread.messages.first(where: { $0.id == ask.id }) else { throw SyncFailure.invalid }

    let run = UUID().uuidString
    let data = Data("""
        {"runs":[],"proposals":[{"id":"\(run)","messageID":"\(ask.id)","agentID":"\(agent.userID)",
        "name":"봇","preview":"첫 행 삭제\\n하위 1개 포함","destructive":true,"base":"\(base)"}]}
        """.utf8)
    let page = try JSONDecoder().decode(CommentAgentPage.self, from: data)
    try page.validate()
    let idle = try JSONDecoder().decode(CommentAgentPage.self, from: Data(#"{"runs":[]}"#.utf8))
    try idle.validate()
    let running = CommentAgentRun(id: UUID().uuidString, messageID: ask.id, agentID: agent.userID,
                                  name: "봇", status: .running)
    precondition(idle.refreshInterval == nil && page.refreshInterval == .seconds(30))
    precondition(CommentAgentPage(runs: [running], proposals: page.proposals).refreshInterval == .seconds(2))
    var changed = agent
    changed.agentRevision = UUID().uuidString
    guard let proposal = page.proposals?.first, proposal.destructive, proposal.base == base,
          proposal.matches(message, in: thread, members: [agent]),
          !proposal.matches(message, in: thread, members: [changed]) else { throw SyncFailure.invalid }
    var resolved = thread
    let close = CommentOperation(id: UUID().uuidString, threadID: first, documentID: document, resolved: true)
    try resolved.apply(receipt(close, seq: 5), delivery: .sent, seen: true)
    precondition(!proposal.matches(message, in: resolved, members: [agent]))
    try checkAgentPageBounds(proposal)
    print("AI 제안 협상·본문 게시 순서·요청과 응답 대조·제안 한도 통과")
}

private func checkAgentPageBounds(_ proposal: CommentAgentProposal) throws {
    func entry(_ text: String, base: String? = nil) -> CommentAgentProposal {
        CommentAgentProposal(id: UUID().uuidString, messageID: proposal.messageID, agentID: proposal.agentID,
                             name: proposal.name, preview: text, destructive: false, base: base ?? proposal.base)
    }
    func reject(_ proposals: [CommentAgentProposal], runs: [CommentAgentRun] = []) throws {
        do { try CommentAgentPage(runs: runs, proposals: proposals).validate() }
        catch SyncFailure.invalid { return }
        throw WorkspaceIssue("잘못된 AI 제안을 허용했습니다.")
    }
    let failed = CommentAgentRun(id: proposal.id, messageID: proposal.messageID, agentID: proposal.agentID,
                                 name: proposal.name, status: .failed)
    try reject([proposal], runs: [failed])
    try reject([proposal, proposal])
    try reject([entry("행 삭제", base: "")])
    for bad in ["", "  ", "행\0삭제", String(repeating: "가", count: 22_000)] { try reject([entry(bad)]) }
    try reject((0..<65).map { _ in entry("추가") })
    let full = String(repeating: "a", count: 64 << 10)
    let largest = (0..<16).map { _ in entry(full) }
    try CommentAgentPage(runs: [], proposals: largest).validate()
    try reject(largest + [entry("a")])
}
