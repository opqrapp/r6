import AppKit

@MainActor
final class TransferDemo: NSObject, NSApplicationDelegate {
    private var accounts = [WorkspaceApplication]()
    private var starting = true

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do {
                let setup = try await TransferSetup.load()
                let destination = try await setup.targetEntries()
                if setup.scenario == .approval {
                    try await show(setup, in: setup.admin, destination: nil)
                }
                try await show(setup, in: setup.actor, destination: destination)
                starting = false
            } catch {
                NSAlert(error: error).runModal()
                NSApp.terminate(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !starting }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        accounts.allSatisfy { $0.prepareToQuit() } ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        for account in accounts {
            for window in account.windows { window.syncUI.stop() }
        }
        WorktreeProfile.current?.server?.stop()
    }

    private func show(_ setup: TransferSetup, in library: WorkspaceLibrary,
                      destination: [WorkspaceEntry]?) async throws {
        let opened = try await setup.openSource(in: library)
        let account = WorkspaceApplication(demo: library)
        accounts.append(account)
        try account.present(opened, library: library)
        guard let owner = account.windows.first, let window = owner.window, let screen = NSScreen.main else {
            throw SyncFailure.invalid
        }
        let example = setup.example
        let bounds = screen.visibleFrame.insetBy(dx: 10, dy: 18)
        let pair = setup.scenario == .approval
        let width = pair ? max(620, min(900, floor(bounds.width / 2) - 5)) : min(bounds.width, 1100)
        let height = min(800, bounds.height)
        let left = destination == nil ? bounds.maxX - width : bounds.minX
        let x = pair ? left : bounds.midX - width / 2
        window.setFrame(NSRect(x: x, y: bounds.midY - height / 2, width: width, height: height), display: true)
        if owner.space.byID[example.guide] != nil { try owner.openDocument(example.guide) }
        owner.showPanel(.pins)
        owner.sidebarItem?.isCollapsed = false
        window.contentView?.layoutSubtreeIfNeeded()
        window.makeKeyAndOrderFront(nil)
        let view = owner.sidebar
        if let destination {
            let choice = try setup.choice(example.target, in: library)
            guard let root = view.roots.first(where: { $0.id == choice.organizationID }),
                  let target = view.spaces[choice.id] else { throw AccountError.notFound }
            view.tree.expandItem(root)
            view.tree.expandItem(target)
            owner.previews.collapse(choice)
            view.setPreview(destination, for: choice.id)
            view.expandPath(in: target, parent: example.folder)
            let selection = [example.plan, example.quote].filter { id in
                owner.space.explorerEntries.contains(where: { $0.id == id })
            }
            view.selectTransferredEntries(selection, in: example.source, entries: owner.space.explorerEntries)
        } else if let source = view.spaces[example.source] {
            view.tree.expandItem(source)
            view.restoreSelection([source])
        }
        if pair { window.subtitle = destination == nil ? "관리자 · 미나" : "멤버 · 준" }
    }
}

@MainActor
func installMenus() {
    let menu = NSMenu()
    func section(_ name: String) -> NSMenu {
        let group = NSMenu(title: name)
        menu.addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = group
        return group
    }
    let app = section("전송 데모")
    app.addItem(withTitle: "데모 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    let file = section("파일")
    file.addItem(withTitle: "저장", action: #selector(WorkspaceWindow.saveWorkspace(_:)), keyEquivalent: "s")
    file.addItem(withTitle: "지금 동기화", action: #selector(WorkspaceWindow.retrySync(_:)), keyEquivalent: "")
    file.addItem(withTitle: "닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    let edit = section("편집")
    edit.addItem(withTitle: "실행 취소", action: #selector(OutlineEditor.undo(_:)), keyEquivalent: "z")
    edit.addItem(withTitle: "다시 실행", action: #selector(OutlineEditor.redo(_:)), keyEquivalent: "Z")
    edit.addItem(withTitle: "오려두기", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "복사", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "모두 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    NSApp.mainMenu = menu
}

if CommandLine.arguments.dropFirst().first == "--prepare" {
    Task { @MainActor in
        do {
            let setup = try await TransferSetup.load()
            try await setup.verify()
            print("검사 통과", setup.scenario.rawValue)
            WorktreeProfile.current?.server?.stop()
            exit(0)
        } catch {
            print("예시 준비 실패", error, error.localizedDescription)
            if let profile = try? WorktreeProfile.startup.get() { profile.server?.stop() }
            exit(1)
        }
    }
    dispatchMain()
}

let app = NSApplication.shared
let demo = TransferDemo()
app.delegate = demo
app.setActivationPolicy(.regular)
AppSettings.applyAppearance()
installMenus()
app.run()
