import Foundation
import SwiftHighlight

// A snapshot is immutable so a cancelled edit can never change the next edit's starting state.
struct CodeAnalysis: Sendable {
    struct Line: Sendable {
        let text: String
        let end: LineState
        let tokens: [CodeToken]
    }

    let lines: [Line]
    let changed: Range<Int>
    let changedRange: NSRange

    // Bound both analysis memory and the number of TextKit operations on a full redraw.
    static let maxLength = 131_072
    static let maxTokens = 32_768

    @concurrent
    static func analyze(_ text: String, language id: String, previous: CodeAnalysis?) async -> CodeAnalysis? {
        analyzeBlock(text, language: id, previous: previous)
    }

    static func analyzeBlock(_ text: String, language id: String, previous: CodeAnalysis?) -> CodeAnalysis? {
        guard !Task.isCancelled, text.utf16.count <= maxLength,
              let language = CodeSyntax.language(id) else { return nil }
        let parts = text.components(separatedBy: "\u{2028}")
        let old = previous?.lines ?? []
        var first = 0
        var offset = 0
        while first < min(parts.count, old.count),
              parts[first].utf8.elementsEqual(old[first].text.utf8) {
            offset += parts[first].utf16.count + 1
            first += 1
        }
        var tail = 0
        while tail < min(parts.count, old.count) - first,
              parts[parts.count - tail - 1].utf8.elementsEqual(old[old.count - tail - 1].text.utf8) {
            tail += 1
        }

        let initial = LineState(language: language)
        let tokenizer = LineTokenizer(language: language, state: first == 0 ? initial : old[first - 1].end)
        var lines = Array(old.prefix(first))
        var length = 0
        var count = lines.reduce(0) { $0 + $1.tokens.count }
        for index in first..<parts.count {
            guard !Task.isCancelled else { return nil }
            // A shared suffix stays valid once its incoming string/comment state matches.
            if index >= parts.count - tail {
                let match = old.count - (parts.count - index)
                let prior = match == 0 ? initial : old[match - 1].end
                if tokenizer.state == prior { break }
            }
            let part = parts[index]
            let tokens = CodeSyntax.tokens(tokenizer.tokenize(part), in: part)
            length += part.utf16.count + (index == first ? 0 : 1)
            count += tokens.count
            guard count <= maxTokens else { return nil }
            lines.append(Line(text: part, end: tokenizer.state, tokens: tokens))
        }
        let changed = first..<lines.count
        let suffix = old.suffix(parts.count - lines.count)
        count += suffix.reduce(0) { $0 + $1.tokens.count }
        guard count <= maxTokens, !Task.isCancelled else { return nil }
        lines.append(contentsOf: suffix)
        assert(lines.count == parts.count)
        let range = NSRange(location: min(offset, text.utf16.count), length: length)
        assert(NSMaxRange(range) <= text.utf16.count)
        return CodeAnalysis(lines: lines, changed: changed, changedRange: range)
    }
}
