import AppKit

/// A separate test target. Regular app builds never contain fixture credentials or a login bypass.
@MainActor
final class CollaborationDemo: NSObject, NSApplicationDelegate {
    private var libraries = [WorkspaceLibrary]()
    private var controllers = [WorkspaceWindow]()
    private var starting = true
    private var invitation: (guest: WorkspaceLibrary, workspace: String, document: String)?
    private weak var guestWindow: WorkspaceWindow?
    private var opening = false
    private var initialLink: DocumentLink?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do {
                try await start()
                if let initialLink { visit(initialLink) }
            }
            catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                NSAlert(error: error).runModal()
                NSApp.terminate(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !starting }

    func application(_ sender: NSApplication, open urls: [URL]) {
        guard let url = urls.first, let link = DocumentLink(url) else { return }
        if starting { initialLink = link } else { visit(link) }
    }

    @objc func chooseLink(_ sender: Any?) {
        do {
            if let link = try DocumentLink.prompt() { visit(link) }
        } catch { NSAlert(error: error).runModal() }
    }

    private func visit(_ link: DocumentLink) {
        guard let target = (NSApp.mainWindow?.windowController as? WorkspaceWindow) ?? controllers.first,
              let user = target.syncUI.binding?.account?.userID,
              let library = libraries.first(where: { $0.api.userID == user }) else { return }
        Task {
            do {
                let choice = try await library.resolve(link)
                guard choice.id == target.remoteID else { throw AccountError.notFound }
                try await target.visit(link)
            } catch { NSAlert(error: error).runModal() }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        controllers.allSatisfy { $0.prepareToClose() } ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        for controller in controllers { controller.syncUI.stop() }
        WorktreeProfile.current?.server?.stop()
    }

    private func account(_ name: String, profile: WorktreeProfile) async throws -> WorkspaceLibrary {
        guard profile.isSync, let server = profile.server else { throw AccountError.invalid }
        let token = UUID().uuidString
        let directory = profile.workspaceDirectory.deletingLastPathComponent().appending(component: "Server")
        let executable = Bundle.main.bundleURL.appending(path: "Contents/Helpers/r6-test-fixture")
        let user = try SyncServerFixture.seed(directory: directory, token: token, account: name, executable: executable)
        let api = AccountAPI(server: server.address, userID: user.userID, sessionToken: token)
        let library = try WorkspaceLibrary(api: api, profile: user, offline: false)
        try await library.refresh()
        libraries.append(library)
        return library
    }

    private func start() async throws {
        guard let profile = try WorktreeProfile.startup.get(), profile.name == "파도파도 협업 데모" else {
            throw AccountError.configuration
        }
        let owner = try await account("mina", profile: profile)
        let guest = try await account("jun", profile: profile)
        let workspace: OpenWorkspace
        let document: String
        let fresh = owner.choices.isEmpty
        if let existing = owner.choices.first {
            workspace = try await owner.openChoice(existing)
            guard let first = try workspace.store.entries().first(where: { $0.kind == .document }) else {
                throw SyncFailure.invalid
            }
            document = first.id
        } else {
            workspace = try await owner.create(name: "디자인 팀", organizationID: owner.profile.personalOrganizationID)
            guard let first = try workspace.store.entries().first else { throw SyncFailure.invalid }
            document = first.id
            let store = workspace.store
            try store.update(first.id, name: "다음 주 제품 회의", parent: nil)
            _ = try store.save(first.id, revision: store.load(first.id).revision, rows: Self.sample)
        }
        let endpoint = try SyncEndpoint(api: owner.api, binding: workspace.binding)
        try await WorkspaceSync(store: workspace.store, endpoint: endpoint).synchronize()
        let scope = ShareScope(workspace: workspace.binding.workspace, document: document)
        if fresh {
            _ = try await owner.api.share(scope, with: guest.profile.email, as: .editor)
        }
        invitation = (guest, workspace.binding.workspace, document)
        let left = try show(workspace, library: owner, document: document, right: false)
        try await openInvitation()
        starting = false
        left.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showGuest(_ sender: Any?) {
        Task {
            do { try await openInvitation() }
            catch { NSAlert(error: error).runModal() }
        }
    }

    private func openInvitation() async throws {
        guard !opening, let (guest, workspace, document) = invitation else { return }
        if let guestWindow { guestWindow.window?.makeKeyAndOrderFront(nil); return }
        opening = true
        defer { opening = false }
        try await guest.refresh()
        guard let choice = guest.choices.first(where: {
            $0.remote?.documentID == document || $0.id == workspace
        }) else {
            let alert = NSAlert()
            alert.messageText = "준의 계정이 초대되지 않았습니다."
            alert.informativeText = "공유하기에서 jun@example.invalid를 초대하고 파일 메뉴에서 준의 창을 다시 여세요."
            alert.runModal()
            return
        }
        let shared = try await guest.openChoice(choice)
        guestWindow = try show(shared, library: guest, document: document, right: true)
    }

    private static let sample: [WorkspaceRow] = [
        line("제품 회의 · 월요일 오전 10시"),
        line("지난주 피드백", 1),
        line("첫 화면 시안 검토", 2),
        line("검색 결과를 더 빨리 찾는 방법", 2),
        line("이번 주에 결정할 일", 1),
        line("온보딩 문구 다듬기", 2),
        line("베타 테스트 일정 정하기", 2),
        line("다음 회의 전까지", 1),
        line("시안 검토", 2),
        line("사용성 테스트 참가자 모집", 2)
    ]

    private static func line(_ text: String, _ depth: Int = 0) -> WorkspaceRow {
        WorkspaceRow(depth: depth, content: [.init(type: .text, text: text)])
    }

    private func show(_ opened: OpenWorkspace, library: WorkspaceLibrary, document: String,
                      right: Bool) throws -> WorkspaceWindow {
        let controller = WorkspaceWindow(store: opened.store)
        controller.lease = opened.lease
        controller.remoteID = opened.binding.workspace
        try controller.start()
        try controller.openDocument(document)
        controller.collaboration.configure(in: controller, library: library, binding: opened.binding)
        try controller.syncUI.authorize(SyncEndpoint(api: library.api, binding: opened.binding))
        let id = opened.binding.workspace
        controller.syncUI.onAccessFailure = { [weak controller] _ in
            library.revoke(id)
            controller?.close()
        }
        controller.onClose = { [weak self, weak controller] in
            if self?.guestWindow === controller { self?.guestWindow = nil }
            self?.controllers.removeAll { $0 === controller }
        }
        controllers.append(controller)
        guard let window = controller.window, let screen = NSScreen.main else { throw SyncFailure.invalid }
        window.title = library.profile.email + "  ·  파도파도 협업 데모"
        let bounds = screen.visibleFrame.insetBy(dx: 8, dy: 24)
        let width = max(630, min(920, floor(bounds.width / 2) - 4))
        let height = min(700, bounds.height)
        let x = right ? bounds.maxX - width : bounds.minX
        controller.sidebarItem?.isCollapsed = true
        window.setFrame(NSRect(x: x, y: bounds.midY - height / 2, width: width, height: height), display: true)
        controller.showWindow(nil)
        if let editor = controller.editor, !editor.lines.isEmpty {
            let line = editor.lines[editor.lines.count > 2 ? 2 : 0]
            let text = editor.outline.rows[line.row].text
            let column = right ? text.prefix(3).utf16.count : text.utf16.count
            editor.setSelectedRange(NSRange(location: line.start + column, length: 0))
        }
        return controller
    }
}

let app = NSApplication.shared
let demo = CollaborationDemo()
app.delegate = demo
app.setActivationPolicy(.regular)
let menus = NSMenu()
let application = NSMenu()
menus.addItem(withTitle: "협업 데모", action: nil, keyEquivalent: "").submenu = application
application.addItem(withTitle: "협업 데모 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
let file = NSMenu(title: "파일")
menus.addItem(withTitle: "파일", action: nil, keyEquivalent: "").submenu = file
file.addItem(withTitle: "준의 창 열기", action: #selector(CollaborationDemo.showGuest(_:)), keyEquivalent: "j").target = demo
file.addItem(withTitle: "문서 링크 열기…", action: #selector(CollaborationDemo.chooseLink(_:)), keyEquivalent: "O").target = demo
file.addItem(withTitle: "저장", action: #selector(WorkspaceWindow.saveWorkspace(_:)), keyEquivalent: "s")
file.addItem(withTitle: "공유하기…", action: #selector(WorkspaceWindow.shareWorkspace(_:)), keyEquivalent: "")
file.addItem(withTitle: "지금 동기화", action: #selector(WorkspaceWindow.retrySync(_:)), keyEquivalent: "")
file.addItem(withTitle: "동기화 일시 정지", action: #selector(WorkspaceWindow.toggleSync(_:)), keyEquivalent: "")
let edit = NSMenu(title: "편집")
menus.addItem(withTitle: "편집", action: nil, keyEquivalent: "").submenu = edit
edit.addItem(withTitle: "실행 취소", action: #selector(OutlineEditor.undo(_:)), keyEquivalent: "z")
edit.addItem(withTitle: "다시 실행", action: #selector(OutlineEditor.redo(_:)), keyEquivalent: "Z")
edit.addItem(withTitle: "오려두기", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
edit.addItem(withTitle: "복사", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
edit.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
edit.addItem(withTitle: "모두 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
edit.addItem(withTitle: "닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
app.mainMenu = menus
app.run()
