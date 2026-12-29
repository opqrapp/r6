import AppKit

func checkCommandBindings() {
    do {
        checkBindingChanges()
        try checkBindingRecovery()
        checkChordChanges()
        checkRecordableKeys()
        checkNewDefaults()
        checkFocusBindings()
        try checkShortcutListBinding()
        try checkSavedStrokes()
    } catch {
        preconditionFailure("단축키 설정 저장 검사 실패 \(error)")
    }
    print("단축키 변경·교환·복원, 두 키 조합·예약 키, 이전 형식과 손상된 설정 복구 통과")
}

private func checkBindingChanges() {
    let first = DesktopCommand(id: "first", title: "첫 명령", shortcut: CommandShortcut("d"))
    let second = DesktopCommand(id: "second", title: "둘째 명령", shortcut: CommandShortcut("k"))
    let unbound = DesktopCommand(id: "unbound", title: "기본 키 없음")
    let tab = DesktopCommand(id: "next", title: "다음 탭", shortcut: CommandShortcut("\t", .control))
    let palette = DesktopCommand(id: "palette", title: "명령 팔레트", shortcut: CommandShortcut("P"))
    let copy = DesktopCommand(id: "copy:", title: "복사하기", shortcut: CommandShortcut("c"))
    func loaded(_ data: Data? = nil) -> CommandBindings {
        CommandBindings(commands: [first, second, unbound, tab, palette, copy],
                        configurable: [first.id, second.id, unbound.id, tab.id], data: data)
    }

    var keys = loaded()
    precondition(!keys.isCustomized(first.id) && keys.shortcut(for: first.id) == first.shortcut)
    precondition(keys.set(nil, for: "unknown") != nil && keys.reset("unknown") != nil)
    precondition(keys.set(nil, for: copy.id) != nil && keys.reset(copy.id) != nil)
    precondition(keys.set(copy.shortcut, for: first.id)?.contains(copy.title) == true)
    precondition(keys.set(CommandShortcut("p", [.shift, .command]), for: first.id)?.contains(palette.title) == true)
    for reserved in [CommandShortcut("a", []), CommandShortcut("z", .option), CommandShortcut(" "), CommandShortcut("한"),
                     CommandShortcut("\t"), CommandShortcut("\r"), CommandShortcut("\u{1b}"), CommandShortcut("["),
                     CommandShortcut("]"), CommandShortcut("`"), CommandShortcut("4", [.shift, .command]),
                     CommandShortcut("q", [.command, .control]), CommandShortcut("u", [.command, .capsLock])] {
        precondition(keys.set(reserved, for: first.id) != nil && !keys.isCustomized(first.id))
    }

    precondition(keys.set(nil, for: first.id) == nil && keys.isCustomized(first.id))
    precondition(keys.set(first.shortcut, for: unbound.id) == nil)
    keys = loaded(keys.encoded())
    precondition(keys.shortcut(for: first.id) == nil && keys.shortcut(for: unbound.id) == first.shortcut)
    precondition(keys.reset(first.id)?.contains(unbound.title) == true && keys.shortcut(for: first.id) == nil)
    precondition(keys.reset(unbound.id) == nil && keys.reset(first.id) == nil)
    precondition(keys.set(nil, for: tab.id) == nil)
    keys = loaded(keys.encoded())
    precondition(keys.shortcut(for: tab.id) == nil && keys.reset(tab.id) == nil)
    precondition(keys.shortcut(for: tab.id) == tab.shortcut)
    let clean = keys.encoded()
    precondition(clean == nil)

    precondition(keys.set(nil, for: second.id) == nil)
    precondition(keys.set(second.shortcut, for: first.id) == nil)
    precondition(keys.set(first.shortcut, for: second.id) == nil)
    keys = loaded(keys.encoded())
    precondition(keys.shortcut(for: first.id) == second.shortcut && keys.shortcut(for: second.id) == first.shortcut)
    precondition(keys.reset(first.id) != nil && keys.reset(second.id) != nil)
}

