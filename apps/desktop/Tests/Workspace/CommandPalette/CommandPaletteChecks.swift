import AppKit

@MainActor
func checkCommandPalette(_ documents: AuthDocumentController) async throws {
    let suite = "r6.test.palette." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let workspace = WorkspaceApplication(session: AuthSession(), documents: documents)
    let menus = makeMainMenu(for: workspace, sync: false)
    defer { withExtendedLifetime((workspace, menus)) {} }
    let center = DesktopCommandCenter(defaults: defaults)
    center.install(in: menus.main)
    let custom = CommandShortcut("7", [.command, .option])
    precondition(center.setShortcut(custom, for: "pane.splitRight") == nil)

    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory.appendingPathComponent("명령.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let rows = [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "결정 사항")])]
    let document = try store.create(.document, name: "회의록", parent: nil, rows: rows)
    let previous = NSWorkspace.shared.frontmostApplication
    defer {
        let process = ProcessInfo.processInfo.processIdentifier
        if let previous, previous.processIdentifier != process,
           NSWorkspace.shared.frontmostApplication?.processIdentifier == process {
            previous.activate()
        }
    }
    let owner = WorkspaceWindow(store: store)
    let window = owner.window!
    defer { window.close() }
    try owner.start()
    try owner.openDocument(document.id)
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.setContentSize(NSSize(width: 1200, height: 800))
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    let deadline = Date(timeIntervalSinceNow: 2)
    while Date() < deadline, !NSApp.isActive || !window.isKeyWindow {
        guard let event = NSApp.nextEvent(matching: .appKitDefined, until: deadline, inMode: .default, dequeue: true)
        else { break }
        NSApp.sendEvent(event)
    }
    guard NSApp.isActive, window.isKeyWindow else { throw WorkspaceIssue("명령 검사 창이 활성화되지 않았습니다.") }
    window.contentView?.layoutSubtreeIfNeeded()
    let editor = owner.editor!
    precondition(window.makeFirstResponder(editor))
    let selection = NSRange(location: 0, length: 2)
    editor.setSelectedRange(selection)
    let here = NSRange(location: NSNotFound, length: 0)
    func open(_ query: String = "") throws -> CommandPalette {
        owner.openCommandPalette(using: center)
        guard let palette = owner.commandPalette, window.firstResponder === palette.input else {
            throw WorkspaceIssue("명령 검색 입력에 포커스를 옮기지 못했습니다.")
        }
        if !query.isEmpty { palette.input.insertText(query, replacementRange: here) }
        return palette
    }

    try await checkShortcutSettings(owner, center: center)
    try await checkShortcutRuleEditor(owner, center: center)
    let shortcuts = try open("키보드 단축키 보기")
    precondition(shortcuts.results.selection?.command.id == DesktopCommand.keyboardShortcuts.id)
    precondition(shortcuts.results.selection?.command.shortcut == CommandShortcut("/"))
    shortcuts.chooseSelection()
    try await waitForShortcutSheet(owner, attached: true)
    let sheet = owner.shortcutEditor!
    precondition(owner.commandPalette == nil && sheet.firstResponder === sheet.settings.toolbar.search.currentEditor())
    let newDocument = menus.main.commandItems.first { $0.identifier?.rawValue == "file.newDocumentHere" }!
    precondition(!workspace.validateMenuItem(newDocument))
    sheet.closePaneOrWindow(nil)
    try await waitForShortcutSheet(owner, attached: false)
    precondition(window.firstResponder === editor && editor.selectedRange() == selection)
    let configure = try open("pane.splitRight")
    configure.results.selection?.configure.performClick(nil)
    try await waitForShortcutSheet(owner, attached: true)
    let configured = owner.shortcutEditor!
    precondition(owner.commandPalette == nil && configured.settings.table.selectedID == "pane.splitRight")
    precondition(configured.firstResponder === configured.settings.table.list)
    precondition(configured.handle(configured.shortcutKey(53, "\u{1b}")))
    try await waitForShortcutSheet(owner, attached: false)
    precondition(window.firstResponder === editor && owner.paneLayout.groups.count == 1)

    let palette = try open()
    precondition(!owner.canShowCommandPalette && !center.perform("pane.splitRight", in: owner))
    owner.showCommandPalette(nil)
    precondition(owner.commandPalette === palette)
    let commands = Set(palette.results.buttons.map { $0.command.id })
    precondition(commands.contains("pane.splitRight") && commands.contains(DesktopCommand.keyboardShortcuts.id))
    precondition(commands.isDisjoint(with: [DesktopCommand.palette.id, "pane.zoom", "pane.focus.left",
                                           "pane.reopenTab", "pane.nextTab"]))
    try checkPaletteInput(palette, owner: owner)
    palette.input.selectAll(nil)
    palette.input.insertText("분할", replacementRange: here)
    precondition(palette.results.selection?.command.id == "pane.splitRight")
    precondition(palette.results.selection?.command.shortcut == custom)
    palette.input.doCommand(by: #selector(NSResponder.moveDown(_:)))
    precondition(palette.results.selection?.command.id == "pane.splitDown")
    palette.input.doCommand(by: #selector(NSResponder.moveUp(_:)))
    precondition(palette.results.selection?.command.id == "pane.splitRight")
    palette.input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(owner.commandPalette == nil && window.firstResponder === editor)
    precondition(editor.selectedRange() == selection && owner.paneLayout.groups.count == 1)

    // A moved selection invalidates the original target even when its document is still open.
    let stale = try open("pane.splitRight")
    editor.setSelectedRange(NSRange(location: 1, length: 0))
    stale.chooseSelection()
    precondition(owner.commandPalette == nil && owner.paneLayout.groups.count == 1)
    let hidden = try open("pane.splitRight")
    let item = menus.main.commandItems.first { $0.identifier?.rawValue == "pane.splitRight" }!
    item.isHidden = true
    hidden.chooseSelection()
    precondition(owner.commandPalette == nil && owner.paneLayout.groups.count == 1)
    item.isHidden = false
    let suspended = try open("pane.splitRight")
    owner.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: window))
    suspended.chooseSelection()
    precondition(owner.commandPalette == nil && owner.paneLayout.groups.count == 1)

    let split = try open("pane.splitRight")
    split.results.selection?.performClick(nil)
    precondition(owner.commandPalette == nil && owner.paneLayout.groups.count == 2)
    let search = try open("search.open")
    search.input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    let field = owner.panel.search.input
    precondition(owner.commandPalette == nil && window.firstResponder === field)
    field.insertText("결정", replacementRange: here)
    field.setSelectedRange(NSRange(location: 1, length: 0))
    let fromField = try open()
    fromField.cancel()
    precondition(window.firstResponder === field && field.selectedRange() == NSRange(location: 1, length: 0))
    owner.showKeybindingsJSON(nil)
    try await waitForShortcutSheet(owner, attached: true)
    let jsonSheet = owner.shortcutEditor!
    precondition(jsonSheet.firstResponder === jsonSheet.settings.jsonEditor?.input)
    jsonSheet.requestClose()
    precondition(jsonSheet.settings.jsonEditor == nil && window.attachedSheet === jsonSheet)
    jsonSheet.requestClose()
    try await waitForShortcutSheet(owner, attached: false)
    precondition(window.firstResponder === field && field.selectedRange() == NSRange(location: 1, length: 0))
    field.setMarkedText("영", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    owner.openCommandPalette(using: center)
    owner.openKeyboardShortcuts(using: center)
    precondition(owner.commandPalette == nil && owner.shortcutEditor == nil && field.hasMarkedText())
    field.unmarkText()
    try await checkDraftSaveShortcut(owner, menu: menus.main, center: center)
    print("명령 팔레트의 입력·실행·취소·원래 선택과 포커스 보호 통과")
}

@MainActor
private func checkPaletteInput(_ palette: CommandPalette, owner: WorkspaceWindow) throws {
    let input = palette.input
    guard let window = input.window else { throw WorkspaceIssue("명령 검색 입력이 창에 없습니다.") }
    func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                         windowNumber: window.windowNumber, context: nil, characters: characters,
                         charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }
    precondition(input.performKeyEquivalent(with: key(45, "n", .command)))
    precondition(input.performKeyEquivalent(with: key(35, "p", [.command, .shift])))
    precondition(owner.commandPalette === palette && input.string.isEmpty)
    let here = NSRange(location: NSNotFound, length: 0)
    input.setMarkedText("결", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    palette.chooseSelection()
    precondition(owner.commandPalette === palette)
    input.keyDown(with: key(53, "\u{1b}"))
    precondition(owner.commandPalette === palette && !input.hasMarkedText() && input.string.isEmpty)
    input.setMarkedText("결", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    input.keyDown(with: key(36, "\r"))
    precondition(owner.commandPalette === palette && !input.hasMarkedText() && input.string == "결")
    input.insertText("검색결과가없는명령", replacementRange: here)
    precondition(palette.results.selection == nil && palette.results.buttons.isEmpty)
    input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    precondition(owner.commandPalette === palette && window.firstResponder === input)
}
