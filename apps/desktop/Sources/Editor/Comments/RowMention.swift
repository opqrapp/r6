import Foundation

extension CommentAnchor {
    var mentionSegment: CommentSegment? {
        guard let range = rowMention, segments.count == 1, let row = segments.first,
              withoutSelection != true, emptyRow != true, row.start == 0, row.prefix.isEmpty, row.suffix.isEmpty,
              range.location >= 0, (2...513).contains(range.length),
              range.location <= row.quote.utf16.count - range.length,
              var tag = CommentSegment.capture(rowID: row.rowID, text: row.quote, range: range),
              tag.quote.hasPrefix("@"), !tag.quote.contains(where: { $0.isWhitespace || $0 == "\u{200B}" })
        else { return nil }
        tag.isRowMention = true
        return tag
    }

    /// The same original quote can contain several identical names. Track the selected occurrence.
    var displayAnchor: CommentAnchor {
        guard let tag = mentionSegment else { return self }
        return CommentAnchor(segments: [tag])
    }
}

extension CommentMention {
    // Only an unambiguous name may reopen an unsent prompt. A directory pick is still
    // required for assignments, even when someone pastes a matching name.
    static func uniqueAgents(in choices: [Self]) -> [Self] {
        let names = Dictionary(grouping: choices, by: \.token)
        return choices.filter { $0.member.isAgent && names[$0.token]?.count == 1 }
    }

    func rowAnchor(rowID: String, text: String, range: NSRange) -> CommentAnchor? {
        let part = CommentSegment(rowID: rowID, start: 0, quote: text, prefix: "", suffix: "")
        let anchor = CommentAnchor(segments: [part], rowMention: range)
        guard anchor.isValid, anchor.mentionSegment?.quote.utf8.elementsEqual(token.utf8) == true else { return nil }
        return anchor
    }
}
