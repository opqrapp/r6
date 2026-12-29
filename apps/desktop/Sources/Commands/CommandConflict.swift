import AppKit

enum CommandConflict: Equatable {
    case duplicateID(String)
    case duplicateKey(CommandShortcut, String, String)

    // Check one binding scope. Context menus and buttons can repeat the same definition.
    static func first(in commands: [DesktopCommand]) -> Self? {
        var ids = Set<String>()
        var bindings = [CommandStroke: [DesktopCommand]]()
        for command in commands {
            guard ids.insert(command.id).inserted else { return .duplicateID(command.id) }
            guard let shortcut = command.shortcut else { continue }
            if let other = bindings[shortcut.first]?.first(where: { $0.shortcut?.conflicts(with: shortcut) == true }) {
                return .duplicateKey(shortcut, other.id, command.id)
            }
            bindings[shortcut.first, default: []].append(command)
        }
        return nil
    }
}

extension NSMenu {
    @MainActor
    var commandItems: [NSMenuItem] {
        items.flatMap { item -> [NSMenuItem] in
            if let submenu = item.submenu { return submenu.commandItems }
            guard item.action != nil, item is CommandMenuItem || !item.keyEquivalent.isEmpty else { return [] }
            return [item]
        }
    }

    // Include unmigrated shortcuts without maintaining a shadow key map.
    @MainActor
    var mainMenuCommands: [DesktopCommand] {
        commandItems.compactMap { item in
            let key = item.keyEquivalent
            guard let action = item.action, !item.title.isEmpty, key.count <= 1 else { return nil }
            let registered = item as? CommandMenuItem
            let shortcut = key.isEmpty ? registered?.chord : CommandShortcut(key, item.keyEquivalentModifierMask)
            let id = registered?.identifier?.rawValue ?? NSStringFromSelector(action)
            return DesktopCommand(id: id, title: item.title, shortcut: shortcut,
                                  category: registered == nil ? item.menu?.title ?? "" : "")
        }
    }
}
