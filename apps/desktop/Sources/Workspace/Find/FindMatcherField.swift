import Foundation

/// A folded search key with a mapping to the editor's original UTF-16 offsets.
struct FindField {
    private let source: NSString
    private let offsets: [Int]?
    let key: NSString
    let title: NSRange

    init(_ text: String, matchCase: Bool) {
        let normalized = text.precomposedStringWithCanonicalMapping
        source = text as NSString
        key = (matchCase ? normalized : normalized.lowercased()) as NSString
        title = NSRange(0..<min(key.length, key.rangeOfCharacter(from: .newlines).location))
        if source.length == key.length && text.utf8.elementsEqual(normalized.utf8) {
            offsets = nil
            return
        }
        // NFC may contract decomposed Hangul. Lowercasing may expand a single letter.
        var mapping: [Int] = []
        mapping.reserveCapacity(key.length)
        var offset = 0
        for character in text {
            let segment = String(character).precomposedStringWithCanonicalMapping
            let count = (matchCase ? segment : segment.lowercased()).utf16.count
            mapping.append(contentsOf: repeatElement(offset, count: count))
            offset += character.utf16.count
        }
        assert(mapping.count == key.length && offset == source.length)
        offsets = mapping
    }

    func highlight(_ range: NSRange) -> NSRange {
        assert(range.length > 0 && range.upperBound <= key.length)
        let start = offsets?[range.location] ?? range.location
        let last = range.upperBound - 1
        let end = offsets?[last] ?? last
        return source.rangeOfComposedCharacterSequences(for: NSRange(start...end))
    }

    func startsWord(at offset: Int) -> Bool {
        let index = offsets?[offset] ?? offset
        guard let previous = scalar(in: source, at: index - 1), isWordScalar(previous) else { return true }
        return previous.properties.generalCategory == .lowercaseLetter &&
            scalar(in: source, at: index)?.properties.generalCategory == .uppercaseLetter
    }

    func isWord(_ range: NSRange) -> Bool {
        for offset in [range.location - 1, range.upperBound] {
            guard let neighbor = scalar(in: key, at: offset) else { continue }
            if isWordScalar(neighbor) || neighbor.properties.generalCategory == .connectorPunctuation { return false }
        }
        return true
    }

    private func scalar(in value: NSString, at index: Int) -> Unicode.Scalar? {
        guard index >= 0 && index < value.length else { return nil }
        let unit = value.character(at: index)
        if let scalar = Unicode.Scalar(unit) { return scalar }
        let start = UTF16.isLeadSurrogate(unit) ? index : index - 1
        return value.substring(with: NSRange(location: start, length: 2)).unicodeScalars.first
    }

    private func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .nonspacingMark, .spacingMark, .enclosingMark, .decimalNumber, .letterNumber, .otherNumber:
            true
        default:
            false
        }
    }
}
