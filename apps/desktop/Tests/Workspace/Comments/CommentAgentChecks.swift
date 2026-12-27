import AppKit

@MainActor
func checkCommentAgentSelection(_ composer: CommentComposer) throws {
    let me = UUID().uuidString
    let other = UUID().uuidString
    let agent = UUID().uuidString
    let revision = UUID().uuidString
    let directory = Data("""
        {"members":[{"userID":"\(me)","email":"me@example.invalid","role":"owner"},
                    {"userID":"\(other)","email":"jun@example.invalid","role":"editor"}],
         "agents":[{"id":"\(agent)","name":"글 검토","revision":"\(revision)"}]}
        """.utf8)
    let people = try JSONDecoder().decode(CommentDirectory.self, from: directory).choices(userID: me)
    precondition(people.map(\.userID) == [me, other, agent] && people.last?.agentRevision == revision)
    composer.restore(CommentDraft(), reply: false)
    composer.setMembers(people, userID: me, local: false)
    let here = NSRange(location: NSNotFound, length: 0)
    func pick(_ prefix: String) {
        composer.input.insertText(prefix, replacementRange: here)
        precondition(composer.hasSuggestions)
        composer.pick()
    }
    composer.input.insertText("@글-검토 ", replacementRange: here)
    precondition(composer.draft.mentions.isEmpty)
    pick("@jun")
    pick("@글")
    pick("@글-검")
    let ranges = composer.draft.submittedRanges
    composer.input.insertText("한 문장으로 줄여 주세요. ", replacementRange: here)
    let draft = composer.draft
    let revisions = try draft.selectedAgents()
    precondition(draft.mentions == [other, agent] && revisions == [agent: revision])
    precondition(draft.submittedRanges?.map(\.recipient) == [0, 1, 1])
    precondition(draft.submittedRanges == ranges && composer.send.isEnabled)
    let body = draft.body.trimmingCharacters(in: .whitespacesAndNewlines)
    precondition(body == "@글-검토 @jun @글-검토 @글-검토 한 문장으로 줄여 주세요.")

    // A directory refresh must not silently consent to a new destination. Only a new pick can do so.
    var updated = people
    let replacement = UUID().uuidString
    updated[2].agentRevision = replacement
    composer.setMembers(updated, userID: me, local: false)
    guard try composer.draft.selectedAgents() == revisions else { throw SyncFailure.invalid }
    pick("@글")
    do {
        _ = try composer.draft.selectedAgents()
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
    composer.input.selectAll(nil)
    pick("@글")
    guard try composer.draft.selectedAgents() == [agent: replacement] else { throw SyncFailure.invalid }
    composer.restore(draft, reply: false)
    guard try composer.draft.selectedAgents() == revisions else { throw SyncFailure.invalid }

    let document = UUID().uuidString
    let id = UUID().uuidString
    let row = CommentSegment(rowID: UUID().uuidString, start: 0, quote: "본문", prefix: "", suffix: "")
    let anchor = CommentAnchor(segments: [row], withoutSelection: true)
    let post = CommentOperation(id: id, threadID: id, documentID: document, anchor: anchor, body: body,
                                mentions: draft.mentions, mentionRanges: draft.submittedRanges,
                                agentRevisions: revisions)
    try post.validate()
    let event = CommentEvent(operation: post, author: people[0])
    let restored = try JSONDecoder().decode(CommentEvent.self, from: JSONEncoder().encode(event))
    precondition(restored.operation == post)
    var thread = CommentThread(id: id, documentID: document, anchor: anchor, userID: me)
    try thread.apply(restored, delivery: .sent, seen: true)
    let editing = CommentDraft(message: thread.messages[0], members: updated)
    guard try editing.selectedAgents() == revisions else { throw SyncFailure.invalid }

    let replyID = UUID().uuidString
    let reply = Data("""
        {"id":"\(replyID)","threadID":"\(id)","documentID":"\(document)","body":"답변","mentions":[],
         "seq":2,"authorID":"\(agent)","authorEmail":"글 검토","isAgent":true,"createdAt":0}
        """.utf8)
    let answer = try JSONDecoder().decode(CommentEvent.self, from: reply)
    let saved = try JSONDecoder().decode(CommentEvent.self, from: JSONEncoder().encode(answer))
    try thread.apply(saved, delivery: .sent, seen: false)
    precondition(thread.unread && thread.messages.last?.isAgent == true && thread.messages.last?.authorEmail == "글 검토")

    let legacy = CommentPage(events: [], hasMore: false, supportsMentionRanges: true, supportsAgents: nil)
    do {
        _ = try legacy.submission(post)
        throw SyncFailure.invalid
    } catch WorkspaceStoreError.conflict {}
    let plain = CommentOperation(id: id, threadID: id, documentID: document, anchor: anchor, body: "기본 댓글")
    let wire = try legacy.submission(plain)
    precondition(wire.anchor?.withoutSelection == nil)
    var confirmation = CommentEvent(operation: wire, author: people[0])
    try confirmation.confirm(plain)
    precondition(confirmation.operation == plain)
}
