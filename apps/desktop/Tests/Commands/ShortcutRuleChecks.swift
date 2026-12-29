import AppKit

func checkShortcutRules() {
    do {
        checkRuleEdits()
        try checkRuleStorage()
        try checkRuleRecovery()
        checkRuleResolution()
        checkRuleKeyNames()
    } catch {
        preconditionFailure("단축키 규칙 검사 실패 \(error.localizedDescription)")
    }
    print("단축키 다중 행 편집·저장·이전 설정 복구·조건별 우선순위와 메뉴 분기 통과")
}

private func ruleBindings(_ data: Data? = nil) -> CommandBindings {
    let commands = [
        DesktopCommand(id: "split", title: "분할", shortcut: CommandShortcut("d")),
        DesktopCommand(id: "find", title: "찾기", shortcut: CommandShortcut("k")),
        DesktopCommand(id: "comment", title: "댓글", shortcut: CommandShortcut("M")),
        DesktopCommand(id: "panel", title: "패널"),
        DesktopCommand(id: "copy:", title: "복사", shortcut: CommandShortcut("c"))
    ]
    return CommandBindings(commands: commands, configurable: ["split", "find", "comment", "panel"], data: data)
}

private func checkRuleEdits() {
    var bindings = ruleBindings()
    let original = bindings.rows.first { $0.id == "split" }!
    let fixed = bindings.rows.first { $0.id == "copy:" }!
    let key = CommandShortcut("j")
    precondition(bindings.change(fixed, shortcut: nil, when: "") != nil)
    precondition(bindings.change(original, shortcut: key, when: "canEdit", adding: true) == nil)
    precondition(bindings.change(original, shortcut: key, when: "!canEdit", adding: true) == nil)
    let rows = bindings.rows.filter { $0.id == original.id }
    precondition(rows.count == 3 && rows[0] == original && rows[1].isUserBinding && rows[2].isUserBinding)
    precondition(rows.map(\.when) == ["", "canEdit", "!canEdit"])

    // Editing one of two identical keys must keep both its position and the other row.
    precondition(bindings.change(rows[1], shortcut: key, when: " !canEdit ") != nil)
    precondition(bindings.change(rows[1], shortcut: key, when: "canEdit &&") != nil)
    precondition(bindings.rows.filter { $0.id == original.id } == rows)
    precondition(bindings.change(rows[1], shortcut: key, when: "editorTextFocus") == nil)
    precondition(bindings.change(rows[1], shortcut: nil, when: "") != nil)
    precondition(bindings.edits.map(\.when) == ["editorTextFocus", "!canEdit"])
    precondition(bindings.change(rows[2], shortcut: nil, when: "") == nil)
    precondition(bindings.edits == [ShortcutRule("split", key, when: "editorTextFocus")])

    // Adding a condition to a default must also suppress the unconditional default.
    precondition(bindings.change(original, shortcut: original.shortcut, when: "canEdit") == nil)
    bindings = ruleBindings(bindings.encoded())
    let resolver = ShortcutResolver(bindings)
    precondition(resolver.menu["split"] == nil && resolver.resolve(CommandStroke("d"), context: [:]) == nil)
    precondition(resolver.resolve(CommandStroke("d"), context: ["canEdit": "true"]) == .single("split"))
    precondition(bindings.reset("split") == nil && !bindings.isCustomized("split"))
    precondition(bindings.rows.filter { $0.id == original.id } == [original])
    precondition(bindings.conditions.isEmpty && bindings.edits.isEmpty && bindings.encoded() == nil)

    precondition(bindings.change(original, shortcut: nil, when: "") == nil)
    let removed = bindings.rows.first { $0.id == original.id }!
    precondition(removed.shortcut == nil && removed.isUserBinding)
    precondition(bindings.change(removed, shortcut: original.shortcut, when: "") == nil)
    precondition(!bindings.isCustomized("split") && bindings.encoded() == nil)

    // Clearing and reconfirming a condition must keep an explicit key above earlier matches.
    for earlier in ["cmd+d", "cmd+d s"] {
        bindings = ruleBindings()
        let panel = bindings.rows.first { $0.id == "panel" }!
        let shortcut = CommandShortcut(settings: earlier)!
        precondition(bindings.change(panel, shortcut: shortcut, when: "canEdit") == nil)
        precondition(bindings.change(original, shortcut: original.shortcut, when: "editorFocus") == nil)
        let row = bindings.rows.first { $0.id == "split" }!
        precondition(bindings.change(row, shortcut: row.shortcut, when: "") == nil)
        let explicit = bindings.rows.first { $0.id == "split" }!
        let edits = bindings.edits
        precondition(explicit.isUserBinding && explicit.when.isEmpty)
        precondition(bindings.change(explicit, shortcut: explicit.shortcut, when: "  ") == nil)
        precondition(bindings.edits == edits)
        let saved = ruleBindings(bindings.encoded())
        let winner = ShortcutResolver(saved).resolve(CommandStroke("d"), context: ["canEdit": "true"])
        precondition(winner == .single("split"))
    }

    bindings = ruleBindings()
    precondition(bindings.change(original, shortcut: key, when: "") == nil)
    let alternate = bindings.rows.first { $0.id == "split" }!
    precondition(bindings.change(alternate, shortcut: original.shortcut, when: "", adding: true) == nil)
    precondition(bindings.rows.filter { $0.id == "split" }.map(\.shortcut) == [key, original.shortcut])
}

