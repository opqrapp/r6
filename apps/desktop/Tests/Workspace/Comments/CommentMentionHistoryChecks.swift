import AppKit

@MainActor
func checkMentionHistory(_ composer: CommentComposer) {
    let me = UUID().uuidString
    let first = CommentMember(userID: UUID().uuidString, email: "min@a.example.invalid")
    let second = CommentMember(userID: UUID().uuidString, email: "min@b.example.invalid")
    let input = composer.input
    let here = NSRange(location: NSNotFound, length: 0)
    func pick(_ query: String, in members: [CommentMember]) {
        composer.setMembers(members, userID: me, local: false)
        input.insertText(query, replacementRange: here)
        precondition(composer.hasSuggestions)
        composer.pick()
    }

    // Joining changes the suggested token. Keep both picks but notify the account only once.
    composer.restore(CommentDraft(), reply: true)
    pick("@min", in: [first])
    pick("@min@a", in: [second, first])
    let both = composer.draft
    precondition(both.body == "@min @min@a.example.invalid ")
    precondition(both.mentions == [first.userID] && both.marks.map(\.range.location) == [0, 5])
    composer.restore(both, reply: true)
    input.insertText("", replacementRange: NSRange(location: 5, length: both.body.utf16.count - 5))
    precondition(composer.draft.mentions == [first.userID])
    input.undoManager?.undo()
    precondition(composer.draft.marks.count == 2 && composer.draft.mentions == [first.userID])
    input.undoManager?.redo()
    precondition(composer.draft.mentions == [first.userID] && input.string == "@min ")

    // A paste at the beginning must not inherit the next character's mention.
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    input.setSelectedRange(NSRange(location: 0, length: 0))
    let pasted = board.setString("@min ", forType: .string) && input.readSelection(from: board, type: .string)
    precondition(pasted)
    precondition(input.string == "@min @min " && composer.draft.marks.map(\.range.location) == [5])
    input.insertText("", replacementRange: NSRange(location: 5, length: 5))
    precondition(input.string == "@min " && composer.draft.mentions.isEmpty)

    composer.restore(CommentDraft(), reply: true)
    pick("@min", in: [first])
    pick("@min", in: [second])
    precondition(composer.draft.mentions == [first.userID, second.userID])
    input.insertText("", replacementRange: NSRange(location: 0, length: 5))
    precondition(composer.draft.mentions == [second.userID])
    input.insertText("i", replacementRange: NSRange(location: 2, length: 1))
    precondition(input.string == "@min " && composer.draft.mentions.isEmpty)

    // A period ends a short mention, but the longer selection owns the entire label.
    composer.restore(CommentDraft(), reply: true)
    pick("@min", in: [first])
    let renamed = CommentMember(userID: first.userID, email: "min.kim@a.example.invalid")
    pick("@min.kim", in: [renamed])
    precondition(composer.draft.marks.map(\.range.length) == [4, 8])
    input.insertText("", replacementRange: NSRange(location: 9, length: 4))
    precondition(input.string == "@min @min " && composer.draft.marks.map(\.range.location) == [0])

    // A directory change must not remove a sent mention or add the new namesake.
    func sent(_ body: String, to ids: [String], members: [CommentMember]) -> CommentDraft {
        let recipients = CommentMention.restored(in: body, mentions: ids, members: members, excluding: me)
        return CommentDraft(body: body, recipients: recipients)
    }
    let joined = sent("@min 확인", to: [first.userID], members: [second, first])
    precondition(joined.mentions == [first.userID])
    let address = "@" + first.email
    let left = sent(address + " 확인", to: [first.userID], members: [first])
    precondition(left.mentions == [first.userID])
    precondition(sent("@min 확인", to: [first.userID], members: [second]).mentions.isEmpty)
    let repeated = sent(both.body, to: [first.userID], members: [second, first])
    precondition(repeated.marks.map(\.range.location).sorted() == [0, 5])
    let long = CommentMember(userID: UUID().uuidString, email: "min.kim@b.example.invalid")
    let dotted = sent("@min. @min.kim", to: [first.userID, long.userID], members: [long, first])
    precondition(dotted.marks.map(\.range.length).sorted() == [4, 8])
    composer.restore(dotted, reply: false, editing: true)
    precondition(Set(composer.draft.mentions) == [first.userID, long.userID])
    let departed = sent(address + " @min.kim", to: [first.userID, long.userID], members: [second, first])
    precondition(departed.marks.map(\.range.length) == [address.utf16.count])
    composer.restore(departed, reply: false, editing: true)
    input.insertText("", replacementRange: NSRange(location: 0, length: (address + " ").utf16.count))
    precondition(input.string == "@min.kim" && composer.draft.mentions.isEmpty)

    let mixed = sent("@min @min@b.example.invalid", to: [first.userID, second.userID], members: [second, first])
    precondition(Set(mixed.mentions) == [first.userID, second.userID])
    composer.restore(mixed, reply: false, editing: true)
    input.insertText("", replacementRange: NSRange(location: 0, length: 5))
    precondition(composer.draft.mentions == [second.userID])
    input.undoManager?.undo()
    precondition(Set(composer.draft.mentions) == [first.userID, second.userID])
}

