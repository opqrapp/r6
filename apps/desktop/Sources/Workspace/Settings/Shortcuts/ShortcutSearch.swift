import AppKit

extension DesktopCommand {
    var shortcutTitle: String { category.isEmpty ? title : "\(category) › \(title)" }
}

struct ShortcutSearch {
    private let sourceIsUser: Bool?
    private let commandID: String?
    private let exact: Bool
    private let terms: [String]
    private let strokes: [StrokeFilter]

    init(_ text: String) {
        var query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let source = query.firstMatch(of: /(?:^|\s)@source:\s*(user|default|system)\b/.ignoresCase()) {
            sourceIsUser = source.1.lowercased() == "user"
            query.removeSubrange(source.range)
            query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            sourceIsUser = nil
        }

        func value(after prefix: String) -> String? {
            guard query.lowercased().hasPrefix(prefix) else { return nil }
            return query.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        commandID = value(after: "@command:")
        let binding = value(after: "@keybinding:")
        let phrase = (binding ?? query).lowercased()
        let quoted = phrase.count >= 2 && phrase.first == "\"" && phrase.last == "\""
        let content = quoted ? String(phrase.dropFirst().dropLast()) : phrase
        exact = quoted || binding != nil
        terms = content.split(whereSeparator: \.isWhitespace).map(String.init)
        strokes = StrokeFilter.parse(content)
    }

    func matches(_ command: DesktopCommand, customized: Bool) -> Bool {
        if let sourceIsUser, sourceIsUser != customized { return false }
        if let commandID { return command.id == commandID }
        if let shortcut = command.shortcut, matchesKeys(shortcut) { return true }
        guard !exact else { return false }
        if terms.isEmpty { return true }
        let title = command.shortcutTitle.filter { !$0.isWhitespace }
        let details = [title, command.id, command.when, customized ? "사용자" : "기본값"]
            .joined(separator: " ").lowercased()
        return terms.allSatisfy { details.contains($0) }
    }

    func showsID(for command: DesktopCommand) -> Bool {
        if let commandID { return command.id == commandID }
        guard !exact, !terms.isEmpty else { return false }
        let id = command.id.lowercased()
        return terms.contains { id.contains($0) }
    }

    private func matchesKeys(_ shortcut: CommandShortcut) -> Bool {
        guard let first = strokes.first else { return false }
        if strokes.count == 2 {
            guard let second = shortcut.second else { return false }
            return first.matches(shortcut.first, exact: exact) && strokes[1].matches(second, exact: exact)
        }
        // Recording the first key also finds all chords that start with that exact key.
        if first.matches(shortcut.first, exact: exact) { return true }
        guard !exact, let second = shortcut.second else { return false }
        return first.matches(second, exact: false)
    }

    static func exactQuery(for shortcut: CommandShortcut) -> String {
        "\"\(shortcut.settingsLabel)\""
    }

    static func selectedRow(in results: [DesktopCommand], previous: DesktopCommand?,
                            restoring rule: DesktopCommand?) -> Int? {
        // Returning from an editor requires the exact rule, even if the command still has other keys.
        if let rule { return results.firstIndex(of: rule) }
        guard let previous else { return nil }
        return results.firstIndex(of: previous) ?? results.firstIndex { $0.id == previous.id }
    }

    static func comesBefore(_ lhs: DesktopCommand, _ rhs: DesktopCommand) -> Bool {
        if (lhs.shortcut == nil) != (rhs.shortcut == nil) { return lhs.shortcut != nil }
        let order = lhs.shortcutTitle.localizedStandardCompare(rhs.shortcutTitle)
        return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
    }
}

private struct StrokeFilter {
    var modifiers: NSEvent.ModifierFlags = []
    var key: String?

    static func parse(_ text: String) -> [Self] {
        let keys = text.replacingOccurrences(of: "⌃", with: "ctrl+")
            .replacingOccurrences(of: "⌥", with: "alt+")
            .replacingOccurrences(of: "⇧", with: "shift+")
            .replacingOccurrences(of: "⌘", with: "cmd+")
        var strokes = [Self]()
        var current = Self()
        for token in keys.split(whereSeparator: { $0 == "+" || $0.isWhitespace }) {
            if current.key != nil {
                guard strokes.isEmpty else { return [] }
                strokes.append(current)
                current = Self()
            }
            switch token {
            case "control", "ctrl": current.modifiers.insert(.control)
            case "option", "alt": current.modifiers.insert(.option)
            case "shift": current.modifiers.insert(.shift)
            case "command", "cmd", "meta": current.modifiers.insert(.command)
            default: current.key = settingsKey(String(token))
            }
        }
        guard current.key != nil || !current.modifiers.isEmpty else { return [] }
        strokes.append(current)
        return strokes
    }

    func matches(_ stroke: CommandStroke, exact: Bool) -> Bool {
        if exact { return stroke.modifiers == modifiers && stroke.settingsKeyName == key }
        guard modifiers.isSubset(of: stroke.modifiers) else { return false }
        return key == nil || stroke.settingsKeyName == key
    }
}

private func settingsKey(_ label: String) -> String {
    switch label {
    case "return", "↩": return "enter"
    case "esc": return "escape"
    case "↑": return "up"
    case "↓": return "down"
    case "←": return "left"
    case "→": return "right"
    case "⌫": return "backspace"
    case "⌦": return "delete"
    default: return label
    }
}

private extension CommandStroke {
    var settingsKeyName: String {
        settingsKey(keyLabel.lowercased())
    }

    var settingsLabel: String {
        var parts = [String]()
        if modifiers.contains(.control) { parts.append("ctrl") }
        if modifiers.contains(.shift) { parts.append("shift") }
        if modifiers.contains(.option) { parts.append("alt") }
        if modifiers.contains(.command) { parts.append("cmd") }
        parts.append(settingsKeyName)
        return parts.joined(separator: "+")
    }
}

extension CommandShortcut {
    var settingsLabel: String {
        first.settingsLabel + (second.map { " " + $0.settingsLabel } ?? "")
    }
}
