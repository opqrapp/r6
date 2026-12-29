import AppKit

final class ShortcutList: NSTableView {
    weak var owner: ShortcutTable?

    override func menu(for event: NSEvent) -> NSMenu? {
        let index = event.type == .keyDown ? selectedRow : row(at: convert(event.locationInWindow, from: nil))
        guard let owner, owner.items.indices.contains(index) else { return nil }
        let command = owner.items[index]
        owner.focus(index)
        guard window?.firstResponder === self, owner.selected == command else { return nil }
        return owner.menu(for: command)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handle(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if !handle(event) { super.keyDown(with: event) }
    }

    func handle(_ event: NSEvent) -> Bool {
        guard let owner, let window, window.firstResponder === self, event.type == .keyDown,
              event.window === window, !isHiddenOrHasHiddenAncestor else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let commandKey = flags == .command ? CommandStroke(event: event)?.key : nil
        if commandKey == "f" {
            owner.onSearch?()
            return true
        }
        if flags.isEmpty, event.keyCode == 53 {
            if !event.isARepeat { owner.onClose?() }
            return true
        }
        let action: ShortcutTable.Action
        if flags.isEmpty, [36, 49, 76].contains(event.keyCode) {
            action = .edit
        } else if flags == .shift, [36, 76].contains(event.keyCode) {
            action = owner.selected?.shortcut == nil ? .edit : .add
        } else if flags == .command, event.keyCode == 51 || event.keyCode == 117 {
            action = .remove
        } else if commandKey == "c" {
            action = .copy
        } else if flags == .shift, event.keyCode == 109 {
            guard !event.isARepeat, let command = owner.selected else { return true }
            let rect = rect(ofRow: selectedRow)
            owner.menu(for: command).popUp(positioning: nil, at: NSPoint(x: 40, y: rect.maxY), in: self)
            return true
        } else {
            return false
        }
        // Empty selections and read-only rows still own the table's keys.
        if !event.isARepeat, let command = owner.selected { owner.perform(action, on: command) }
        return true
    }
}

extension ShortcutTable {
    enum Action {
        case copy, copyID, copyTitle, edit, add, remove, reset, changeWhen, showSame
    }

    private struct Request {
        let action: Action
        let command: DesktopCommand
    }

    func menu(for command: DesktopCommand) -> NSMenu {
        let menu = NSMenu.r6Menu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Action, key: String = "") {
            let item = menu.addItem(withTitle: title, action: #selector(choose(_:)), keyEquivalent: key)
            item.target = self
            item.representedObject = Request(action: action, command: command)
            item.isEnabled = allows(action, for: command)
            if action == .edit { item.keyEquivalentModifierMask = [] }
            if action == .add { item.keyEquivalentModifierMask = .shift }
        }
        add("복사", .copy, key: "c")
        add("명령 ID 복사", .copyID)
        add("명령 제목 복사", .copyTitle)
        if center.isConfigurable(command.id) {
            menu.addItem(.separator())
            add(command.shortcut == nil ? "단축키 추가…" : "단축키 변경…", .edit, key: "\r")
            if command.shortcut != nil { add("단축키 추가…", .add, key: "\r") }
            add("단축키 제거", .remove, key: "\u{8}")
            add("명령 기본값 복원", .reset)
            add("when 조건 변경…", .changeWhen)
        }
        menu.addItem(.separator())
        add("같은 단축키 보기", .showSame)
        return menu
    }

    private func allows(_ action: Action, for command: DesktopCommand) -> Bool {
        switch action {
        case .copy, .copyID, .copyTitle: return true
        case .showSame: return command.shortcut != nil
        case .edit, .add: return center.isConfigurable(command.id)
        case .remove, .changeWhen: return center.isConfigurable(command.id) && command.shortcut != nil
        case .reset: return center.isConfigurable(command.id) && center.isCustomized(command.id)
        }
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? Request else { return }
        perform(request.action, on: request.command)
    }

    func perform(_ action: Action, on command: DesktopCommand) {
        // A filter or another window can replace the row while its menu is open.
        guard let row = items.firstIndex(of: command), center.editorCommands.contains(command),
              allows(action, for: command), let window else { return }
        focus(row)
        guard selected == command, window.firstResponder === list else { return }
        switch action {
        case .edit: onEdit?(command)
        case .add: onAdd?(command)
        case .changeWhen: beginWhen(command)
        case .remove: onRemove?(command)
        case .reset: onReset?(command)
        case .showSame: onShowSame?(command)
        case .copyID: copyText(command.id)
        case .copyTitle: copyText(command.shortcutTitle)
        case .copy:
            let entry = command.shortcut.map { ShortcutRule(command.id, $0, when: command.when).fields }
                ?? ["command": command.id, "key": ""]
            guard let data = try? JSONSerialization.data(withJSONObject: entry, options: [.prettyPrinted, .sortedKeys])
            else { NSSound.beep(); return }
            copyText(String(decoding: data, as: UTF8.self))
        }
    }

    private func copyText(_ value: String) {
        NSPasteboard.general.clearContents()
        if !NSPasteboard.general.setString(value, forType: .string) { NSSound.beep() }
    }
}