@MainActor
func checkSentMentionSelection(_ composer: CommentComposer) throws {
    let me = CommentMember(userID: UUID().uuidString, email: "author@example.invalid")
    let person = CommentMember(userID: UUID().uuidString, email: "min@example.invalid")
    let id = UUID().uuidString
    let doc = UUID().uuidString
    let segment = CommentSegment(rowID: UUID().uuidString, start: 0, quote: "안건", prefix: "", suffix: "")
    let anchor = CommentAnchor(segments: [segment])
    let members = CommentMention.choices([person], excluding: me.userID)
    try checkMigratedMention(composer, me: me, document: doc)
    try checkMentionNormalization(composer, me: me, document: doc, anchor: anchor)
    for start in [3, 8] {
        let input = NSMutableAttributedString(string: "  📝 @min @min ")
        CommentDraft.mark(NSRange(location: start + 2, length: 4), for: person.userID, in: input)
        let draft = CommentDraft(body: input.string, recipients: members, storage: input)
        let operation = CommentOperation(id: id, threadID: id, documentID: doc, anchor: anchor,
                                         body: draft.body.trimmingCharacters(in: .whitespacesAndNewlines),
                                         mentions: draft.mentions, mentionRanges: draft.submittedRanges)
        try operation.validate()
        let event = CommentEvent(operation: operation, author: me)
        let restored = try JSONDecoder().decode(CommentEvent.self, from: JSONEncoder().encode(event))
        var thread = CommentThread(id: id, documentID: doc, anchor: anchor, userID: person.userID)
        try thread.apply(restored, delivery: .sent, seen: false)
        let edit = CommentDraft(message: thread.messages[0], members: [person])
        precondition(edit.marks.map(\.range.location) == [start])
        let drafts = CommentDrafts(composer: composer)
        drafts.visit(workspace: UUID().uuidString, document: doc)
        drafts.show(.edit(thread: id, message: id), initial: edit)
        precondition(!drafts.hasChanges(composer.draft))
        composer.input.insertText("@min", replacementRange: NSRange(location: start, length: 4))
        precondition(composer.draft.body == edit.body && drafts.hasChanges(composer.draft))
        composer.restore(edit, reply: false, editing: true)
        composer.input.insertText("", replacementRange: NSRange(location: start, length: 4))
        precondition(composer.draft.mentions.isEmpty && composer.draft.submittedRanges == nil)
        composer.input.undoManager?.undo()
        precondition(composer.draft.submittedRanges == operation.mentionRanges)

        // A legacy server echoes the submitted body and recipient, without the optional ranges.
        var legacy = operation
        legacy.mentionRanges = nil
        var echo = CommentEvent(operation: legacy, author: me)
        try echo.confirm(operation)
        precondition(echo.operation.mentionRanges == operation.mentionRanges)
        var different = operation
        different.mentionRanges = [CommentMentionRange(range: NSRange(location: 11 - start, length: 4), recipient: 0)]
        do {
            try echo.confirm(different)
            throw WorkspaceIssue("같은 댓글의 다른 멘션 위치를 승인했습니다.")
        } catch SyncFailure.invalid {}
    }
}