private func checkBindingRecovery() throws {
    let a = DesktopCommand(id: "a", title: "첫째", shortcut: CommandShortcut("k"))
    let b = DesktopCommand(id: "b", title: "둘째", shortcut: CommandShortcut("d"))
    let c = DesktopCommand(id: "c", title: "셋째", shortcut: CommandShortcut("u"))
    let other = DesktopCommand(id: "other", title: "다른 기능")
    let changed = CommandShortcut("j", [.command, .option])
    let configurable: Set<String> = [a.id, b.id, c.id, other.id]
    var old = CommandBindings(commands: [a, b, c, other], configurable: configurable)
    precondition(old.set(CommandShortcut("y"), for: a.id) == nil)
    precondition(old.set(a.shortcut, for: b.id) == nil)
    precondition(old.set(changed, for: other.id) == nil)
    let saved = old.encoded()!

    // A new fixed key displaces the first override. Its fallback now displaces the second.
    let fixed = DesktopCommand(id: "new", title: "새 명령", shortcut: CommandShortcut("y"))
    let renamed = DesktopCommand(id: c.id, title: "새 제목", shortcut: CommandShortcut("i"))
    for commands in [[a, b, renamed, fixed, other], [fixed, other, b, a, renamed]] {
        let keys = CommandBindings(commands: commands, configurable: configurable, data: saved)
        precondition(keys.shortcut(for: a.id) == a.shortcut && keys.shortcut(for: b.id) == b.shortcut)
        precondition(keys.shortcut(for: renamed.id) == renamed.shortcut && keys.shortcut(for: other.id) == changed)
        precondition(!keys.isCustomized(a.id) && !keys.isCustomized(b.id))
    }

    let damaged: [String: Any] = [
        a.id: ["key": "long", "modifiers": 0], b.id: ["key": "[", "modifiers": NSEvent.ModifierFlags.command.rawValue],
        c.id: NSNull(), fixed.id: NSNull(), other.id: ["key": "j", "modifiers": changed.modifiers.rawValue]
    ]
    let data = try JSONSerialization.data(withJSONObject: damaged)
    let commands = [a, b, c, other, fixed]
    let repaired = CommandBindings(commands: commands, configurable: configurable, data: data)
    precondition(!repaired.isCustomized(a.id) && !repaired.isCustomized(b.id) && !repaired.isCustomized(fixed.id))
    precondition(repaired.shortcut(for: c.id) == nil && repaired.shortcut(for: other.id) == changed)
    // Two stale overrides can claim the same key. Menu order decides which one survives.
    let binding: [String: Any] = ["key": "j", "modifiers": changed.modifiers.rawValue]
    let duplicate = try JSONSerialization.data(withJSONObject: [a.id: binding, b.id: binding])
    let resolved = CommandBindings(commands: commands, configurable: configurable, data: duplicate)
    precondition(resolved.shortcut(for: a.id) == changed && resolved.shortcut(for: b.id) == b.shortcut)
    for bad in [Data("{".utf8), Data("[]".utf8), data + Data(repeating: 32, count: 70_000)] {
        let loaded = CommandBindings(commands: commands, configurable: configurable, data: bad)
        let result = loaded.encoded()
        precondition(result == nil)
    }
}

private func checkChordChanges() {
    let find = FindCommands.open
    let settings = DesktopCommand.keyboardShortcuts
    let comment = CommentCommands.add
    let commands = [find, settings, comment]
    func loaded(_ data: Data? = nil) -> CommandBindings {
        CommandBindings(commands: commands, configurable: Set(commands.map(\.id)), data: data)
    }
    let prefix = CommandStroke("k")
    let one = CommandShortcut(first: prefix, second: CommandStroke("s"))
    let two = CommandShortcut(first: prefix, second: prefix)

    var keys = loaded()
    precondition(keys.set(one, for: settings.id)?.contains(find.title) == true)
    precondition(!keys.isCustomized(settings.id))
    precondition(keys.set(nil, for: find.id) == nil)
    precondition(keys.set(one, for: settings.id) == nil && keys.set(two, for: comment.id) == nil)
    keys = loaded(keys.encoded())
    precondition(keys.shortcut(for: find.id) == nil)
    precondition(keys.shortcut(for: settings.id) == one && keys.shortcut(for: comment.id) == two)
    precondition(keys.set(two, for: settings.id)?.contains(comment.title) == true)
    precondition(keys.shortcut(for: settings.id) == one)
    precondition(keys.reset(find.id)?.contains(settings.title) == true)
    precondition(keys.reset(settings.id) == nil && keys.reset(find.id)?.contains(comment.title) == true)
    precondition(keys.reset(comment.id) == nil && keys.reset(find.id) == nil)
    let clean = keys.encoded()
    precondition(clean == nil)
}

