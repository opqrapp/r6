import Foundation

/// A notification goes only to a person explicitly picked from the member list.
struct CommentMention: Equatable {
    let member: CommentMember
    let token: String

    static func choices(_ members: [CommentMember], excluding userID: String) -> [Self] {
        let people = members.filter { !$0.email.isEmpty && $0.userID != userID }
        let counts = Dictionary(grouping: people) { $0.email.prefix { $0 != "@" }.lowercased() }
        return people.map { member in
            let name = String(member.email.prefix { $0 != "@" })
            let unique = counts[name.lowercased()]?.count == 1 && !name.isEmpty
            return Self(member: member, token: "@" + (unique ? name : member.email))
        }
    }

    static func query(in text: String, selection: NSRange) -> NSRange? {
        guard selection.length == 0, let caret = Range(selection, in: text)?.lowerBound else { return nil }
        let prefix = text[..<caret]
        let start = prefix.lastIndex(where: \.isWhitespace).map { prefix.index(after: $0) } ?? prefix.startIndex
        guard start < caret, prefix[start] == "@", prefix[start...].utf8.count <= 513 else { return nil }
        return NSRange(start..<caret, in: text)
    }

    func matches(in text: String) -> [NSRange] {
        var ranges = [NSRange]()
        var cursor = text.startIndex
        while cursor < text.endIndex, let range = text.range(of: token, options: .literal, range: cursor..<text.endIndex) {
            cursor = range.upperBound
            guard range.lowerBound == text.startIndex || text[text.index(before: range.lowerBound)].isWhitespace,
                  cursor == text.endIndex || text[cursor].isWhitespace || ".,!?…:)]}".contains(text[cursor])
            else { continue }
            ranges.append(NSRange(range, in: text))
        }
        return ranges
    }
}

struct CommentDraft {
    var body = ""
    var recipients = [CommentMention]()

    var mentions: [String] {
        recipients.compactMap { $0.matches(in: body).isEmpty ? nil : $0.member.userID }
    }

    mutating func include(_ person: CommentMention) {
        recipients.removeAll { $0.member.userID == person.member.userID || $0.token == person.token }
        recipients.append(person)
    }
}