private func checkRuleStorage() throws {
    var bindings = ruleBindings()
    let panel = bindings.rows.first { $0.id == "panel" }!
    let split = bindings.rows.first { $0.id == "split" }!
    let chord = CommandShortcut(settings: "cmd+j cmd+d")!
    precondition(bindings.change(split, shortcut: chord, when: "isMac && canEdit") == nil)
    let bytes = bindings.encoded()!
    var format = PropertyListSerialization.PropertyListFormat.xml
    _ = try PropertyListSerialization.propertyList(from: bytes, options: [], format: &format)
    precondition(format == .binary)
    let saved = ruleBindings(bytes)
    precondition(!saved.recovered && saved.rows == bindings.rows)
    precondition(saved.edits == bindings.edits && saved.conditions == bindings.conditions)
    precondition(!saved.rows.contains { $0.id == "split" && !$0.isUserBinding })

    // Equivalent conditions conflict even if the spacing differs. Fixed shortcuts always win.
    for key in ["cmd+j", "cmd+j cmd+d", "cmd+c", "cmd+c d"] {
        let shortcut = CommandShortcut(settings: key)!
        precondition(bindings.change(panel, shortcut: shortcut, when: "isMac&&canEdit") != nil)
        precondition(bindings.encoded() == bytes && bindings.rows == saved.rows)
        precondition(bindings.edits == saved.edits && bindings.conditions == saved.conditions)
    }

    var damaged = ruleBindings(bytes.prefix(8))
    precondition(damaged.recovered && damaged.edits.isEmpty)
    precondition(damaged.change(panel, shortcut: chord, when: "") == nil)
    precondition(!damaged.recovered && ruleBindings(damaged.encoded()).shortcut(for: "panel") == chord)
}

