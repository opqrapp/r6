import Foundation

/// Only an explicit pick from the directory can notify a person or call an agent.
struct CommentMention: Equatable {
    let member: CommentMember
    let token: String

    // matches(in:) searches for literal tokens, even when one recipient has two spellings.
    func isSamePick(_ other: Self) -> Bool {
        member.userID == other.member.userID && member.agentRevision == other.member.agentRevision
            && token.utf8.elementsEqual(other.token.utf8)
    }

    static func choices(_ members: [CommentMember], excluding userID: String) -> [Self] {
        let people = members.filter { !$0.email.isEmpty && $0.userID != userID }
        let counts = Dictionary(grouping: people) { $0.email.prefix { $0 != "@" }.lowercased() }
        return people.map { member in
            let name = String(member.email.prefix { $0 != "@" })
            let unique = counts[name.lowercased()]?.count == 1 && !name.isEmpty
            // A migrated account can have a public label like "사용자 AB12CD34".
            // Keep the directory label intact and insert one word for the mention.
            let label = unique ? name : member.email
            let token = label.map { $0.isWhitespace ? "-" : $0 }
            return Self(member: member, token: "@" + String(token))
        }
    }

    // Joining or leaving can change the suggested label after a comment was sent.
    // Match full addresses first, then disambiguate short labels among the remaining recipients.
    static func restored(in body: String, mentions: [String], members: [CommentMember], excluding author: String) -> [Self] {
        let people = members.filter { mentions.contains($0.userID) }
        var labels = [Self]()
        var remaining = [CommentMember]()
        for label in choices(people, excluding: author) {
            let address = Self(member: label.member, token: "@" + label.member.email)
            if !address.matches(in: body).isEmpty {
                labels.append(address)
                // A single recipient can have both labels in one message.
                if label.token == address.token { continue }
            }
            remaining.append(label.member)
        }
        labels += choices(remaining, excluding: author)
        // An ID-only message may predate the recipient's first verified login.
        guard body.contains("@사용자") else { return labels }
        for member in people where member.userID != author && member.email.contains("@") {
            if labels.contains(where: { $0.member.userID == member.userID && !$0.matches(in: body).isEmpty }) {
                continue
            }
            for prefix in ["@사용자 ", "@사용자-"] {
                let original = Self(member: member, token: prefix + member.userID.prefix(8))
                if !original.matches(in: body).isEmpty { labels.append(original) }
            }
        }
        return labels
    }

    static func query(in text: String, selection: NSRange) -> NSRange? {
        guard selection.length == 0, let caret = Range(selection, in: text)?.lowerBound else { return nil }
        let prefix = text[..<caret]
        let start = prefix.lastIndex(where: \.isWhitespace).map { prefix.index(after: $0) } ?? prefix.startIndex
        guard start < caret, prefix[start] == "@", prefix[start...].utf8.count <= 513 else { return nil }
        return NSRange(start..<caret, in: text)
    }

    static func isToken(_ range: Range<String.Index>, in text: String) -> Bool {
        let end = range.upperBound
        guard range.lowerBound == text.startIndex || text[text.index(before: range.lowerBound)].isWhitespace,
              end == text.endIndex || text[end].isWhitespace || ".,!?…:)]}".contains(text[end])
        else { return false }
        // A departed @min.kim must not turn into a mention of @min.
        if end < text.endIndex, text[end] == ".", let next = text[text.index(after: end)...].first,
           next.isLetter || next.isNumber || "_+-".contains(next) { return false }
        return true
    }

    func matches(in text: String) -> [NSRange] {
        var ranges = [NSRange]()
        var cursor = text.startIndex
        while cursor < text.endIndex, let range = text.range(of: token, options: .literal, range: cursor..<text.endIndex) {
            cursor = range.upperBound
            guard Self.isToken(range, in: text) else { continue }
            ranges.append(NSRange(range, in: text))
        }
        return ranges
    }
}

