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
