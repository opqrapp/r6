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

    // A preceding edit may have moved the gap left by a deletion. Short,
    // repeated fragments alone cannot distinguish that from ordinary typing.
    private func shiftedDeletion(in source: NSString, original: NSString, unique: (String) -> NSRange?) -> Bool {
        guard !prefix.isEmpty, !suffix.isEmpty else { return false }
        let position = NSRange(location: start, length: quote.utf16.count)
        if NSMaxRange(position) <= source.length,
           source.compare(quote, options: .literal, range: position) == .orderedSame { return false }
        let joined = prefix + suffix
        guard original.range(of: joined, options: .literal).location == NSNotFound,
              let gap = unique(joined) else { return false }
        if suffix.count == Self.contextCharacters, unique(suffix) != nil { return true }
        return start > prefix.utf16.count && NSMaxRange(gap) == source.length && unique(prefix) != nil
    }

    // Literal comparisons keep UTF-16 offsets exact, including decomposed Korean.
    private func match(in text: String) -> NSRange? {
        let source = text as NSString
        let left = prefix.utf16.count
        let length = quote.utf16.count
        let full = prefix + quote + suffix
        let original = NSRange(location: start - left, length: full.utf16.count)
        if original.location >= 0, NSMaxRange(original) <= source.length,
           source.compare(full, options: .literal, range: original) == .orderedSame {
            return NSRange(location: start, length: length)
        }

        if let kept = trimmedMatch(in: source, context: full as NSString, original: original) { return kept }

        // A distant copy can share all captured context. If the original neighbours
        // now touch at the old offset, don't move this comment to that copy.
        if original.location >= 0, start <= source.length, !prefix.isEmpty || start == 0,
           source.compare(prefix, options: .literal,
                          range: NSRange(location: original.location, length: left)) == .orderedSame {
            let tail = NSRange(location: start, length: source.length - start)
            func starts(with text: String) -> Bool {
                source.range(of: text, options: [.literal, .anchored], range: tail).location == start
            }
            // A short suffix must reach the row end, or an inserted space could look like a deletion.
            let fits = suffix.count == Self.contextCharacters || tail.length == suffix.utf16.count
            // Pasting the captured suffix before an intact quote also joins the two neighbours.
            if fits, suffix.isEmpty || starts(with: suffix), !starts(with: quote),
               !starts(with: suffix + quote + suffix) { return nil }
        }

        func unique(_ snippet: String) -> NSRange? {
            let first = source.range(of: snippet, options: .literal)
            guard first.location != NSNotFound,
                  first == source.range(of: snippet, options: [.backwards, .literal]) else { return nil }
            // Deleting one of two identical phrases can make the wrong one unique.
            let previous = full as NSString
            guard previous.range(of: snippet, options: .literal)
                    == previous.range(of: snippet, options: [.backwards, .literal]) else { return nil }
            return first
        }

        if let match = unique(full) {
            return NSRange(location: match.location + left, length: length)
        }
        if shiftedDeletion(in: source, original: full as NSString, unique: unique) { return nil }
        let before = prefix.isEmpty ? nil : unique(prefix + quote)
        let after = suffix.isEmpty ? nil : unique(quote + suffix)
        if let before {
            let position = before.location + left
            if let after, after.location != position { return nil }
            return NSRange(location: position, length: length)
        }
        if let after { return NSRange(location: after.location, length: length) }

        // A small edit inside the quote may leave both boundaries intact. An empty
        // gap means deletion, even when another copy of the quote survives elsewhere.
        let lower = prefix.isEmpty ? 0 : unique(prefix).map(NSMaxRange)
        let upper = suffix.isEmpty ? source.length : unique(suffix)?.location
        if let lower, let upper, lower <= upper {
            guard lower < upper else { return nil }
            let candidate = NSRange(location: lower, length: upper - lower)
            if candidate.length <= CommentAnchor.maxBytes,
               source.range(of: quote, options: .literal, range: candidate).location == NSNotFound,
               let range = Range(candidate, in: text),
               quote.count > 1, let first = quote.first, let last = quote.last,
               text[range].first == first, text[range].last == last {
                return candidate
            }
        }
        return unique(quote)
    }
}