struct CommentDraft {
    // Only a picked occurrence carries this attribute. AppKit moves it with the text and restores it on undo.
    static let mention = NSAttributedString.Key("r6.commentMention")
    let body: String
    private(set) var recipients = [CommentMention]()
    private(set) var marks = [(id: String, range: NSRange, revision: String?)]()
    private(set) var mentions = [String]()

    func selectedAgents() throws -> [String: String]? {
        var versions = [String: String]()
        for mark in marks {
            guard let revision = mark.revision else { continue }
            if let previous = versions[mark.id], previous != revision {
                throw WorkspaceIssue("설정이 바뀐 에이전트의 멘션을 모두 지우고 다시 선택해 주세요.")
            }
            versions[mark.id] = revision
        }
        return versions.isEmpty ? nil : versions
    }

    var submittedRanges: [CommentMentionRange]? {
        guard !marks.isEmpty, let first = body.rangeOfCharacter(from: .whitespacesAndNewlines.inverted) else {
            return nil
        }
        // Legacy "@사용자 AB12CD34" edits retain their original body and ID-only format.
        // A partial list of positions would drop recipients on the receiving device.
        if recipients.contains(where: { $0.token.contains(" ") }) { return nil }
        // The sender trims leading whitespace before putting the body in the outbox.
        let leading = first.lowerBound.utf16Offset(in: body)
        return marks.map { mark in
            guard let index = mentions.firstIndex(of: mark.id) else { preconditionFailure() }
            let range = NSRange(location: mark.range.location - leading, length: mark.range.length)
            return CommentMentionRange(range: range, recipient: index)
        }.sorted { $0.range.location < $1.range.location }
    }

    init(message: CommentMessage, members: [CommentMember]) {
        guard let saved = message.mentionRanges else {
            let labels = CommentMention.restored(in: message.body, mentions: message.mentions,
                                                 members: members, excluding: message.authorID)
            self.init(body: message.body, recipients: labels)
            return
        }
        self.init(body: message.body)
        let source = message.body as NSString
        for entry in saved {
            let id = message.mentions[entry.recipient]
            guard id != message.authorID, var person = members.first(where: { $0.userID == id }) else { continue }
            if person.isAgent { person.agentRevision = message.agentRevisions?[id] }
            let label = CommentMention(member: person, token: source.substring(with: entry.range))
            if !recipients.contains(where: label.isSamePick) { recipients.append(label) }
            if !mentions.contains(id) { mentions.append(id) }
            marks.append((id, entry.range, person.agentRevision))
        }
    }

    static func mark(_ range: NSRange, for id: String, revision: String? = nil, in text: NSMutableAttributedString) {
        // A short label can also be the beginning of this person's longer label.
        let token = (text.string as NSString).substring(with: range)
        text.addAttribute(mention, value: [id, token, revision ?? ""], range: range)
    }

    // Only the directory pick is a mention, even when the instruction repeats its spelling.
    init(recipient: CommentMention, text: String) {
        let member = recipient.member
        let range = NSRange(location: 0, length: recipient.token.utf16.count)
        body = recipient.token + " " + text
        recipients = [recipient]
        mentions = [member.userID]
        marks = [(member.userID, range, member.agentRevision)]
    }

    init(body: String = "", recipients: [CommentMention] = [], storage: NSAttributedString? = nil) {
        self.body = body
        for person in recipients {
            let id = person.member.userID
            let before = marks.count
            for range in person.matches(in: body) {
                if let storage {
                    var marked = NSRange()
                    let value = storage.attribute(Self.mention, at: range.location,
                                                  longestEffectiveRange: &marked, in: range)
                    let expected = [id, person.token, person.member.agentRevision ?? ""]
                    guard value as? [String] == expected, marked == range else { continue }
                }
                marks.append((id, range, person.member.agentRevision))
            }
            guard marks.count > before else { continue }
            self.recipients.append(person)
            if !mentions.contains(id) { mentions.append(id) }
        }
    }
}
