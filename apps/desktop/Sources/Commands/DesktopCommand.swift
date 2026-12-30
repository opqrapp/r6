import AppKit

struct CommandStroke: Hashable {
    let key: String
    let modifiers: NSEvent.ModifierFlags

    init(_ key: String, _ modifiers: NSEvent.ModifierFlags = .command) {
        precondition(key.count == 1)
        // AppKit also accepts an uppercase key equivalent for Shift plus a letter.
        let shifted = key != key.lowercased()
        self.key = key.lowercased()
        self.modifiers = shifted ? modifiers.union(.shift) : modifiers
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(key)
        hasher.combine(modifiers.rawValue)
    }

    var label: String { modifierLabel + keyLabel }

    var modifierLabel: String {
        var prefix = ""
        if modifiers.contains(.control) { prefix += "⌃" }
        if modifiers.contains(.option) { prefix += "⌥" }
        if modifiers.contains(.shift) { prefix += "⇧" }
        if modifiers.contains(.command) { prefix += "⌘" }
        return prefix
    }

    var keyLabel: String {
        switch key {
        case " ": return "Space"
        case "\u{7f}": return "⌫"
        case "\u{f728}": return "⌦"
        case "\u{f729}": return "Home"
        case "\u{f72b}": return "End"
        case "\u{f72c}": return "PageUp"
        case "\u{f72d}": return "PageDown"
        case "\u{1b}": return "Esc"
        case "\t": return "Tab"
        case "\r": return "Return"
        case "\u{f700}": return "↑"
        case "\u{f701}": return "↓"
        case "\u{f702}": return "←"
        case "\u{f703}": return "→"
        default:
            if let f = functionNumber { return "F\(f)" }
            return key.uppercased()
        }
    }

    var functionNumber: Int? {
        guard let value = key.unicodeScalars.first?.value, (0xf704...0xf716).contains(value) else { return nil }
        return Int(value - 0xf703)
    }
}

struct CommandShortcut: Hashable {
    let first: CommandStroke
    let second: CommandStroke?

    init(first: CommandStroke, second: CommandStroke? = nil) {
        self.first = first
        self.second = second
    }

    init(_ key: String, _ modifiers: NSEvent.ModifierFlags = .command) {
        self.init(first: CommandStroke(key, modifiers))
    }

    var key: String { first.key }
    var modifiers: NSEvent.ModifierFlags { first.modifiers }
    var label: String { first.label + (second.map { " " + $0.label } ?? "") }

    func conflicts(with other: Self) -> Bool {
        first == other.first && (second == nil || other.second == nil || second == other.second)
    }
}

#if !R6_BLOOD_DESKTOP
@MainActor
class CommandMenuItem: NSMenuItem {
    var chord: CommandShortcut?
}

#endif

/// Shared by every presentation. Never capture a window, selection or access decision here.
struct DesktopCommand: Equatable {
    let id: String
    let title: String
    let shortcut: CommandShortcut?
    let category: String
    let when: String
    let isUserBinding: Bool
    let alternateShortcuts: [CommandShortcut]

    init(id: String, title: String, shortcut: CommandShortcut? = nil, category: String = "",
         when: String = "", isUserBinding: Bool = false, alternateShortcuts: [CommandShortcut] = []) {
        precondition(!id.isEmpty && !title.isEmpty)
        self.id = id
        self.title = title
        self.shortcut = shortcut
        self.category = category
        self.when = when
        self.isUserBinding = isUserBinding
        self.alternateShortcuts = alternateShortcuts
    }

    var shortcutLabel: String {
        guard let shortcut else { return "" }
        return ([shortcut] + alternateShortcuts).map(\.label).joined(separator: "  ·  ")
    }

    var toolTip: String {
        let name = title.hasSuffix("…") ? String(title.dropLast()) : title
        guard shortcut != nil else { return name }
        return "\(name) (\(shortcutLabel))"
    }
}

#if !R6_BLOOD_DESKTOP
extension DesktopCommand {
    @MainActor
    func apply(to item: NSMenuItem, showsShortcut: Bool = true) {
        item.identifier = NSUserInterfaceItemIdentifier(id)
        item.title = title
        let binding = showsShortcut ? shortcut : nil
        item.applyShortcut(binding)
    }

    @MainActor
    func menuItem(action: Selector) -> NSMenuItem {
        let item = CommandMenuItem(title: title, action: action, keyEquivalent: "")
        apply(to: item)
        return item
    }
}

extension NSMenuItem {
    @MainActor
    func applyShortcut(_ shortcut: CommandShortcut?) {
        // Registering the first stroke alone would fire the action before the second key arrives.
        let native = shortcut?.second == nil ? shortcut : nil
        keyEquivalent = native?.key ?? ""
        keyEquivalentModifierMask = native?.modifiers ?? .command
        if let item = self as? CommandMenuItem {
            item.chord = shortcut?.second == nil ? nil : shortcut
            item.toolTip = item.chord?.label
        }
    }
}
#endif
