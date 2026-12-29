import Foundation

struct BindingIssue: LocalizedError {
    let detail: String
    init(_ detail: String) { self.detail = detail }
    var errorDescription: String? { detail }
}

/// Preserve file order. A negative entry suppresses just the named default.
struct ShortcutRule: Equatable {
    let id: String
    let shortcut: CommandShortcut
    let when: String
    let removal: Bool

    init(_ id: String, _ shortcut: CommandShortcut, when: String = "", removal: Bool = false) {
        self.id = id
        self.shortcut = shortcut
        self.when = when.trimmingCharacters(in: .whitespacesAndNewlines)
        self.removal = removal
    }

    var fields: [String: String] {
        var fields = ["command": (removal ? "-" : "") + id, "key": shortcut.settingsLabel]
        if !when.isEmpty { fields["when"] = when }
        return fields
    }
}

enum ShortcutRulesJSON {
    static let maxBytes = 256 * 1024
    static let maxRules = 512

    static func parse(_ text: String) throws -> [ShortcutRule] {
        guard text.utf8.count <= maxBytes else { throw BindingIssue("단축키 설정은 256 KB까지 저장할 수 있습니다.") }
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        let entries: [[String: String]]
        do {
            entries = try decoder.decode([[String: String]].self, from: Data(text.utf8))
        } catch let DecodingError.dataCorrupted(context) {
            throw BindingIssue("JSON 구문을 확인하세요. " + context.debugDescription)
        } catch {
            throw BindingIssue("각 규칙의 key, command, when 값은 문자열이어야 합니다. 규칙을 배열로 감싸세요.")
        }
        guard entries.count <= maxRules else { throw BindingIssue("사용자 규칙은 \(maxRules)개까지 저장할 수 있습니다.") }
        return try entries.enumerated().map { index, entry in
            let prefix = "\(index + 1)번째 규칙"
            if let extra = entry.keys.sorted().first(where: { !["key", "command", "when"].contains($0) }) {
                throw BindingIssue("\(prefix)에 지원하지 않는 속성 ‘\(extra)’이 있습니다.")
            }
            guard let command = entry["command"], !command.isEmpty else {
                throw BindingIssue("\(prefix)에 command를 입력하세요.")
            }
            guard let key = entry["key"], let shortcut = CommandShortcut(settings: key) else {
                throw BindingIssue("\(prefix)의 key를 확인하세요. 예시  cmd+j 또는 cmd+j cmd+s")
            }
            let remove = command.hasPrefix("-")
            let id = remove ? String(command.dropFirst()) : command
            return ShortcutRule(id, shortcut, when: entry["when"] ?? "", removal: remove)
        }
    }

    static func format(_ rules: [ShortcutRule], replacing old: [ShortcutRule] = [], in source: String = "") throws -> String {
        let notes = comments(in: source, replacing: old, with: rules)
        guard !rules.isEmpty || !notes.isEmpty else { return "[]" }
        var lines = ["["]
        for (index, rule) in rules.enumerated() {
            for note in notes[index] ?? [] { lines.append("  " + note) }
            let data = try JSONSerialization.data(withJSONObject: rule.fields, options: [.sortedKeys, .withoutEscapingSlashes])
            let suffix = index == rules.count - 1 ? "" : ","
            lines.append("  " + String(decoding: data, as: UTF8.self) + suffix)
        }
        for note in notes[rules.count] ?? [] { lines.append("  " + note) }
        lines.append("]")
        let result = lines.joined(separator: "\n")
        if !notes.isEmpty, try parse(result) != rules { throw BindingIssue("주석을 유지할 수 없습니다. JSON에서 수정하세요.") }
        return result
    }
}
