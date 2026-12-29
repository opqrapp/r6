func checkCommandPaletteSearch() {
    let category = DesktopCommand(id: "test.category", title: "새 항목", category: "찾기")
    let commands = [FindCommands.current, category, FindCommands.open, PaneSplitCommand.right.command, CommentCommands.add]
    func matches(_ query: String) -> [String] {
        CommandPaletteSearch.matches(query, in: commands).map(\.id)
    }
    precondition(matches("  ") == commands.map(\.id))
    precondition(matches("찾기") == ["search.open", "search.currentDocument", "test.category"])
    precondition(matches("찾기 항목") == ["test.category"])
    precondition(matches("현재문서") == ["search.currentDocument"])
    precondition(matches("  댓글   추 ") == ["comment.add"])
    precondition(matches("⌘d") == ["pane.splitRight"])
    precondition(matches("splitRIGHT") == ["pane.splitRight"])
    precondition(matches("분할 검색어없음").isEmpty)
    let multiple = DesktopCommand(id: "split", title: "분할", shortcut: CommandShortcut("d"),
                                  alternateShortcuts: [CommandShortcut("j")])
    precondition(CommandPaletteSearch.matches("⌘j", in: [multiple]) == [multiple])
    precondition(multiple.shortcutLabel == "⌘D  ·  ⌘J")
    print("명령 팔레트의 제목 우선순위·공백·기본 키·명령 ID 검색 통과")
}