@MainActor
private func checkMigratedMention(_ composer: CommentComposer, me: CommentMember, document: String) throws {
    let id = UUID().uuidString
    let person = CommentMember(userID: id, email: "사용자 " + id.prefix(8))
    composer.restore(CommentDraft(), reply: true)
    composer.setMembers([person], userID: me.userID, local: false)
    composer.input.insertText("🌐 @사용자", replacementRange: NSRange(location: NSNotFound, length: 0))
    precondition(composer.hasSuggestions)
    composer.pick()
    let picked = composer.draft
    precondition(picked.body == "🌐 @사용자-" + id.prefix(8) + " ")
    precondition(picked.submittedRanges?.map(\.range) == [NSRange(location: 3, length: 13)])

    let oldBody = "안녕 @" + person.email + " 메모"
    let labels = CommentMention.restored(in: oldBody, mentions: [id], members: [person], excluding: me.userID)
    let existing = CommentDraft(body: oldBody, recipients: labels)
    precondition(existing.submittedRanges == nil && existing.body == oldBody)
    let verified = CommentMember(userID: id, email: "verified@example.invalid")
    let unrelated = "@사용자 다름"
    let missing = CommentMention.restored(in: unrelated, mentions: [id], members: [verified], excluding: me.userID)
    precondition(CommentDraft(body: unrelated, recipients: missing).mentions.isEmpty)
    for draft in [picked, existing] {
        precondition(draft.mentions == [id])
        let recovered = CommentMention.restored(in: draft.body, mentions: [id], members: [verified],
                                                excluding: me.userID)
        let restored = CommentDraft(body: draft.body, recipients: recovered)
        precondition(restored.mentions == [id] && restored.submittedRanges == draft.submittedRanges)
        let reply = CommentOperation(id: UUID().uuidString, threadID: UUID().uuidString, documentID: document,
                                     body: draft.body.trimmingCharacters(in: .whitespacesAndNewlines),
                                     mentions: draft.mentions, mentionRanges: draft.submittedRanges)
        try reply.validate()
    }
}

@MainActor
private func checkMentionNormalization(_ composer: CommentComposer, me: CommentMember,
                                       document: String, anchor: CommentAnchor) throws {
    let name = "가é"
    let alternate = name.decomposedStringWithCanonicalMapping
    let recipient = UUID().uuidString
    let first = CommentMember(userID: recipient, email: name + "@example.invalid", role: .viewer)
    for role in [CollaborationRole.editor, .viewer] {
        let second = CommentMember(userID: recipient, email: alternate + "@example.invalid", role: role)
        composer.restore(CommentDraft(), reply: false)
        for person in [first, second] {
            composer.setMembers([person], userID: me.userID, local: false)
            composer.input.insertText("@가", replacementRange: NSRange(location: NSNotFound, length: 0))
            precondition(composer.hasSuggestions)
            composer.pick()
        }
        let draft = composer.draft
        precondition(draft.body.utf8.elementsEqual("@\(name) @\(alternate) ".utf8))
        precondition(draft.mentions == [recipient] && draft.marks.count == 2)
        let id = UUID().uuidString
        let post = CommentOperation(id: id, threadID: id, documentID: document, anchor: anchor,
                                    body: draft.body.trimmingCharacters(in: .whitespacesAndNewlines),
                                    mentions: draft.mentions, mentionRanges: draft.submittedRanges)
        try post.validate()
        var thread = CommentThread(id: id, documentID: document, anchor: anchor, userID: me.userID)
        try thread.apply(CommentEvent(operation: post, author: me), delivery: .sent, seen: true)
        let edit = CommentDraft(message: thread.messages[0], members: [second])
        composer.restore(edit, reply: false, editing: true)
        precondition(composer.draft.submittedRanges == post.mentionRanges)
        composer.input.insertText("", replacementRange: NSRange(location: 0, length: "@가é ".utf16.count))
        precondition(composer.draft.mentions == [recipient])
    }
}
