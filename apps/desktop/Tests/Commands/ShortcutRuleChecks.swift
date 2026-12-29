import AppKit

func checkShortcutRules() {
    do {
        try checkRuleEdits()
        try checkRuleJSON()
        try checkRuleRecovery()
        try checkRuleResolution()
        try checkRuleKeyNames()
    } catch {
        preconditionFailure("단축키 규칙 검사 실패 \(error.localizedDescription)")
    }
    print("단축키 다중 행 편집·JSONC 저장·이전 설정 복구·조건별 우선순위와 메뉴 분기 통과")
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

private func checkRuleEdits() throws {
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
    precondition(bindings.conditions.isEmpty && bindings.edits.isEmpty && bindings.json == "[]")

    precondition(bindings.change(original, shortcut: nil, when: "") == nil)
    let removed = bindings.rows.first { $0.id == original.id }!
    precondition(removed.shortcut == nil && removed.isUserBinding)
    precondition(bindings.change(removed, shortcut: original.shortcut, when: "") == nil)
    precondition(!bindings.isCustomized("split") && bindings.json == "[]")

    let explicit = #"""
    [
      {"command":"-split","key":"cmd+d"},
      {"command":"panel","key":"cmd+d","when":"canEdit"},
      {"command":"split","key":"cmd+d"}
    ]
    """#
    try bindings.replaceJSON(explicit)
    let split = bindings.rows.first { $0.id == "split" }!
    precondition(bindings.change(split, shortcut: split.shortcut, when: "  ") == nil)
    precondition(bindings.json == explicit)
    let choice = ShortcutResolver(bindings).resolve(CommandStroke("d"), context: ["canEdit": "true"])
    precondition(choice == .single("split"))

    // Clearing just the condition must not demote an explicit key below earlier matches.
    for earlier in ["cmd+d", "cmd+d s"] {
        try bindings.replaceJSON("""
        [
          {"command":"-split","key":"cmd+d"},
          {"command":"panel","key":"\(earlier)","when":"canEdit"},
          // split note
          {"command":"split","key":"cmd+d","when":"editorFocus"}
        ]
        """)
        let row = bindings.rows.first { $0.id == "split" }!
        precondition(bindings.change(row, shortcut: row.shortcut, when: "") == nil)
        let saved = ruleBindings(bindings.encoded())
        let notes = ShortcutRulesJSON.comments(in: saved.json, replacing: saved.edits, with: saved.edits)
        precondition(notes == [2: ["// split note"]])
        let winner = ShortcutResolver(saved).resolve(CommandStroke("d"), context: ["canEdit": "true"])
        precondition(winner == .single("split"))
    }

    try bindings.replaceJSON(#"[{"command":"-split","key":"cmd+d"},{"command":"split","key":"cmd+j"}]"#)
    let alternate = bindings.rows.first { $0.id == "split" }!
    precondition(bindings.change(alternate, shortcut: original.shortcut, when: "", adding: true) == nil)
    precondition(bindings.rows.filter { $0.id == "split" }.map(\.shortcut) == [key, original.shortcut])
}

private func checkRuleJSON() throws {
    let json = #"""
    [
      // Keep this comment and the user's spacing.
      { "key": "cmd+d", "command": "-split" },
      { "key": "cmd+j cmd+d", "command": "split", "when": "resourceExtname =~ /^\\.md$/i" },
      /* another binding */ { "key": "control+f", "command": "find" },
    ]
    """#
    var bindings = ruleBindings()
    try bindings.replaceJSON(json)
    let bytes = bindings.encoded()
    precondition(bytes == Data(json.utf8))
    let original = ruleBindings(bytes)
    precondition(!original.recovered && original.json == json && original.rows == bindings.rows)
    precondition(original.edits == bindings.edits && original.conditions == bindings.conditions)
    let formatted = try ShortcutRulesJSON.format(bindings.edits)
    let parsed = try ShortcutRulesJSON.parse(formatted)
    precondition(parsed == original.edits && formatted.contains("ctrl+f"))
    precondition(!bindings.rows.contains { $0.id == "split" && !$0.isUserBinding })

    var edited = original
    let find = edited.rows.first { $0.id == "find" && $0.isUserBinding }!
    precondition(edited.change(find, shortcut: CommandShortcut("j"), when: "canEdit") == nil)
    precondition(edited.json.contains("// Keep this comment") && edited.json.contains("/* another binding */"))
    let reread = try ShortcutRulesJSON.parse(edited.json)
    precondition(reread == edited.edits && reread[2].when == "canEdit")
    let quoted = #"[{"key":"cmd+/","command":"find","when":"activeEditor == '}//' /*literal*/"}]"#
    let notes = ShortcutRulesJSON.comments(in: quoted + " // 실제 주석", replacing: [], with: [])
    precondition(notes == [0: ["// 실제 주석"]])
    precondition(edited.reset("find") == nil && edited.json.contains("/* another binding */"))

    let annotated = #"""
    [
      {"command":"split","key":"cmd+j"} /* before comma */, // split note
      /* find note */ {"command":"find","key":"ctrl+f"}
    ]
    """#
    try edited.replaceJSON(annotated)
    precondition(edited.reset("split") == nil)
    let remaining = ShortcutRulesJSON.comments(in: edited.json, replacing: edited.edits, with: edited.edits)
    precondition(remaining == [0: ["/* find note */"], 1: ["/* before comma */", "// split note"]])

    for separator in ["\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}"] {
        let note = "// 설명\(separator)초안 } \""
        try edited.replaceJSON(note + "\n" + #"[{"command":"split","key":"cmd+j"}]"#)
        precondition(edited.reset("split") == nil)
        precondition(edited.json == "[\n  \(note)\n]")
    }

    let repeated = Array(repeating: #"{"key":"cmd+j","command":"panel"}"#,
                         count: ShortcutRulesJSON.maxRules + 1).joined(separator: ",")
    let invalid = [
        "[", "{}", "[null]", "[]".padding(toLength: ShortcutRulesJSON.maxBytes + 1, withPad: " ", startingAt: 0),
        "[\(repeated)]",
        #"[{"key":"cmd+j","command":"panel","when":"isMac && canEdit"},{"key":"cmd+j","command":"find","when":"isMac&&canEdit"}]"#,
        #"[{"command":"find"}]"#, #"[{"key":"cmd+j"}]"#, #"[{"key":"cmd+j","command":"find","when":true}]"#,
        #"[{"key":"cmd+j","command":"find","args":"unused"}]"#,
        #"[{"key":"cmd+","command":"find"}]"#, #"[{"key":"j","command":"find"}]"#,
        #"[{"key":"cmd+tab","command":"find"}]"#, #"[{"key":"cmd+j","command":"missing"}]"#,
        #"[{"key":"cmd+j","command":"copy:"}]"#, #"[{"key":"cmd+c","command":"-copy:"}]"#,
        #"[{"key":"cmd+c","command":"panel","when":"canEdit"}]"#,
        #"[{"key":"cmd+c d","command":"panel","when":"isMac"}]"#,
        #"[{"key":"cmd+j","command":"find","when":"noSuchKey"}]"#,
        #"[{"key":"cmd+d","command":"-split"},{"key":"cmd+a","command":"panel","when":"canEdit &&"}]"#,
        #"[{"key":"cmd+k","command":"-split"}]"#,
        #"[{"key":"cmd+d","command":"-split","when":"isMac"}]"#,
        #"[{"key":"cmd+d","command":"-split"},{"key":"cmd+d","command":"-split"}]"#,
        #"[{"key":"cmd+j","command":"panel","when":"isMac"},{"key":"command+j","command":"find","when":" isMac "}]"#,
        #"[{"key":"cmd+j","command":"panel","when":"isMac"},{"key":"cmd+j d","command":"find","when":"isMac"}]"#
    ]
    for candidate in invalid {
        do {
            try bindings.replaceJSON(candidate)
            preconditionFailure("잘못된 단축키 저장 \(candidate.prefix(120))")
        } catch {
            precondition(!error.localizedDescription.isEmpty)
        }
        precondition(bindings.json == original.json && bindings.rows == original.rows)
        precondition(bindings.edits == original.edits && bindings.conditions == original.conditions)
        precondition(!bindings.recovered)
    }
}

private func checkRuleRecovery() throws {
    for prefix in ["// 주석\n", " /* 주석 */ "] {
        let damaged = prefix + #"[{"command":"panel","key":"cmd+j"}"#
        var saved = ruleBindings(Data(damaged.utf8))
        precondition(saved.recovered && saved.json == damaged && saved.reset("panel") != nil)
        try saved.replaceJSON(damaged + "]")
        precondition(!saved.recovered && saved.shortcut(for: "panel") == CommandShortcut("j"))
    }
    let legacy: [String: Any] = [
        "split": NSNull(), "panel": ["key": "d", "modifiers": NSEvent.ModifierFlags.command.rawValue],
        "find": ["key": "j", "modifiers": NSEvent.ModifierFlags.control.rawValue,
                 "second": ["key": "f", "modifiers": 0]],
        "copy:": NSNull()
    ]
    let old = try JSONSerialization.data(withJSONObject: legacy)
    let migrated = ruleBindings(old)
    precondition(!migrated.recovered && migrated.json.hasPrefix("["))
    precondition(migrated.shortcut(for: "split") == nil && migrated.shortcut(for: "panel") == CommandShortcut("d"))
    precondition(migrated.shortcut(for: "find") == CommandShortcut(settings: "ctrl+j f"))
    precondition(!migrated.isCustomized("copy:"))
    let reloaded = ruleBindings(migrated.encoded())
    precondition(reloaded.edits == migrated.edits && reloaded.rows == migrated.rows)

    let obsolete = #"[{"command":"removed","key":"cmd+r"},{"command":"panel","key":"cmd+j"}]"#
    var repaired = ruleBindings(Data(obsolete.utf8))
    precondition(repaired.recovered && repaired.json == obsolete && repaired.shortcut(for: "panel") == CommandShortcut("j"))
    precondition(repaired.reset("panel") != nil && repaired.json == obsolete)
    try repaired.replaceJSON(#"[{"command":"panel","key":"cmd+j"}]"#)
    precondition(!repaired.recovered && repaired.reset("panel") == nil)
}

private func checkRuleResolution() throws {
    var bindings = ruleBindings()
    let original = ShortcutResolver(bindings)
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
    try bindings.replaceJSON(ShortcutRulesJSON.format(rules))
    bindings = ruleBindings(bindings.encoded())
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

    try bindings.replaceJSON(ShortcutRulesJSON.format(rules.reversed()))
    let reversed = ShortcutResolver(bindings)
    precondition(reversed.resolve(d, context: edit) == .single("panel"))
    precondition(reversed.resolve(k, context: ["canEdit": "true", "inCodeBlock": "true"]) == .chord([x: "split"]))
}

private func checkRuleKeyNames() throws {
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

    let names = ["left", "right", "up", "down", "tab", "space", "enter", "backspace", "delete",
                 "home", "end", "pageup", "pagedown", "\\", "'", "/", "[", "]"] + (1...19).map { "f\($0)" }
    for name in names {
        let key = CommandShortcut(settings: "cmd+j \(name)")!
        let rules = [ShortcutRule("panel", key)]
        let restored = try ShortcutRulesJSON.parse(ShortcutRulesJSON.format(rules))
        precondition(restored == rules && key.settingsLabel == "cmd+j \(name)", name)
    }
}
