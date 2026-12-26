import Foundation

// One segment per selected row. Row separators and hidden rows never enter a quote.
struct CommentAnchor: Codable, Equatable, Sendable {
    static let maxSegments = 64
    static let maxBytes = 16 << 10

    let segments: [CommentSegment]

    var quote: String { segments.map(\.quote).joined(separator: "\n") }

    var isValid: Bool {
        guard (1...Self.maxSegments).contains(segments.count) else { return false }
        var remaining = Self.maxBytes
        var seen = Set<String>()
        for part in segments {
            guard part.isValid, seen.insert(part.rowID).inserted, part.quote.utf8.count <= remaining else {
                return false
            }
            remaining -= part.quote.utf8.count
        }
        return true
    }
}

struct CommentSegment: Codable, Equatable, Sendable {
    private static let contextBytes = 128
    private static let contextCharacters = 16

    let rowID: String
    let start: Int // UTF-16 in the workspace row. Each attachment occupies one unit.
    let quote: String
    let prefix: String
    let suffix: String

    fileprivate var isValid: Bool {
        UUID(uuidString: rowID)?.uuidString == rowID && (0...(64 << 20)).contains(start)
            && !quote.isEmpty && quote.utf8.count <= CommentAnchor.maxBytes
            && prefix.utf8.count <= Self.contextBytes && suffix.utf8.count <= Self.contextBytes
            && [quote, prefix, suffix].allSatisfy { part in
                part.unicodeScalars.allSatisfy {
                    $0 == "\n" || $0 == "\t" || $0.properties.generalCategory != .control
                }
            }
    }

    static func capture(rowID: String, text: String, range: NSRange) -> Self? {
        guard let selected = characterRange(range, in: text) else { return nil }
        var before = text[..<selected.lowerBound].suffix(contextCharacters)
        var after = text[selected.upperBound...].prefix(contextCharacters)
        while before.utf8.count > contextBytes { before.removeFirst() }
        while after.utf8.count > contextBytes { after.removeLast() }
        return Self(rowID: rowID, start: range.location, quote: String(text[selected]),
                    prefix: String(before), suffix: String(after))
    }

    func range(in text: String) -> NSRange? {
        guard isValid, let result = match(in: text), Self.characterRange(result, in: text) != nil else { return nil }
        return result
    }

    private static func characterRange(_ range: NSRange, in text: String) -> Range<String.Index>? {
        guard let selected = Range(range, in: text), !selected.isEmpty,
              selected.lowerBound.samePosition(in: text) != nil,
              selected.upperBound.samePosition(in: text) != nil else { return nil }
        return selected
    }

    // When one end is cut off, require the quote and some literal context
    // on the shortened side. A bare surviving copy is ambiguous.
    private func trimmedMatch(in source: NSString, context: NSString, original: NSRange) -> NSRange? {
        guard original.location >= 0, NSMaxRange(original) > source.length else { return nil }
        let length = quote.utf16.count
        if start + length < source.length,
           context.range(of: source.substring(from: original.location), options: [.anchored, .literal]).location == 0 {
            return NSRange(location: start, length: length)
        }
        let trailing = length + suffix.utf16.count
        guard original.location == 0, source.length > trailing,
              context.range(of: source as String, options: [.backwards, .anchored, .literal]).location != NSNotFound
        else { return nil }
        return NSRange(location: source.length - trailing, length: length)
    }

    private func anchored(_ snippet: String, in source: NSString, at offset: Int) -> NSRange? {
        guard (0...source.length).contains(offset) else { return nil }
        if snippet.isEmpty { return NSRange(location: offset, length: 0) }
        let tail = NSRange(location: offset, length: source.length - offset)
        let match = source.range(of: snippet, options: .anchored, range: tail)
        return match.location == offset ? match : nil
    }

    // The live row may spell the same Korean syllable with a different number of UTF-16 units.
    private func quoteRange(_ match: NSRange, in text: String, left: String = "", right: String = "") -> NSRange? {
        guard let range = Self.characterRange(match, in: text) else { return nil }
        let selected = text[range].dropFirst(left.count).dropLast(right.count)
        guard selected == quote else { return nil }
        return NSRange(selected.startIndex..<selected.endIndex, in: text)
    }