private func checkRecordableKeys() {
    let command = DesktopCommand.keyboardShortcuts
    let first = CommandStroke("j")
    let valid = [
        CommandShortcut("a", .control), CommandShortcut("\u{f704}", []), CommandShortcut("\u{f716}", .shift),
        CommandShortcut("\u{f700}", [.control, .option]), CommandShortcut("\t", .control),
        CommandShortcut(first: first, second: CommandStroke("s", [])),
        CommandShortcut(first: first, second: CommandStroke(" ", [])),
        CommandShortcut(first: first, second: CommandStroke("\r", .command))
    ]
    let blockedSecond = [
        CommandStroke("\r", []), CommandStroke("\u{1b}", []), CommandStroke("\t"),
        CommandStroke("q", [.command, .shift]), CommandStroke(" "), CommandStroke("한", []),
        CommandStroke("x", [.command, .capsLock])
    ]
    let blocked = [
        CommandShortcut("\u{f717}", []), CommandShortcut("a", .shift), CommandShortcut("d", [.command, .option]),
        CommandShortcut(first: CommandStroke("j", []), second: CommandStroke("s")),
        CommandShortcut(first: CommandStroke("["), second: CommandStroke("s"))
    ] + blockedSecond.map { CommandShortcut(first: first, second: $0) }

    var keys = CommandBindings(commands: [command], configurable: [command.id])
    for shortcut in valid {
        precondition(keys.set(shortcut, for: command.id) == nil, shortcut.label)
        let restored = CommandBindings(commands: [command], configurable: [command.id], data: keys.encoded())
        precondition(restored.shortcut(for: command.id) == shortcut, shortcut.label)
    }
    for shortcut in blocked {
        precondition(keys.set(shortcut, for: command.id) != nil, shortcut.label)
        precondition(keys.shortcut(for: command.id) == valid.last)
    }
}

private func checkNewDefaults() {
    let a = CommentCommands.add
    let b = DesktopCommand.keyboardShortcuts
    let ids: Set<String> = [a.id, b.id]
    let prefix = CommandStroke("j")
    let single = CommandShortcut(first: prefix)
    let one = CommandShortcut(first: prefix, second: CommandStroke("s"))
    let two = CommandShortcut(first: prefix, second: CommandStroke("d", []))
    var keys = CommandBindings(commands: [a, b], configurable: ids)
    precondition(keys.set(single, for: a.id) == nil)
    let singleData = keys.encoded()
    precondition(keys.set(one, for: a.id) == nil && keys.set(two, for: b.id) == nil)
    let chordData = keys.encoded()

    // A new single key displaces all chords starting with it. A new chord only displaces its own conflicts.
    for shortcut in [single, one] {
        let added = DesktopCommand(id: "added", title: "추가", shortcut: shortcut)
        for commands in [[added, a, b], [a, b, added]] {
            let restored = CommandBindings(commands: commands, configurable: ids, data: chordData)
            precondition(restored.shortcut(for: added.id) == shortcut)
            precondition(restored.shortcut(for: a.id) == a.shortcut)
            precondition(restored.shortcut(for: b.id) == (shortcut == single ? b.shortcut : two))
            let previous = CommandBindings(commands: commands, configurable: ids, data: singleData)
            precondition(previous.shortcut(for: added.id) == shortcut && !previous.isCustomized(a.id))
        }
    }
}

private func checkFocusBindings() {
    let out = DesktopCommand.focusOut
    let parent = DesktopCommand.focusParent
    let saved = Data("""
    [
      {"command":"-outline.focusOut","key":"cmd+alt+left"},
      {"command":"outline.focusOut","key":"cmd+j","when":"canEdit"}
    ]
    """.utf8)
    var keys = CommandBindings(commands: [out, parent], configurable: [out.id, parent.id], data: saved)
    precondition(!keys.recovered && keys.encoded() == saved && keys.shortcut(for: parent.id) == nil)
    let resolver = ShortcutResolver(keys)
    precondition(resolver.menu[out.id] == nil && resolver.resolve(CommandStroke("j"), context: [:]) == nil)
    precondition(resolver.resolve(CommandStroke("j"), context: ["canEdit": "true"]) == .single(out.id))
    precondition(keys.set(out.shortcut, for: parent.id) == nil)
    precondition(ShortcutResolver(keys).menu[parent.id] == out.shortcut && keys.reset(out.id) != nil)
}

