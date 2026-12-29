import AppKit

@MainActor
func checkMainMenu(_ documents: AuthDocumentController) {
    let workspace = WorkspaceApplication(session: AuthSession(), documents: documents)
    for sync in [false, true] {
        let menus = makeMainMenu(for: workspace, sync: sync)
        let commands = menus.main.mainMenuCommands
        if let conflict = CommandConflict.first(in: commands) {
            preconditionFailure("주 메뉴 명령 충돌 \(conflict)")
        }
        let shortcuts = commands.compactMap(\.shortcut)
        precondition(shortcuts.count == (sync ? 52 : 51))
        precondition(shortcuts.contains(CommandShortcut("/")))
        precondition(shortcuts.contains(CommandShortcut("O")) == sync)
        let entries = menus.main.commandItems
        let registered = entries.compactMap { $0.identifier?.rawValue }
        precondition(registered.count == Set(registered).count)
        precondition(Set(builtInCommandDefinitions.map(\.id)).isSubset(of: Set(registered)))
        precondition(registered.contains("file.chooseDocumentLink") == sync)
        precondition(registered.contains("outline.duplicateRows"))
        precondition(registered.contains("pane.resize.right"))
        let link = entries.first { $0.identifier?.rawValue == WebLinkCommands.edit.id }!
        precondition(link.menu?.title == "편집" && link.target == nil)
        precondition(link.action == #selector(OutlineEditor.editWebLink(_:)))
        precondition(commands.filter { $0.title.hasPrefix("키보드 단축키") } == [.keyboardShortcuts])
        for definition in builtInCommandDefinitions {
            precondition(commands.contains(definition), "메뉴와 다른 명령 정의 \(definition.id)")
        }
        let actions: [String: Selector] = [
            "app.keyboardShortcuts": #selector(WorkspaceWindow.showKeyboardShortcuts(_:)),
            "view.commandPalette": #selector(WorkspaceWindow.showCommandPalette(_:)),
            "comment.add": #selector(WorkspaceWindow.addComment(_:)),
            "search.open": #selector(WorkspaceWindow.quickMove(_:)),
            "search.currentDocument": #selector(WorkspaceWindow.findInCurrentDocument(_:)),
            "view.toggleCompletedRows": #selector(WorkspaceWindow.toggleCompletedRows(_:))
        ]
        for (id, action) in actions {
            let item = entries.first { $0.identifier?.rawValue == id }!
            precondition(item.action == action && item.target == nil)
            precondition(WorkspaceMenuCommand.matching(item)?.command.id == id)
        }

        // An attempted new binding must conflict with an existing menu item.
        let duplicate = DesktopCommand(id: "test.duplicate", title: "아래로 분할",
                                       shortcut: CommandShortcut("d", [.command, .shift]))
        guard case let .duplicateKey(_, original, _) = CommandConflict.first(in: commands + [duplicate]) else {
            preconditionFailure("기존 행 복제 단축키와의 충돌을 찾지 못했습니다.")
        }
        precondition(original == "outline.duplicateRows")
    }
    checkCommandModules(workspace)
    print("로컬·동기화 주 메뉴의 명령 등록, 대상과 기존 키 충돌 검사 통과")
}

@MainActor
private func checkCommandModules(_ workspace: WorkspaceApplication) {
    let suite = "r6.test.commands." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let test = DesktopCommand(id: "test.select", title: "검사용 선택")
    let action = #selector(NSTextView.selectWord(_:))
    let conflict = DesktopCommand(id: "test.conflict", title: "중복", shortcut: CommandShortcut("c"))
    let modules = EditorCommandModule.builtIns + [
        .init(menu: .selection, entries: []),
        .init(menu: .selection, entries: [(test, action)]),
        .init(menu: .outline, entries: [(conflict, action)]),
        .init(menu: .outline, entries: [(test, action)])
    ]
    let menu = makeMainMenu(for: workspace, sync: false, editorModules: modules).main
    let items = menu.commandItems.filter { $0.identifier?.rawValue == test.id }
    precondition(items.count == 1 && items[0].target == nil && items[0].action == action)
    let group = items[0].menu!
    precondition(group.title == "선택" && group.items.last === items[0])
    precondition(group.items.filter(\.isSeparatorItem).count == 2)
    precondition(!menu.mainMenuCommands.contains(conflict))
    let previous = Data(#"[{"command":"test.select","key":"ctrl+j"}]"#.utf8)
    defaults.set(previous, forKey: "r6.commandBindings.v2")
    let center = DesktopCommandCenter(defaults: defaults)
    center.install(in: menu)
    precondition(center.isConfigurable(WebLinkCommands.edit.id))
    precondition(center.commands.contains { $0.id == test.id && $0.category == "선택" })
    precondition(center.resolver.menu[test.id] == CommandShortcut("j", .control))
    precondition(center.setShortcut(CommandShortcut("c"), for: test.id)?.contains("복사하기") == true)
    precondition(defaults.data(forKey: "r6.commandBindings.v2") == previous)
    let copy = center.editorCommands.first { $0.shortcut == CommandShortcut("c") }!
    precondition(!center.isConfigurable(copy.id) && !center.commands.contains(copy))
    let chord = CommandShortcut(first: CommandStroke("j"), second: CommandStroke("x", []))
    precondition(center.setShortcut(chord, for: test.id) == nil)
    precondition(defaults.data(forKey: "r6.commandBindings.v2") == nil)
    precondition(defaults.data(forKey: "r6.commandBindings.v3")?.starts(with: "bplist".utf8) == true)
    precondition(items[0].keyEquivalent.isEmpty && menu.mainMenuCommands.contains { $0.shortcut == chord })
    precondition(center.resolver.resolve(chord.first, context: [:]) == .chord([chord.second!: test.id]))
    precondition(center.setShortcut(CommandShortcut("j"), for: test.id) == nil)
    precondition(center.resolver.isEmpty)
    precondition(center.setShortcut(nil, for: DesktopCommand.palette.id) == nil)
    precondition(items[0].keyEquivalent == "j")

    let freshMenu = makeMainMenu(for: workspace, sync: false, editorModules: modules).main
    let next = DesktopCommandCenter(defaults: defaults)
    next.install(in: freshMenu)
    precondition(next.isCustomized(test.id) && next.isCustomized(DesktopCommand.palette.id))
    precondition(next.commands.first { $0.id == test.id }?.shortcut == CommandShortcut("j"))
    precondition(freshMenu.commandItems.first { $0.identifier?.rawValue == DesktopCommand.palette.id }?.keyEquivalent == "")
    precondition(next.resetShortcut(for: test.id) == nil && next.resetShortcut(for: DesktopCommand.palette.id) == nil)
    precondition(defaults.persistentDomain(forName: suite)?.isEmpty != false)
}
