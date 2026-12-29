import AppKit

let builtInCommandDefinitions = PaneTabCommands.all + PaneSplitCommand.all.map(\.command) + [
    .settings, .keyboardShortcuts, .keybindingsJSON, .palette, .inbox, .focusIn, .focusOut, .focusParent,
    CommentCommands.add, FindCommands.open, FindCommands.current, CompletedRowsCommands.toggle, WebLinkCommands.edit
]

func checkCommandDefinitions() {
    let definitions = builtInCommandDefinitions
    precondition(CommandConflict.first(in: definitions) == nil)
    let add = CommentCommands.add
    precondition(add.toolTip == "댓글 추가 (⇧⌘M)")
    precondition(DesktopCommand.focusIn.toolTip == "이 가지에 집중 (⌥⌘→)")
    precondition(DesktopCommand.focusOut.toolTip == "줌아웃 (⌥⌘←)")
    precondition(DesktopCommand.focusParent.toolTip == "한 단계 위로")
    for command in [DesktopCommand.focusIn, .focusOut, .focusParent] {
        precondition(CommandPaletteSearch.matches(command.title, in: definitions) == [command])
    }
    precondition(DesktopCommand.palette.toolTip == "명령 팔레트 (⇧⌘P)")
    precondition(FindCommands.open.toolTip == "찾기 (⌘K)")
    let link = WebLinkCommands.edit
    precondition(link.id == "edit.editWebLink" && link.toolTip == "링크 주소 편집 (⌘L)")
    precondition(CommandPaletteSearch.matches("⌘L", in: definitions) == [link])
    let settings = DesktopCommand.keyboardShortcuts
    precondition(settings.id == "app.keyboardShortcuts" && settings.title == "키보드 단축키 보기…")
    precondition(settings.shortcut == CommandShortcut("/") && settings.toolTip == "키보드 단축키 보기 (⌘/)")
    precondition(CommandPaletteSearch.matches("⌘/", in: definitions) == [settings])
    precondition(ShortcutSearch("@keybinding:cmd+/").matches(settings, customized: false))
    precondition(PaneTabCommands.previousTab.toolTip == "이전 탭 (⌃⇧Tab)")
    precondition(PaneSplitCommand.down.command.toolTip == "아래로 분할")
    precondition(CompletedRowsCommands.title(hiding: true) == "완료된 항목 보기")
    precondition(CompletedRowsCommands.title(hiding: false) == "완료된 항목 숨기기")

    let rename = DesktopCommand(id: add.id, title: "다른 제목")
    precondition(CommandConflict.first(in: definitions + [rename]) == .duplicateID("comment.add"))
    let duplicate = DesktopCommand(id: "test.duplicate", title: "댓글 추가", shortcut: CommandShortcut("M"))
    precondition(CommandConflict.first(in: definitions + [duplicate])
        == .duplicateKey(CommandShortcut("m", [.command, .shift]), add.id, duplicate.id))
    let minimize = DesktopCommand(id: "window.minimize", title: "최소화", shortcut: CommandShortcut("m"))
    precondition(CommandConflict.first(in: definitions + [minimize]) == nil)
    precondition(CommandShortcut("O") == CommandShortcut("o", [.shift, .command]))
    checkChordDefinitions()
    print("명령 ID와 기본 키 충돌, 두 키 조합의 첫 키 공유, 메뉴·도움말 표기 통과")
}

private func checkChordDefinitions() {
    let find = FindCommands.open
    let first = CommandStroke("k")
    let one = CommandShortcut(first: first, second: CommandStroke("s"))
    let two = CommandShortcut(first: first, second: CommandStroke("s", []))
    let a = DesktopCommand(id: "a", title: "첫째", shortcut: one)
    let b = DesktopCommand(id: "b", title: "둘째", shortcut: two)
    let copy = DesktopCommand(id: "copy", title: "복사", shortcut: two)
    precondition(a.toolTip == "첫째 (⌘K ⌘S)" && b.toolTip == "둘째 (⌘K S)")
    precondition(CommandConflict.first(in: [a, b]) == nil)
    precondition(CommandConflict.first(in: [a, b, copy]) == .duplicateKey(two, b.id, copy.id))
    precondition(CommandConflict.first(in: [find, a]) == .duplicateKey(one, find.id, a.id))
    precondition(CommandConflict.first(in: [a, find]) == .duplicateKey(CommandShortcut("k"), a.id, find.id))
}
