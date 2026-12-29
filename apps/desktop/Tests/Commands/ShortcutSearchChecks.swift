import AppKit

func checkShortcutSearch() {
    let plain = DesktopCommand(id: "pane.splitRight", title: "오른쪽 분할", shortcut: CommandShortcut("d"),
                               category: "패널")
    let shifted = DesktopCommand(id: "comment.add", title: "댓글 추가", shortcut: CommandShortcut("M"))
    let unbound = DesktopCommand(id: "test.removed", title: "댓글 취소")
    func matches(_ text: String, _ command: DesktopCommand, user: Bool = false) -> Bool {
        ShortcutSearch(text).matches(command, customized: user)
    }
    precondition(matches("   ", plain))
    precondition(matches("패널 오른쪽분할", plain))
    precondition(matches(plain.shortcutTitle, plain))
    precondition(matches("  댓글  추가 ", shifted))
    precondition(matches("splitRIGHT", plain))
    precondition(matches("@command:pane.splitRight", plain))
    precondition(!matches("@command:pane.split", plain))
    precondition(!matches("@command:", plain))
    precondition(ShortcutSearch("@source:user @command:pane.splitRight").showsID(for: plain))
    precondition(ShortcutSearch("@source:default splitRIGHT").showsID(for: plain))
    precondition(!ShortcutSearch("@source:default").showsID(for: plain))
    precondition(!ShortcutSearch("오른쪽").showsID(for: plain))
    precondition(!ShortcutSearch("\"cmd+d\"").showsID(for: plain))
    precondition(matches("@source:default 댓글", shifted))
    precondition(matches("댓글 @SOURCE: system", shifted))
    precondition(!matches("@source:user", shifted))
    precondition(matches("@source:user", unbound, user: true))
    precondition(!matches("@source:default", unbound, user: true))
    precondition(!matches("\"cmd+d\"", unbound, user: true))
    precondition(!matches("\"댓글\"", shifted))
    precondition(matches("⌘M", shifted))
    precondition(matches("cmd+m", shifted))
    precondition(matches("shift", shifted))
    precondition(matches("Command + Shift + M", shifted))
    precondition(!matches("\"cmd+m\"", shifted))
    precondition(matches("\"⇧⌘M\"", shifted))
    precondition(!matches("@keybinding:cmd+m", shifted))
    precondition(matches("@keybinding:shift+cmd+m", shifted))
    precondition(matches("@keybinding:shift+meta+m", shifted))
    precondition(matches("@source:user \"cmd+d\"", plain, user: true))
    precondition(!matches("@source:user \"cmd+d\"", plain))
    precondition(!matches("@keybinding:", plain))

    let chord = CommandShortcut(first: CommandStroke("j"), second: CommandStroke("D"))
    let both = DesktopCommand(id: "test.chord", title: "두 번", shortcut: chord)
    precondition(chord.settingsLabel == "cmd+j shift+cmd+d")
    precondition(ShortcutSearch.exactQuery(for: chord) == "\"cmd+j shift+cmd+d\"")
    precondition(matches("\"cmd+j\"", both))
    precondition(matches("cmd+d", both))
    precondition(!matches("\"shift+cmd+d\"", both))
    precondition(matches("@keybinding:\"cmd+j shift+cmd+d\"", both))
    precondition(matches("\"⌘J ⇧⌘D\"", both))
    precondition(matches("\"meta+j shift+meta+d\"", both))
    precondition(!matches("\"cmd+j cmd+d\"", both))
    precondition(!matches("\"shift+cmd+d cmd+j\"", both))
    precondition(!matches("\"cmd+j shift+cmd+d d\"", both))
    precondition(!matches("\"cmd+d cmd+j\"", plain))
    precondition(!matches("\"cmd\"", plain))
    let repeated = CommandShortcut(first: CommandStroke("j"), second: CommandStroke("j"))
    let twice = DesktopCommand(id: "test.twice", title: "반복", shortcut: repeated)
    precondition(matches("\"cmd+j cmd+j\"", twice))
    precondition(!matches("\"cmd+j cmd+j\"", both))

    let conditional = DesktopCommand(id: plain.id, title: plain.title, shortcut: plain.shortcut,
                                     when: "editorTextFocus && canEdit", isUserBinding: true)
    precondition(matches("@source:user editorTextFocus", conditional, user: true))
    precondition(!matches("@source:user editorTextFocus", plain))
    let sidebar = DesktopCommand(id: conditional.id, title: conditional.title, shortcut: conditional.shortcut,
                                 when: "sideBarFocus", isUserBinding: true)
    let rows = [plain, sidebar, conditional]
    precondition(ShortcutSearch.selectedRow(in: rows, previous: plain, restoring: conditional) == 2)
    precondition(ShortcutSearch.selectedRow(in: [sidebar], previous: conditional, restoring: conditional) == nil)
    precondition(ShortcutSearch.selectedRow(in: [sidebar], previous: conditional, restoring: nil) == 0)
    precondition(ShortcutSearch.selectedRow(in: rows, previous: nil, restoring: nil) == nil)
    checkShortcutNames()
    let tied = DesktopCommand(id: "test.tie", title: plain.title, shortcut: CommandShortcut("e"),
                              category: plain.category)
    let early = DesktopCommand(id: "test.first", title: "하나", shortcut: CommandShortcut("f"), category: "메뉴")
    let sorted = [unbound, tied, plain, early].sorted(by: ShortcutSearch.comesBefore)
    precondition(sorted == [early, plain, tied, unbound])
    print("단축키 검색의 명령·출처·부분 일치·두 키 정확 일치·키 이름·정렬 통과")
}

private func checkShortcutNames() {
    let names = [
        ("\t", "tab"), ("\r", "enter"), (" ", "space"), ("\u{1b}", "escape"),
        ("\u{7f}", "backspace"), ("\u{f728}", "delete"), ("\u{f729}", "home"), ("\u{f72b}", "end"),
        ("\u{f72c}", "pageup"), ("\u{f72d}", "pagedown"), ("\u{f700}", "up"), ("\u{f701}", "down"),
        ("\u{f702}", "left"), ("\u{f703}", "right"), ("\u{f704}", "f1"), ("\u{f716}", "f19"),
        (",", ","), ("\\", "\\"), ("=", "="), ("-", "-")
    ]
    for (key, name) in names {
        let value = CommandShortcut(key, [.command, .shift, .option, .control])
        let command = DesktopCommand(id: "test.\(name)", title: "이름", shortcut: value)
        precondition(value.settingsLabel == "ctrl+shift+alt+cmd+\(name)")
        for text in [ShortcutSearch.exactQuery(for: value), "\"\(value.label)\"", "control+option+\(name)"] {
            precondition(ShortcutSearch(text).matches(command, customized: false), text)
        }
    }
}
