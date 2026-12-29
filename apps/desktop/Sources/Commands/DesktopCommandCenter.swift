import AppKit

/// Only the original application menu is indexed. AppKit can add windows, services and recent files later.
@MainActor
final class DesktopCommandCenter: NSObject {
    static let shared = DesktopCommandCenter(defaults: .standard)
    static let didChange = Notification.Name("r6.commandBindingsChanged")
    private static let storageKey = "r6.commandBindings.v2"
    private static let legacyKey = "r6.commandBindings.v1"

    private let defaults: UserDefaults
    private var items = [String: NSMenuItem]()
    private var bindings = CommandBindings(commands: [], configurable: [])
    private(set) var commands = [DesktopCommand]()
    private var definitions = [DesktopCommand]()
    private(set) var editorCommands = [DesktopCommand]()
    private(set) var resolver = ShortcutResolver(CommandBindings(commands: [], configurable: []))
    private(set) var revision = 0
    var keybindingsJSON: String { bindings.json }
    var needsRepair: Bool { bindings.recovered }

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func install(in menu: NSMenu) {
        let all = menu.mainMenuCommands
        if let conflict = CommandConflict.first(in: all) {
            NSLog("주 메뉴 명령 충돌 %@", String(describing: conflict))
            return
        }
        // AppKit may supply identifiers of its own. Only our registered entries can be changed.
        items = [:]
        for case let item as CommandMenuItem in menu.commandItems {
            if let id = item.identifier?.rawValue { items[id] = item }
        }
        definitions = all.map { entry in
            DesktopCommand(id: entry.id, title: entry.title, shortcut: entry.shortcut,
                           category: items[entry.id]?.menu?.title ?? entry.category)
        }
        let saved = defaults.data(forKey: Self.storageKey) ?? defaults.data(forKey: Self.legacyKey)
        bindings = CommandBindings(commands: definitions, configurable: Set(items.keys), data: saved)
        refresh()
    }

    func isConfigurable(_ id: String) -> Bool { items[id] != nil }

    func isCustomized(_ id: String) -> Bool { bindings.isCustomized(id) }

    func resetShortcut(for id: String) -> String? {
        var next = bindings
        if let error = next.reset(id) { return error }
        return commit(next)
    }

    func setShortcut(_ shortcut: CommandShortcut?, for id: String) -> String? {
        var next = bindings
        if let error = next.set(shortcut, for: id) { return error }
        return commit(next)
    }

    func setWhen(_ text: String, for command: DesktopCommand) -> String? {
        change(command, shortcut: command.shortcut, when: text)
    }

    func change(_ command: DesktopCommand, shortcut: CommandShortcut?, when: String,
                adding: Bool = false, preview: Bool = false) -> String? {
        var next = bindings
        if let error = next.change(command, shortcut: shortcut, when: when, adding: adding) { return error }
        return preview ? nil : commit(next)
    }

    func replaceKeybindingsJSON(_ text: String, expected: String) -> String? {
        guard keybindingsJSON.utf8.elementsEqual(expected.utf8) else {
            return "다른 창에서 단축키를 변경했습니다. JSON을 다시 열어 주세요."
        }
        var next = bindings
        do { try next.replaceJSON(text) }
        catch { return error.localizedDescription }
        return commit(next)
    }

    private func commit(_ next: CommandBindings) -> String? {
        if bindings.json.utf8.elementsEqual(next.json.utf8) && !bindings.recovered { return nil }
        if let data = next.encoded() {
            defaults.set(data, forKey: Self.storageKey)
        } else {
            defaults.removeObject(forKey: Self.storageKey)
        }
        defaults.removeObject(forKey: Self.legacyKey)
        bindings = next
        refresh()
        NotificationCenter.default.post(name: Self.didChange, object: self)
        return nil
    }

    private func refresh() {
        revision += 1
        resolver = ShortcutResolver(bindings)
        editorCommands = bindings.rows
        commands = definitions.compactMap { definition in
            guard let item = items[definition.id] else { return nil }
            let native = resolver.menu[definition.id]
            item.applyShortcut(native)
            let rows = editorCommands.filter { $0.id == definition.id }
            if rows.count > 1 || rows.contains(where: { !$0.when.isEmpty }) {
                item.toolTip = rows.compactMap { row in
                    row.shortcut.map { $0.label + (row.when.isEmpty ? "" : "  ·  " + row.when) }
                }.joined(separator: "\n")
            }
            return DesktopCommand(id: definition.id, title: definition.title,
                                  shortcut: native ?? rows.last?.shortcut, category: definition.category)
        }
    }

    func availableCommands(in owner: WorkspaceWindow) -> [DesktopCommand] {
        guard owner.canShowCommandPalette else { return [] }
        // AppKit resolves the responder chain and runs the same validators as the menu.
        let active = resolver.activeKeys(in: editorCommands, context: owner.shortcutContext)
        var updated = Set<ObjectIdentifier>()
        return commands.compactMap { command in
            guard command.id != DesktopCommand.palette.id, let item = items[command.id],
                  let menu = item.menu else { return nil }
            if updated.insert(ObjectIdentifier(menu)).inserted { menu.update() }
            guard target(for: item, in: owner) != nil else { return nil }
            let keys = active[command.id] ?? []
            return DesktopCommand(id: command.id, title: item.title, shortcut: keys.first,
                                  category: command.category, alternateShortcuts: Array(keys.dropFirst()))
        }
    }

    @discardableResult
    func perform(_ id: String, in owner: WorkspaceWindow) -> Bool {
        guard owner.canShowCommandPalette,
              let item = items[id], let menu = item.menu else { return false }
        menu.update()
        guard let action = item.action, let target = target(for: item, in: owner) else { return false }
        // Keep the original sender. Pane commands carry their operation on the menu item.
        return NSApp.sendAction(action, to: target, from: item)
    }

    private func target(for item: NSMenuItem, in owner: WorkspaceWindow) -> AnyObject? {
        guard let action = item.action, item.isEnabled, !item.isHiddenOrHasHiddenAncestor,
              let target = NSApp.target(forAction: action, to: item.target, from: item) as AnyObject? else {
            return nil
        }
        if let workspace = target as? WorkspaceWindow, workspace !== owner { return nil }
        if let view = target as? NSView, view.window !== owner.window { return nil }
        if let window = target as? NSWindow, window !== owner.window { return nil }
        return target
    }
}

extension DesktopCommand {
    @MainActor
    var current: Self {
        DesktopCommandCenter.shared.commands.first { $0.id == id } ?? self
    }
}
