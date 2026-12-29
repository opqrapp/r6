import Foundation

/// Display-only links, in UTF-16 offsets relative to the source row.
struct DetectedWebLink: Equatable {
    let range: NSRange
    let href: String

    // Skip embedded addresses, including a www. inside mail or another scheme.
    // Both workspace tokens and TextKit attachments terminate the candidate.
    private static let prefix = #"(?:https?://|www\.)"#
    private static let boundary = #"\s\uE000-\uF8FF\uFFFC<>"`“”‘’「」『』《》〈〉（）。，、！？；：…"#
    private static let candidates = try? NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}\p{M}\p{Pc}@./\\-])(?<!mailto:)\#(prefix)"# +
                 #"[^\#(boundary)]+?(?=$|[\#(boundary)]|[,;]\#(prefix))"#,
        options: .caseInsensitive
    )

    static func mayContainLink(_ text: String) -> Bool {
        let bytes = text.utf8
        guard bytes.count >= "www.a.co".utf8.count else { return false }
        if bytes.contains(UInt8(ascii: ":")) && text.contains("://") { return true }
        guard bytes.contains(UInt8(ascii: ".")) else { return false }
        if bytes.contains(UInt8(ascii: "W")) { return text.range(of: "www.", options: .caseInsensitive) != nil }
        return bytes.contains(UInt8(ascii: "w")) && text.contains("www.")
    }

    static func detect(in text: String, excluding runs: [InlineRun] = []) -> [DetectedWebLink] {
        display(in: text, excluding: runs, typingAt: nil).links
    }

    // A preview has no destination. It only bridges a partially typed extension
    // of an otherwise valid address, such as the last two characters in .co.k.
    static func display(in text: String, excluding runs: [InlineRun] = [], typingAt caret: Int?)
        -> (links: [DetectedWebLink], preview: NSRange?) {
        guard mayContainLink(text) else { return ([], nil) }
        guard let candidates else { preconditionFailure("Invalid web link pattern") }
        let source = text as NSString
        var links: [DetectedWebLink] = []
        var preview: NSRange?
        var remaining = runs[...]
        candidates.enumerateMatches(in: text, range: NSRange(0..<source.length)) { match, _, _ in
            guard let match, match.range.length <= 2048 else { return }
            let (address, token) = trim(source.substring(with: match.range))
            let range = NSRange(location: match.range.location, length: address.utf16.count)
            let span = NSRange(location: range.location, length: token.utf16.count)
            var typing = caret == NSMaxRange(span)
            remaining = remaining.drop(while: { NSMaxRange($0.range) <= range.location })
            for run in remaining {
                if run.range.location >= NSMaxRange(span) { break }
                if run.style.href != nil || run.style.marks & (InlineStyle.code | InlineStyle.noAutoLink) != 0 {
                    if run.range.location < NSMaxRange(range) { return }
                    typing = false
                }
            }
            guard let href = destination(for: address) else {
                if typing, span == range, isIncompleteExtension(address) { preview = span }
                return
            }
            // A trailing dot or query marker can still be part of the address being typed.
            if typing, span.length == range.length + 1, token.last == "." || token.last == "?" {
                preview = span
                return
            }
            assert(NSMaxRange(range) <= source.length && (links.last?.range.upperBound ?? 0) <= range.location)
            links.append(DetectedWebLink(range: range, href: href))
        }
        return (links, preview)
    }

    private static func isIncompleteExtension(_ address: Substring) -> Bool {
        guard let last = address.last, last.isASCII else { return false }
        let prefix = address.dropLast()
        if last == ":" || last == "%" { return destination(for: prefix) != nil }
        guard (prefix.last == "." && last.isLetter) || (prefix.last == "%" && last.isHexDigit) else { return false }
        return destination(for: prefix.dropLast()) != nil
    }

    // Keep balanced brackets in paths, but stop at the end of a surrounding aside.
    private static func trim(_ candidate: String) -> (address: Substring, token: Substring) {
        var closing: [Character] = []
        let token = candidate.prefix { character in
            switch character {
            case "(": closing.append(")")
            case "[": closing.append("]")
            case "{": closing.append("}")
            case ")", "]", "}": return closing.popLast() == character
            default: break
            }
            return true
        }
        var address = token
        while let last = address.last, ".,!?;'".contains(last) { address.removeLast() }
        return (address, token)
    }

    private static func destination(for address: Substring) -> String? {
        let implicit = address.first == "w" || address.first == "W"
        let value = implicit ? "https://" + address : String(address)
        guard InlineStyle(href: value).isValid, let parts = URLComponents(string: value),
              isCompleteHost(parts, implicit: implicit), let href = parts.url?.absoluteString,
              href.utf8.elementsEqual(value.utf8) || InlineStyle(href: href).isValid else { return nil }
        return href
    }

    private static func isCompleteHost(_ parts: URLComponents, implicit: Bool) -> Bool {
        guard let host = parts.host, let encoded = parts.encodedHost, encoded.utf8.count <= 253 else { return false }
        if !implicit {
            if host.lowercased() == "localhost" { return true }
            var ipv4 = in_addr()
            if inet_pton(AF_INET, encoded, &ipv4) == 1 { return true }
            if encoded.hasPrefix("["), encoded.hasSuffix("]") {
                var ipv6 = in6_addr()
                return inet_pton(AF_INET6, String(encoded.dropFirst().dropLast()), &ipv6) == 1
            }
        }

        // A mixed suffix such as "com입니다" is ambiguous. A suffix like "한국" is not.
        let labels = encoded.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= (implicit ? 3 : 2), let suffix = host.split(separator: ".").last,
              let first = suffix.first, suffix.count >= 2,
              suffix.allSatisfy({ $0.isLetter && $0.isASCII == first.isASCII }) else { return false }
        return labels.allSatisfy { label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-" &&
                label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }
}
