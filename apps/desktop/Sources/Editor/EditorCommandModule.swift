import AppKit

/// A built-in group contributes menu items in order. The first responder owns the action.
@MainActor
struct EditorCommandModule {
    enum Menu { case selection, outline }

    let menu: Menu
    let entries: [(DesktopCommand, Selector)]

    static let builtIns: [Self] = [.selection, .selectionSize, .mode, .rows, .indent, .move, .fold, .focus]

    static func install(_ modules: [Self], in main: NSMenu, selection: NSMenu, outline: NSMenu) {
        // Check a whole group before publishing it. A conflicting extension must not displace native keys.
        var known = main.mainMenuCommands
        var accepted = [Self]()
        for module in modules where !module.entries.isEmpty {
            let definitions = module.entries.map { $0.0 }
            if let conflict = CommandConflict.first(in: known + definitions) {
                NSLog("편집 명령 묶음 등록 실패 %@", String(describing: conflict))
                continue
            }
            known += definitions
            accepted.append(module)
        }
        // Keep workspace actions at the end of the outline menu.
        for module in accepted.reversed() {
            let menu = module.menu == .selection ? selection : outline
            if menu.numberOfItems > 0 { menu.insertItem(.separator(), at: 0) }
            for (command, action) in module.entries.reversed() {
                menu.insertItem(command.menuItem(action: action), at: 0)
            }
        }
    }
}