private func checkShortcutListBinding() throws {
    let list = DesktopCommand.keyboardShortcuts
    let inbox = DesktopCommand.inbox
    let slash = CommandShortcut("/")
    let alternate = CommandShortcut(",", [.command, .option])
    func loaded(_ data: Data? = nil) -> CommandBindings {
        CommandBindings(commands: [list, inbox], configurable: [list.id, inbox.id], data: data)
    }

    var keys = loaded()
    precondition(ShortcutResolver(keys).menu[list.id] == slash)
    precondition(keys.set(slash, for: inbox.id)?.contains(list.title) == true)
    precondition(keys.change(list, shortcut: alternate, when: "", adding: true) == nil)
    keys = loaded(keys.encoded())
    let resolver = ShortcutResolver(keys)
    precondition(resolver.menu[list.id] == alternate && resolver.resolve(slash.first, context: [:]) == .single(list.id))
    precondition(resolver.activeKeys(in: keys.rows, context: [:])[list.id] == [alternate, slash])

    for name in ["cmd+/", "cmd+/ cmd+s"] {
        let saved = Data("""
        [ /* keep */ {"command":"view.toggleInbox","key":"\(name)"} ]
        """.utf8)
        keys = loaded(saved)
        precondition(!keys.recovered && keys.encoded() == saved)
        precondition(keys.shortcut(for: list.id) == nil && keys.shortcut(for: inbox.id) == CommandShortcut(settings: name))
        let empty = keys.rows.first { $0.id == list.id }!
        precondition(keys.change(empty, shortcut: alternate, when: "") == nil)
        keys = loaded(keys.encoded())
        precondition(keys.json.contains("/* keep */") && keys.shortcut(for: list.id) == alternate)
        precondition(keys.reset(list.id)?.contains(inbox.title) == true)
        precondition(keys.shortcut(for: list.id) == alternate)
        precondition(keys.reset(inbox.id) == nil && keys.rows.contains(list))
    }

    let assigned = #"[{"command":"app.keyboardShortcuts","key":"cmd+/"}]"#
    keys = loaded(Data(assigned.utf8))
    let row = keys.rows.first { $0.id == list.id }!
    precondition(!keys.recovered && row.isUserBinding && row.shortcut == slash)
    precondition(keys.change(row, shortcut: nil, when: "") == nil)
    keys = loaded(keys.encoded())
    precondition(keys.shortcut(for: list.id) == nil && keys.set(slash, for: inbox.id) == nil)
    precondition(keys.reset(list.id)?.contains(inbox.title) == true)

    let conditional = #"[{"command":"view.toggleInbox","key":"cmd+/","when":"canEdit"}]"#
    let context = ShortcutResolver(loaded(Data(conditional.utf8)))
    precondition(context.resolve(slash.first, context: [:]) == .single(list.id))
    precondition(context.resolve(slash.first, context: ["canEdit": "true"]) == .single(inbox.id))

    let old: [String: Any] = [inbox.id: ["key": "/", "modifiers": NSEvent.ModifierFlags.command.rawValue]]
    keys = loaded(try JSONSerialization.data(withJSONObject: old))
    precondition(keys.shortcut(for: inbox.id) == slash && keys.shortcut(for: list.id) == nil)
}

private func checkSavedStrokes() throws {
    let a = CommentCommands.add
    let b = DesktopCommand.keyboardShortcuts
    let commands = [a, b]
    let command = NSEvent.ModifierFlags.command.rawValue
    let legacy: [String: Any] = ["key": "j", "modifiers": command]
    let broken: [Any] = [
        NSNull(), "s", ["key": "s"], ["modifiers": 0], ["key": "long", "modifiers": 0],
        ["key": "s", "modifiers": false], ["key": "s", "modifiers": -1],
        ["key": "\r", "modifiers": 0], ["key": "\t", "modifiers": command]
    ]
    for second in broken {
        let damaged: [String: Any] = ["key": "u", "modifiers": command, "second": second]
        let data = try JSONSerialization.data(withJSONObject: [a.id: damaged, b.id: legacy])
        let restored = CommandBindings(commands: commands, configurable: [a.id, b.id], data: data)
        // A malformed second key must not silently turn ⌘U into an immediate action.
        precondition(restored.shortcut(for: a.id) == a.shortcut, "\(second)")
        precondition(restored.shortcut(for: b.id) == CommandShortcut("j"))
        let clean = restored.encoded()
        let reloaded = CommandBindings(commands: commands, configurable: [a.id, b.id], data: clean)
        precondition(!reloaded.isCustomized(a.id) && reloaded.shortcut(for: b.id) == CommandShortcut("j"))
    }
}
