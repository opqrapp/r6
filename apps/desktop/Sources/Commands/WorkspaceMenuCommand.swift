import AppKit

/// Each entry keeps its native selector, so AppKit resolves the window at invocation time.
@MainActor
struct WorkspaceMenuCommand {
    let command: DesktopCommand
    let action: Selector
    let validate: (WorkspaceWindow, NSMenuItem) -> Bool

    func menuItem() -> NSMenuItem { command.menuItem(action: action) }

    static let application: [Self] = [.shortcuts, .shortcutsJSON]
    static let edit: [Self] = [.addComment]
    static let view: [Self] = [.showPalette, .openFind, .findCurrent, .toggleCompleted]
    private static let registered = application + edit + view

    static func matching(_ item: NSMenuItem) -> Self? {
        if let id = item.identifier?.rawValue,
           let entry = registered.first(where: { $0.command.id == id }) {
            return entry
        }
        // An AppKit-created item can carry only the selector.
        return registered.first { $0.action == item.action }
    }
}

extension NSMenu {
    @MainActor
    func addCommands(_ commands: [WorkspaceMenuCommand]) {
        for command in commands { addItem(command.menuItem()) }
    }
}

extension WorkspaceMenuCommand {
    static let shortcuts = Self(command: .keyboardShortcuts,
                                action: #selector(WorkspaceWindow.showKeyboardShortcuts(_:))) {
        owner, _ in owner.canShowCommandPalette
    }
    static let shortcutsJSON = Self(command: .keybindingsJSON,
                                    action: #selector(WorkspaceWindow.showKeybindingsJSON(_:))) {
        owner, _ in owner.canShowCommandPalette
    }

    static let showPalette = Self(command: .palette, action: #selector(WorkspaceWindow.showCommandPalette(_:))) {
        owner, _ in owner.canShowCommandPalette
    }
}
