import Foundation

/// Both editors submit a whole candidate. Validate it before replacing any live rules.
struct CommandBindings {
    private let commands: [DesktopCommand]
    private let definitions: [String: DesktopCommand]
    private let configurable: Set<String>
    private(set) var edits: [ShortcutRule] = []
    private(set) var rows: [DesktopCommand]
    private(set) var conditions: [String: CommandWhen] = [:]
    private(set) var json = "[]"
    private(set) var recovered = false

    init(commands: [DesktopCommand], configurable: Set<String>, data: Data? = nil) {
        self.commands = commands
        definitions = Dictionary(uniqueKeysWithValues: commands.map { ($0.id, $0) })
        self.configurable = configurable
        rows = commands
        if let data { restore(data) }
    }

    func shortcut(for id: String) -> CommandShortcut? { rows.last { $0.id == id }?.shortcut }

    func isCustomized(_ id: String) -> Bool { edits.contains { $0.id == id } }

    func encoded() -> Data? { json == "[]" ? nil : Data(json.utf8) }

    mutating func replaceJSON(_ text: String) throws {
        let rules = try ShortcutRulesJSON.parse(text)
        try install(rules, source: text)
    }

    /// Replace all bindings for a command. Individual table actions use change(_:...) instead.
    mutating func set(_ shortcut: CommandShortcut?, for id: String) -> String? {
        guard let definition = definitions[id], configurable.contains(id) else {
            return "이 명령의 단축키는 변경할 수 없습니다."
        }
        // Reset must not discard the user's alternate key if another command owns the default.
        if let shortcut, shortcut == definition.shortcut, let owner = rows.first(where: {
            $0.id != id && $0.when.isEmpty && $0.shortcut?.conflicts(with: shortcut) == true
        }) {
            return "‘\(owner.title)’ 명령과 기본 단축키 \(shortcut.label)이 겹칩니다."
        }
        var rules = edits.filter { $0.id != id }
        if shortcut != definition.shortcut {
            if let old = definition.shortcut { rules.append(ShortcutRule(id, old, removal: true)) }
            if let shortcut { rules.append(ShortcutRule(id, shortcut)) }
        }
        return apply(rules)
    }

    mutating func reset(_ id: String) -> String? { set(definitions[id]?.shortcut, for: id) }

    mutating func change(_ row: DesktopCommand, shortcut: CommandShortcut?, when: String,
                         adding: Bool = false) -> String? {
        guard rows.contains(row), let definition = definitions[row.id], configurable.contains(row.id) else {
            return "단축키가 바뀌었습니다. 목록에서 다시 선택하세요."
        }
        // Reconfirming an explicit binding must not demote it to a lower-priority default.
        if !adding, row.shortcut == shortcut, row.when == when.trimmingCharacters(in: .whitespacesAndNewlines) {
            return apply(edits)
        }
        var rules = edits
        var index = rules.endIndex
        if let old = row.shortcut, !adding {
            if row.isUserBinding {
                guard let oldIndex = rules.firstIndex(of: ShortcutRule(row.id, old, when: row.when)) else {
                    return "편집 중인 단축키를 찾을 수 없습니다."
                }
                index = oldIndex
                rules.remove(at: oldIndex)
                // A user binding may predate an identical default. Don't revive it on edit or delete.
                if row.when.isEmpty, let key = definition.shortcut, old.conflicts(with: key) {
                    let removal = ShortcutRule(row.id, key, removal: true)
                    if !rules.contains(removal) { rules.append(removal) }
                }
            } else {
                rules.append(ShortcutRule(row.id, old, removal: true))
                index = rules.endIndex
            }
        }
        if let shortcut {
            let rule = ShortcutRule(row.id, shortcut, when: when)
            // Editing or adding a binding must keep user priority even if its key matches the default.
            if row.shortcut == nil, rule.when.isEmpty, shortcut == definition.shortcut,
               let removal = rules.firstIndex(of: ShortcutRule(row.id, shortcut, removal: true)) {
                rules.remove(at: removal)
            } else {
                rules.insert(rule, at: index)
            }
        }
        return apply(rules)
    }

    private mutating func apply(_ rules: [ShortcutRule]) -> String? {
        guard !recovered else { return "이전 설정에 적용할 수 없는 규칙이 있습니다. JSON을 열어 수정하세요." }
        if rules == edits { return nil }
        do { try install(rules); return nil }
        catch { return error.localizedDescription }
    }

    private struct InvalidRule: LocalizedError {
        let id: String
        let index: Int
        let message: String
        var errorDescription: String? { "\(index + 1)번째 규칙 · \(message)" }
    }