    // Capture stops before a whole character that would exceed the byte budget.
    private func fullSuffix(in source: NSString, endingAt end: Int) -> Bool {
        if suffix.count == Self.contextCharacters || suffix.utf8.count == Self.contextBytes { return true }
        guard !suffix.isEmpty, end < source.length else { return false }
        let next = source.rangeOfComposedCharacterSequence(at: end)
        guard next.location == end else { return false }
        let character = source.substring(with: next)
        let remaining = Self.contextBytes - suffix.utf8.count
        if character.utf8.count > remaining { return true }
        // If the matched suffix was recomposed, the next syllable may have shrunk too.
        let text = source as String
        guard character.decomposedStringWithCanonicalMapping.utf8.count > remaining,
              let range = Range(next, in: text) else { return false }
        return text[..<range.lowerBound].suffix(suffix.count).utf8.count < suffix.utf8.count
    }

    // A preceding edit may have moved the gap left by a deletion. Short,
    // repeated fragments alone cannot distinguish that from ordinary typing.
    private func shiftedDeletion(in source: NSString, original: NSString, unique: (String) -> NSRange?) -> Bool {
        guard !prefix.isEmpty, !suffix.isEmpty else { return false }
        let joined = prefix + suffix
        guard original.range(of: joined).location == NSNotFound,
              let gap = unique(joined) else { return false }
        // A shifted neighbour can put another copy of the quote at the old offset.
        if let kept = anchored(quote, in: source, at: start), NSIntersectionRange(kept, gap).length == 0 {
            return false
        }
        let end = NSMaxRange(gap)
        // The gap is unique even if the suffix overlaps itself. Allow a pasted copy before an intact quote.
        if fullSuffix(in: source, endingAt: end) { return anchored(quote + suffix, in: source, at: end) == nil }
        return start > prefix.utf16.count && end == source.length && unique(prefix) != nil
    }

    private func match(in text: String) -> NSRange? {
        let source = text as NSString
        let left = prefix.utf16.count
        let full = prefix + quote + suffix
        let original = NSRange(location: start - left, length: full.utf16.count)
        if let match = anchored(full, in: source, at: original.location),
           let kept = quoteRange(match, in: text, left: prefix, right: suffix) {
            return kept
        }

        if let kept = trimmedMatch(in: source, context: full as NSString, original: original) { return kept }

        // A distant copy can share all captured context. If the original neighbours
        // now touch at the old offset, don't move this comment to that copy.
        if !prefix.isEmpty || start == 0,
           let preceding = anchored(prefix, in: source, at: original.location) {
            let offset = NSMaxRange(preceding)
            // A short suffix must reach the row end, or an inserted space could look like a deletion.
            // Pasting the captured suffix before an intact quote also joins the two neighbours.
            if let gap = anchored(suffix, in: source, at: offset),
               NSMaxRange(gap) == source.length || fullSuffix(in: source, endingAt: NSMaxRange(gap)),
               anchored(quote, in: source, at: offset) == nil,
               anchored(suffix + quote + suffix, in: source, at: offset) == nil { return nil }
        }

        // NSString may also find part of a joined emoji. Count only whole Characters
        // in the live row and the captured context, including overlapping matches.
        func unique(_ snippet: String) -> NSRange? {
            guard let first = text.range(of: snippet),
                  first == text.range(of: snippet, options: .backwards),
                  full.range(of: snippet) == full.range(of: snippet, options: .backwards) else { return nil }
            return NSRange(first, in: text)
        }

        if let match = unique(full) {
            return quoteRange(match, in: text, left: prefix, right: suffix)
        }
        if shiftedDeletion(in: source, original: full as NSString, unique: unique) { return nil }
        let before = prefix.isEmpty ? nil : unique(prefix + quote).flatMap { quoteRange($0, in: text, left: prefix) }
        let after = suffix.isEmpty ? nil : unique(quote + suffix).flatMap { quoteRange($0, in: text, right: suffix) }
        if let before, let after, before != after { return nil }
        if let match = before ?? after { return match }

        // A small edit inside the quote may leave both boundaries intact. An empty
        // gap means deletion, even when another copy of the quote survives elsewhere.
        let lower = prefix.isEmpty ? 0 : unique(prefix).map(NSMaxRange)
        let upper = suffix.isEmpty ? source.length : unique(suffix)?.location
        if let lower, let upper, lower <= upper {
            guard lower < upper else { return nil }
            let candidate = NSRange(location: lower, length: upper - lower)
            if candidate.length <= CommentAnchor.maxBytes,
               source.range(of: quote, options: [], range: candidate).location == NSNotFound,
               let range = Range(candidate, in: text),
               quote.count > 1, let first = quote.first, let last = quote.last,
               text[range].first == first, text[range].last == last {
                return candidate
            }
        }
        return unique(quote)
    }
}
