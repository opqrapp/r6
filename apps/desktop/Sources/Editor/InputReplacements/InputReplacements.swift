import Foundation

struct InputReplacements: Codable, Equatable {
    struct Rule: Codable, Equatable {
        var from: String
        var to: String
        var enabled = true
    }

    static let defaults = [
        Rule(from: "->", to: "→"),
        Rule(from: "--", to: "—"),
        Rule(from: "=>", to: "⇒"),
        Rule(from: "<-", to: "←"),
        Rule(from: "<=", to: "⇐")
    ]
    static let maxRules = 64
    var enabled = true
    var rules = defaults

    static func load(_ data: Data?) -> Self {
        guard let data, data.count <= 24 * 1024,
              let settings = try? JSONDecoder().decode(Self.self, from: data),
              settings.validationError == nil else { return Self() }
        return settings
    }

    private func literal(_ text: String) -> Bool {
        // The workspace uses private-use scalars and U+FFFC for attachments.
        text.unicodeScalars.allSatisfy {
            !$0.properties.isWhitespace && $0.properties.generalCategory != .control
                && $0.properties.generalCategory != .privateUse && $0 != "\u{fffc}"
        }
    }

    var validationError: String? {
        guard rules.count <= Self.maxRules else { return "규칙은 \(Self.maxRules)개까지 만들 수 있습니다." }
        var seen = Set<String>()
        for (index, rule) in rules.enumerated() {
            guard rule.from.utf16.count <= 16, rule.from.count >= 2, literal(rule.from) else {
                return "\(index + 1)번째 입력에 공백 없이 두 글자 이상 입력하세요. 최대 16자입니다."
            }
            guard rule.to.utf16.count <= 32, rule.to.count == 1, literal(rule.to),
                  let ch = rule.to.first, ch.isLetter || ch.isNumber || ch.isPunctuation || ch.isSymbol else {
                return "\(index + 1)번째 결과에 보이는 글자 한 개를 입력하세요."
            }
            guard seen.insert(rule.from).inserted else { return "같은 입력 규칙이 있습니다 (\(rule.from))." }
        }
        let active = rules.filter(\.enabled)
        for rule in active {
            if let longer = active.first(where: { $0.from != rule.from && $0.from.hasPrefix(rule.from) }) {
                return "\(rule.from)와 \(longer.from)의 앞부분이 겹칩니다. 한 규칙을 끄거나 입력을 바꾸세요."
            }
        }
        return nil
    }

    // Match only complete graphemes in this row. The longest matching suffix wins.
    func match(in text: String, endingAt end: Int, typed last: Character) -> (NSRange, String)? {
        guard enabled, end > 0, end <= text.utf16.count,
              let boundary = String.Index(utf16Offset: end, in: text).samePosition(in: text) else { return nil }
        var best: (NSRange, String)?
        for rule in rules where rule.enabled && rule.from.last == last {
            // Equivalent graphemes in the row and the rule can have different UTF-16 lengths.
            guard let start = text.index(boundary, offsetBy: -rule.from.count, limitedBy: text.startIndex),
                  text[start..<boundary] == rule.from else { continue }
            let range = NSRange(start..<boundary, in: text)
            if range.length > (best?.0.length ?? 0) { best = (range, rule.to) }
        }
        return best
    }
}