    private mutating func install(_ rules: [ShortcutRule], source: String? = nil, restoring: Bool = false) throws {
        guard rules.count <= ShortcutRulesJSON.maxRules else {
            throw BindingIssue("사용자 규칙은 \(ShortcutRulesJSON.maxRules)개까지 저장할 수 있습니다.")
        }
        var removed = Set<String>()
        var compiled = [String: CommandWhen]()
        for (index, rule) in rules.enumerated() {
            func invalid(_ message: String) -> InvalidRule { InvalidRule(id: rule.id, index: index, message: message) }
            guard let definition = definitions[rule.id], configurable.contains(rule.id) else {
                throw invalid("‘\(rule.id)’은 없거나 변경할 수 없는 명령입니다.")
            }
            if rule.removal {
                guard definition.shortcut == rule.shortcut, rule.when.isEmpty, removed.insert(rule.id).inserted else {
                    throw invalid("‘\(definition.title)’의 기본 키만 조건 없이 한 번 제거할 수 있습니다.")
                }
            } else {
                if rule.shortcut != definition.shortcut, let error = Self.rejection(for: rule.shortcut) {
                    throw invalid(error)
                }
                if !rule.when.isEmpty, compiled[rule.when] == nil {
                    do { compiled[rule.when] = try conditions[rule.when] ?? CommandWhen(rule.when) }
                    catch { throw invalid(error.localizedDescription) }
                }
            }
        }

        // Defaults precede user rules. Later matching conditions have higher priority.
        var active = commands.filter { $0.shortcut != nil && !removed.contains($0.id) }
        // Keep pre-existing ⌘/ bindings and chord prefixes without rewriting the user's JSON.
        // New assignments and explicit resets still go through normal conflict validation.
        let listID = DesktopCommand.keyboardShortcuts.id
        if let key = definitions[listID]?.shortcut, configurable.contains(listID),
           !edits.contains(ShortcutRule(listID, key, removal: true)),
           rules.contains(where: {
               !$0.removal && $0.when.isEmpty && $0.shortcut.conflicts(with: key) && (restoring || edits.contains($0))
           }) {
            active.removeAll { $0.id == listID }
        }
        var prefixes = Dictionary(grouping: active, by: { $0.shortcut!.first })
        for (index, rule) in rules.enumerated() where !rule.removal {
            let key = rule.shortcut
            if let conflict = prefixes[key.first]?.first(where: {
                $0.shortcut?.conflicts(with: key) == true &&
                    (!configurable.contains($0.id) || compiled[$0.when] == compiled[rule.when])
            }) {
                let title = definitions[rule.id]!.title
                let message = conflict.shortcut == key ? "‘\(title)’과 ‘\(conflict.title)’의 단축키와 조건이 같습니다."
                    : "‘\(title)’의 첫 번째 키가 ‘\(conflict.title)’ 단축키와 겹칩니다."
                throw InvalidRule(id: rule.id, index: index, message: message)
            }
            let base = definitions[rule.id]!
            let row = DesktopCommand(id: rule.id, title: base.title, shortcut: key, category: base.category,
                                     when: rule.when, isUserBinding: true)
            active.append(row)
            prefixes[key.first, default: []].append(row)
        }
        let bound = Set(active.map(\.id))
        for base in commands where !bound.contains(base.id) {
            active.append(DesktopCommand(id: base.id, title: base.title, category: base.category,
                                         isUserBinding: removed.contains(base.id)))
        }
        let text = try source ?? ShortcutRulesJSON.format(rules, replacing: edits, in: json)
        guard text.utf8.count <= ShortcutRulesJSON.maxBytes else { throw BindingIssue("설정이 256 KB를 초과했습니다.") }
        edits = rules
        rows = active
        conditions = compiled
        json = text
        recovered = false
    }

    private mutating func restore(_ data: Data) {
        guard data.count <= ShortcutRulesJSON.maxBytes, let text = String(data: data, encoding: .utf8) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let legacy = trimmed.first == "{"
        var rules: [ShortcutRule]
        if legacy {
            rules = migrate(data)
        } else {
            guard let decoded = try? ShortcutRulesJSON.parse(text) else {
                if trimmed.hasPrefix("[") || trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") {
                    json = text
                    recovered = true
                }
                return
            }
            rules = decoded
        }
        // A future default can invalidate an override. Restore that command, then recheck its old key.
        var repaired = false
        for _ in 0...rules.count {
            do {
                try install(rules, source: legacy ? nil : text, restoring: true)
                recovered = repaired && !legacy
                return
            } catch let error as InvalidRule {
                rules.removeAll { $0.id == error.id }
                repaired = true
            } catch { return }
        }
    }

    /// The old dictionary distinguishes a removed binding (null) from an unchanged default.
    private func migrate(_ data: Data) -> [ShortcutRule] {
        guard data.count <= 64 * 1024,
              let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var rules = [ShortcutRule]()
        for command in commands where configurable.contains(command.id) {
            guard let value = saved[command.id] else { continue }
            var shortcut: CommandShortcut?
            if !(value is NSNull) {
                guard let fields = value as? [String: Any], let first = CommandStroke(fields: fields) else { continue }
                let second = (fields["second"] as? [String: Any]).flatMap(CommandStroke.init(fields:))
                if fields["second"] != nil && second == nil { continue }
                shortcut = CommandShortcut(first: first, second: second)
            }
            if shortcut == command.shortcut { continue }
            if let old = command.shortcut { rules.append(ShortcutRule(command.id, old, removal: true)) }
            if let shortcut { rules.append(ShortcutRule(command.id, shortcut)) }
        }
        return rules
    }
}
