import Foundation

struct BindingIssue: LocalizedError {
    let detail: String
    init(_ detail: String) { self.detail = detail }
    var errorDescription: String? { detail }
}

/// Preserve assignment order. A removal suppresses just the named default.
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

    private var fields: [String: String] {
        var fields = ["command": (removal ? "-" : "") + id, "key": shortcut.settingsLabel]
        if !when.isEmpty { fields["when"] = when }
        return fields
    }

    static let maxRules = 512
    static let maxBytes = 256 * 1024

    static func encode(_ rules: [Self]) throws -> Data? {
        guard !rules.isEmpty else { return nil }
        let data = try PropertyListEncoder().encode(rules.map(\.fields))
        guard data.count <= maxBytes else { throw BindingIssue("단축키 설정은 256 KB까지 저장할 수 있습니다.") }
        return data
    }

    static func decode(_ data: Data) throws -> [Self] {
        let entries: [[String: String]]
        if data.starts(with: "bplist".utf8) {
            entries = try PropertyListDecoder().decode([[String: String]].self, from: data)
        } else {
            // v2 stored the original text, including comments and trailing commas.
            let decoder = JSONDecoder()
            decoder.allowsJSON5 = true
            entries = try decoder.decode([[String: String]].self, from: data)
        }
        guard entries.count <= maxRules else { throw BindingIssue("사용자 규칙은 \(maxRules)개까지 저장할 수 있습니다.") }
        return try entries.map { entry in
            guard entry.keys.allSatisfy({ ["command", "key", "when"].contains($0) }),
                  let command = entry["command"], !command.isEmpty,
                  let key = entry["key"], let shortcut = CommandShortcut(settings: key) else {
                throw BindingIssue("저장된 단축키를 읽을 수 없습니다.")
            }
            let removal = command.hasPrefix("-")
            let id = removal ? String(command.dropFirst()) : command
            return Self(id, shortcut, when: entry["when"] ?? "", removal: removal)
        }
    }
}