private func checkRuleRecovery() throws {
    let legacy: [String: Any] = [
        "split": NSNull(), "panel": ["key": "d", "modifiers": NSEvent.ModifierFlags.command.rawValue],
        "find": ["key": "j", "modifiers": NSEvent.ModifierFlags.control.rawValue,
                 "second": ["key": "f", "modifiers": 0]],
        "copy:": NSNull()
    ]
    let old = try JSONSerialization.data(withJSONObject: legacy)
    let migrated = ruleBindings(old)
    precondition(!migrated.recovered)
    precondition(migrated.shortcut(for: "split") == nil && migrated.shortcut(for: "panel") == CommandShortcut("d"))
    precondition(migrated.shortcut(for: "find") == CommandShortcut(settings: "ctrl+j f"))
    precondition(!migrated.isCustomized("copy:"))
    let reloaded = ruleBindings(migrated.encoded())
    precondition(reloaded.edits == migrated.edits && reloaded.rows == migrated.rows)

    let previous = #"""
    [
      // User-defined shortcuts saved by v2.
      {"command":"-split","key":"cmd+d"},
      {"command":"split","key":"cmd+j cmd+d","when":"resourceExtname =~ /^\\.md$/i"},
      {"command":"removed","key":"cmd+r"},
      {"command":"panel","key":"control+f"},
    ]
    """#
    var repaired = ruleBindings(Data(previous.utf8))
    let split = repaired.rows.first { $0.id == "split" }!
    let panel = repaired.rows.first { $0.id == "panel" }!
    precondition(repaired.recovered && !repaired.isCustomized("removed"))
    precondition(split.shortcut == CommandShortcut(settings: "cmd+j cmd+d"))
    let resolver = ShortcutResolver(repaired)
    precondition(resolver.matches(split, context: ["resourceExtname": ".MD"]) && !resolver.matches(split, context: [:]))
    precondition(panel.shortcut == CommandShortcut("f", .control))
    precondition(repaired.change(panel, shortcut: CommandShortcut("r"), when: "") == nil)
    precondition(!repaired.recovered)
    let saved = ruleBindings(repaired.encoded())
    precondition(!saved.recovered && saved.rows.contains(split) && saved.shortcut(for: "panel") == CommandShortcut("r"))
}

private func checkRuleResolution() {
    let original = ShortcutResolver(ruleBindings())
    precondition(original.isEmpty && original.menu["find"] == CommandShortcut("k"))
    let rules = [
        ShortcutRule("panel", CommandShortcut("d"), when: "editorTextFocus"),
        ShortcutRule("comment", CommandShortcut("d"), when: "editorTextFocus && canEdit"),
        ShortcutRule("panel", CommandShortcut(settings: "cmd+k cmd+x")!, when: "editorTextFocus"),
        ShortcutRule("split", CommandShortcut(settings: "cmd+k cmd+x")!, when: "canEdit"),
        ShortcutRule("comment", CommandShortcut(settings: "cmd+k x")!, when: "isMac"),
        ShortcutRule("panel", CommandShortcut("k"), when: "inCodeBlock"),
        ShortcutRule("panel", CommandShortcut("j"), when: "isPrivateTab")
    ]
    func saved(_ rules: [ShortcutRule]) -> CommandBindings {
        var bindings = ruleBindings()
        for rule in rules {
            let row = bindings.rows.first { $0.id == rule.id }!
            precondition(bindings.change(row, shortcut: rule.shortcut, when: rule.when, adding: true) == nil)
        }
        let restored = ruleBindings(bindings.encoded())
        precondition(restored.edits == rules)
        return restored
    }
    let bindings = saved(rules)
    let resolver = ShortcutResolver(bindings)
    let view = ["editorTextFocus": "true", "canEdit": "false"]
    let edit = ["editorTextFocus": "true", "canEdit": "true", "isMac": "true"]
    let d = CommandStroke("d")
    let k = CommandStroke("k")
    let x = CommandStroke("x")
    // A native key equivalent could otherwise win before either the condition or its fallback is checked.
    precondition(resolver.menu["split"] == nil && resolver.menu["find"] == nil && resolver.menu["panel"] == nil)
    precondition(resolver.menu["comment"] == CommandShortcut("M"))
    precondition(resolver.resolve(d, context: [:]) == .single("split"))
    precondition(resolver.resolve(d, context: view) == .single("panel"))
    precondition(resolver.resolve(d, context: edit) == .single("comment"))
    let active = resolver.activeKeys(in: bindings.rows, context: edit)
    precondition(active["comment"]?.contains(CommandShortcut("M")) == true)
    precondition(active["comment"]?.contains(CommandShortcut("d")) == true)
    precondition(active["split"] == [CommandShortcut(first: k, second: x)])
    precondition(resolver.resolve(k, context: [:]) == .single("find"))
    precondition(resolver.resolve(k, context: view) == .chord([x: "panel"]))
    precondition(resolver.resolve(k, context: edit) == .chord([x: "split", CommandStroke("x", []): "comment"]))
    precondition(resolver.resolve(k, context: ["canEdit": "true", "inCodeBlock": "true"]) == .single("panel"))
    precondition(resolver.resolve(CommandStroke("j"), context: edit) == nil)
    precondition(resolver.resolve(CommandStroke("j"), context: ["isPrivateTab": "true"]) == .single("panel"))

    let reversed = ShortcutResolver(saved(rules.reversed()))
    precondition(reversed.resolve(d, context: edit) == .single("panel"))
    precondition(reversed.resolve(k, context: ["canEdit": "true", "inCodeBlock": "true"]) == .chord([x: "split"]))
}

private func checkRuleKeyNames() {
    let aliases = [
        "  meta+OPTION+ctrl+SHIFT+S  ": "ctrl+shift+alt+cmd+s",
        "Control+J    Command+Return": "ctrl+j cmd+enter",
        "Cmd+Esc": "cmd+escape", "cmd+,": "cmd+,", "cmd+j F19": "cmd+j f19"
    ]
    for (input, canonical) in aliases {
        precondition(CommandShortcut(settings: input)?.settingsLabel == canonical, input)
    }
    for invalid in ["", "cmd", "cmd+", "cmd++j", "cmd+command+j", "cmd+j s t", "f20", "unknown+x"] {
        precondition(CommandShortcut(settings: invalid) == nil, invalid)
    }

    let names = ["left", "right", "up", "down", "tab", "space", "cmd+enter", "backspace", "delete",
                 "home", "end", "pageup", "pagedown", "\\", "'", "/", "[", "]"] + (1...19).map { "f\($0)" }
    for name in names {
        let label = "cmd+j \(name)"
        let key = CommandShortcut(settings: label)!
        var bindings = ruleBindings()
        precondition(bindings.set(key, for: "panel") == nil, name)
        let restored = ruleBindings(bindings.encoded())
        precondition(restored.shortcut(for: "panel") == key && key.settingsLabel == label, name)
    }
}
