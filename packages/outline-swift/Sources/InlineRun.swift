import Foundation

struct InlineStyle: Codable, Equatable, Sendable {
    static let bold = 1
    static let italic = 2
    static let strike = 4
    static let code = 8
    static let mask = bold | italic | strike | code

    var marks: Int = 0
    var href: String?

    var isEmpty: Bool { marks == 0 && href == nil }

    var isValid: Bool {
        guard marks & ~Self.mask == 0 else { return false }
        guard let href else { return true }
        guard href.utf8.count <= 2048, Self.validCharacters(in: href),
              let url = URLComponents(string: href), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = url.host, !host.isEmpty, host != "[]",
              url.user == nil, url.password == nil, url.url != nil, let encoded = url.string,
              let range = url.rangeOfHost, Self.validCharacters(in: host) else { return false }
        if let port = url.port { return (1...65535).contains(port) }
        // An empty port and one too large for Int both appear as nil.
        return !encoded[range.upperBound...].hasPrefix(":")
    }

    // URLComponents silently escapes a stray percent sign, but the server rejects it.
    private static func validCharacters(in value: String) -> Bool {
        var scalars = value.unicodeScalars.makeIterator()
        while let scalar = scalars.next() {
            if scalar == "\\" || scalar.properties.isWhitespace || scalar.properties.generalCategory == .control {
                return false
            }
            if scalar == "%" {
                for _ in 0..<2 {
                    guard let digit = scalars.next(), digit.isASCII, digit.properties.isHexDigit else { return false }
                }
            }
        }
        return true
    }
}

/// UTF-16 offsets in one row. Gaps are plain text and ranges never overlap.
struct InlineRun: Codable, Equatable, Sendable {
    var range: NSRange
    var style: InlineStyle
}

extension Row {
    var hasValidRuns: Bool {
        guard !runs.isEmpty else { return true }
        let source = text as NSString
        var end = 0
        for run in runs {
            guard run.range.location >= end, run.range.length > 0, source.containsInlineRange(run.range),
                  !run.style.isEmpty, run.style.isValid else { return false }
            end = NSMaxRange(run.range)
        }
        return true
    }

    func styling(_ range: NSRange, _ transform: (InlineStyle) -> InlineStyle) -> [InlineRun] {
        let source = text as NSString
        guard range.length > 0, source.containsInlineRange(range) else { return runs }
        var result: [InlineRun] = []
        func visit(_ start: Int, _ end: Int, _ style: InlineStyle) {
            let left = max(start, range.location)
            let right = min(end, NSMaxRange(range))
            guard left < right else {
                result.appendRun(from: start, to: end, style)
                return
            }
            result.appendRun(from: start, to: left, style)
            result.appendRun(from: left, to: right, transform(style))
            result.appendRun(from: right, to: end, style)
        }
        var offset = 0
        for run in runs {
            visit(offset, run.range.location, InlineStyle())
            offset = NSMaxRange(run.range)
            visit(run.range.location, offset, run.style)
        }
        visit(offset, source.length, InlineStyle())
        return result
    }
}

extension Array where Element == InlineRun {
    mutating func appendRun(from start: Int, to end: Int, _ style: InlineStyle) {
        guard start < end, !style.isEmpty else { return }
        assert(start >= 0 && (last.map { NSMaxRange($0.range) <= start } ?? true))
        if let last, last.style == style, NSMaxRange(last.range) == start {
            self[index(before: endIndex)].range.length = end - last.range.location
        } else {
            append(InlineRun(range: NSRange(location: start, length: end - start), style: style))
        }
    }
}

extension NSString {
    func containsInlineRange(_ range: NSRange) -> Bool {
        func boundary(_ offset: Int) -> Bool {
            offset == length || !CFStringIsSurrogateLowCharacter(character(at: offset))
        }
        return range.location >= 0 && range.length >= 0 && range.length <= length - range.location
            && boundary(range.location) && boundary(NSMaxRange(range))
    }
}
