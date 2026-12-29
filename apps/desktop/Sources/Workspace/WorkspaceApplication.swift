import AppKit

@MainActor
final class WorkspaceApplication: NSObject, NSApplicationDelegate {
    private let session: AuthSession
    private let documents: AuthDocumentController
    private var library: WorkspaceLibrary?
    private(set) var windows: [WorkspaceWindow] = []
    #if !R6_RELEASE
    var findExampleWindows: [WorkspaceWindow] = []
    private var editorWindows: [WorkspaceWindow] { windows + findExampleWindows }
    #else
    private var editorWindows: [WorkspaceWindow] { windows }
    #endif
    private var queued: [URL] = []
    private var reopenRequested = false
    private var openingLink = false
    let outgoing = WorkspaceOutgoing()
    var catalogRefresh: Task<Void, Never>?
    private(set) var operation: Task<Void, Never>?
    private var closing: (library: WorkspaceLibrary?, server: SyncServer?)?

    var current: WorkspaceLibrary? {
        guard session.api == library?.api else { return nil }
        return library
    }

    init(session: AuthSession, documents: AuthDocumentController) {
        self.session = session
        self.documents = documents
        super.init()
        session.hasOpenEditors = { [weak self] in
            self?.editorWindows.isEmpty == false || !NSDocumentController.shared.documents.isEmpty
        }
        session.onLogin = { [weak self] in self?.signedIn() }
        session.onCancel = { [weak self] in self?.cancelPending() }
        session.onLock = { [weak self] in self?.lock() }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        documents.clearRecentDocuments(nil)
        session.showLogin()
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        if current == nil { session.showLogin() }
        else if windows.isEmpty {
            reopenRequested = true
            processOpenRequests()
        }
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { _ = applicationOpenUntitledFile(sender) }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        cancelPending()
        WorktreeProfile.current?.server?.stop()
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        // A link may launch the app before a session for the selected server has been restored.
        if urls.count == 1, let url = urls.first,
           let target = InvitationLink(url)?.server ?? DocumentLink(url)?.server,
           target != SyncServer.current {
            switchServer(to: target, forLink: true)
            return
        }
        let supported = urls.lazy.filter {
            $0.isFileURL || InvitationLink($0) != nil || DocumentLink($0) != nil
        }
        queued.append(contentsOf: supported.prefix(max(0, 32 - queued.count)))
        if current == nil { session.showLogin() } else { processOpenRequests() }
    }

    private func processOpenRequests() {
        guard current != nil else { return }
        // Activating an existing window completes synchronously, without a task to resume the queue.
        while operation == nil, !queued.isEmpty { openFile(queued.removeFirst()) }
        guard operation == nil, reopenRequested else { return }
        reopenRequested = false
        openDefault()
    }

    private func cancelPending() {
        catalogRefresh?.cancel()
        outgoing.cancelAll()
        for owner in editorWindows {
            owner.previews.cancelAll()
            owner.panel.find.linkEditor = nil
            if let draft = owner.sidebar.editing { owner.sidebar.finishEditing(draft) }
            owner.panel.organizations.clear()
        }
        operation?.cancel()
        operation = nil
        queued.removeAll()
        reopenRequested = false
        documents.cancelPending()
    }

    private func signedIn() {
        guard let api = session.api, let profile = session.profile else { return }
        do {
            let library = try WorkspaceLibrary(api: api, profile: profile, offline: session.isOffline)
            self.library = library
            if windows.isEmpty && queued.isEmpty && library.copies.isEmpty { library.invitationFocus = .firstLogin }
            library.onMembershipLoss = { [weak self, weak library] ids in
                guard let self, let library, current === library else { return }
                closeRevokedSpaces(ids)
            }
            library.onAccessChange = { [weak self, weak library] id, grant in
                guard let self, let library, current === library else { return }
                for space in openSpaces where space.remoteID == id { space.updateAccess(grant) }
                for owner in windows where owner.remoteID == id && owner.collaboration.access != grant {
                    guard let binding = owner.syncUI.binding, owner.window?.isExcludedFromWindowsMenu == false else { continue }
                    owner.collaboration.configure(in: owner, library: library, binding: binding)
                }
            }
            library.onMembershipRefresh = { [weak self] source in
                try self?.applyCatalog(source, reload: false)
            }
            for doc in documents.documents {
                for controller in doc.windowControllers { controller.window?.isExcludedFromWindowsMenu = false }
                doc.showWindows()
            }
            #if !R6_RELEASE
            for owner in findExampleWindows {
                owner.window?.isExcludedFromWindowsMenu = false
                owner.showWindow(nil)
            }
            #endif
            let opening = documents.resumePending()
            if !queued.isEmpty && windows.isEmpty { processOpenRequests(); return }
            if opening && windows.isEmpty { return }
            if windows.isEmpty {
                openDefault()
            } else {
                runOperation { [weak self] library in
                    guard let self else { return }
                    for window in windows {
                        do { try await unlock(window, library: library) }
                        catch AccountError.notFound { revoke(window) }
                    }
                }
            }
        } catch {
            session.expire(api)
            report(error)
        }
    }

    func requireCurrent(_ library: WorkspaceLibrary) throws {
        try Task.checkCancellation()
        guard current === library else { throw CancellationError() }
    }

    func runOperation(openingLink: Bool = false, completion: ((Error?) -> Void)? = nil,
                      _ action: @escaping @MainActor (WorkspaceLibrary) async throws -> Void) {
        guard operation == nil, let library = current else {
            completion?(SyncFailure.busy)
            return
        }
        catalogRefresh?.cancel()
        self.openingLink = openingLink
        operation = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                try await action(library)
                try requireCurrent(library)
                completion?(nil)
            } catch {
                guard !Task.isCancelled, current === library else { return }
                if case SyncFailure.authentication = error {
                    session.expire(library.api)
                } else if let completion {
                    completion(error)
                } else if !(error is CancellationError) {
                    if windows.isEmpty && documents.documents.isEmpty {
                        operation = nil
                        reopenRequested = false
                        retryOpening(error, library: library)
                        return
                    }
                    report(error)
                }
            }
            guard !Task.isCancelled, current === library else { return }
            operation = nil
            processOpenRequests()
        }
    }

    private func retryOpening(_ error: Error, library: WorkspaceLibrary) {
        let alert = NSAlert()
        alert.messageText = "워크스페이스를 열 수 없습니다."
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "다시 시도")
        alert.addButton(withTitle: "로그아웃")
        alert.addButton(withTitle: "닫기")
        let choice = alert.runModal()
        guard current === library else { return }
        if choice == .alertFirstButtonReturn { openDefault() }
        if choice == .alertSecondButtonReturn { logout(nil) }
        if choice == .alertThirdButtonReturn { processOpenRequests() }
    }

    func present(_ opened: OpenWorkspace, library: WorkspaceLibrary) throws {
        try requireCurrent(library)
        let store = opened.store
        guard !openSpaces.contains(where: { $0.store.id == store.id }) else {
            throw WorkspaceIssue("같은 워크스페이스의 다른 사본이 열려 있습니다. 먼저 해당 창을 닫아 주세요.")
        }
        let controller = WorkspaceWindow(store: store)
        controller.lease = opened.lease
        controller.remoteID = opened.binding.workspace
        connectExplorer(controller, library: library)
        try controller.start()
        try authorize(controller, library: library)
        registerWindow(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        refreshExplorer(library)
        NSApp.activate(ignoringOtherApps: true)
    }

    func registerWindow(_ controller: WorkspaceWindow) {
        controller.onClose = { [weak self, weak controller] in
            self?.windows.removeAll { $0 === controller }
        }
        windows.append(controller)
    }

    func revoke(_ controller: WorkspaceWindow) {
        revoke(controller.space)
    }

    func revoke(_ space: PaneWorkspace) {
        guard let id = space.remoteID else { return }
        current?.revoke(id)
        closeRevokedSpaces([id])
    }

    private func closeRevokedSpaces(_ ids: Set<String>) {
        for id in ids { outgoing.cancel(remoteID: id) }
        for space in openSpaces where space.remoteID.map(ids.contains) == true { space.sync.stop() }
        for target in windows where target.containsWorkspace(in: ids) {
            target.panel.endSearch()
            if target.removeWorkspaceTabs(ids) { continue }
            target.previews.cancelAll()
            target.panel.organizations.clear()
            hideEditor(target.window)
            // Retain the package lease while an attachment is copying, then discard the insertion.
            if target.importing {
                target.onRevokedImport = { [weak self, weak target, weak library = current] in
                    guard let self, let target, target.window?.isExcludedFromWindowsMenu == true else { return }
                    closeRevokedSpaces(ids)
                    guard let library, current === library, windows.contains(where: { $0 === target }),
                          !target.containsWorkspace(in: ids) else { return }
                    target.window?.isExcludedFromWindowsMenu = false
                    configure(target, library: library, reload: true)
                    target.showWindow(nil)
                }
                continue
            }
            if target.prepareToClose() { target.close() }
        }
        if let current {
            if windows.isEmpty {
                // Losing the old window need not invalidate the link being checked.
                if operation != nil && openingLink {
                    reopenRequested = true
                    return
                }
                cancelPending()
                openDefault()
            } else {
                updateExplorers(current)
            }
        }
    }

    private func hideEditor(_ window: NSWindow?) {
        window?.isExcludedFromWindowsMenu = true
        window?.orderOut(nil)
    }

    private func lock() {
        cancelPending()
        library = nil
        for space in openSpaces { space.sync.stop() }
        for window in editorWindows {
            window.panel.endSearch()
            hideEditor(window.window)
        }
        for doc in documents.documents {
            for controller in doc.windowControllers { hideEditor(controller.window) }
        }
    }

    @objc func logout(_ sender: Any?) {
        guard current != nil else { return }
        closeForAccountChange(server: nil)
    }

    func switchServer(to target: SyncServer, forLink: Bool = false) {
        guard closing == nil, !session.restarting, NSApp.modalWindow == nil,
              SyncServer.canChoose, let source = SyncServer.current, target != source,
              readyToSwitchServer() else { return }
        let sidebars = windows.map { $0.panel.organizations }
        let alert = target.switchAlert(from: source, forLink: forLink,
                                       discardingInvitations: sidebars.contains(where: \.hasInvitationDrafts),
                                       discardingAgentEdits: sidebars.contains { !$0.agentEdits.isEmpty })
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        closeForAccountChange(server: target)
    }

    private func readyToSwitchServer() -> Bool {
        let updates = AppUpdates.shared
        guard updates.canSwitchServer else {
            report(WorkspaceIssue(updates.updatePending
                ? "업데이트 확인에서 설치하거나 건너뛴 뒤 서버를 전환하세요."
                : "업데이트 작업이 끝난 뒤 서버를 전환하세요."))
            return false
        }
        guard !session.changingAccount, operation == nil else {
            report(WorkspaceIssue("계정이나 워크스페이스 작업이 끝난 뒤 서버를 전환하세요."))
            return false
        }
        if current == nil, session.hasOpenEditors?() == true {
            report(WorkspaceIssue("열린 문서를 저장하려면 먼저 현재 서버의 같은 계정으로 다시 로그인하세요."))
            return false
        }
        if let issue = editorWindows.lazy.compactMap(\.serverSwitchIssue).first {
            report(issue)
            return false
        }
        return true
    }

    private func closeForAccountChange(server: SyncServer?) {
        guard closing == nil, server == nil || readyToSwitchServer(), prepareToQuit() else { return }
        // A standalone document can still cancel. Keep processing sync and access changes.
        closing = (current, server)
        documents.closeAllDocuments(withDelegate: self, didCloseAllSelector: #selector(didClose(_:all:context:)),
                                    contextInfo: nil)
    }

    @objc private func didClose(_ sender: NSDocumentController, all closed: Bool,
                                context: UnsafeMutableRawPointer?) {
        defer { closing = nil }
        guard closed, let transition = closing, transition.library === current,
              documents.documents.isEmpty, transition.server == nil || readyToSwitchServer(),
              prepareToQuit() else { return }
        for window in editorWindows { window.closePreservingPaneArchive() }
        lock()
        if let server = transition.server {
            session.prepareForRestart()
            server.restart()
        } else {
            session.logout()
        }
    }

    func updateRestartIssue() -> String? {
        guard closing == nil, !session.changingAccount, !session.restarting, operation == nil else {
            return "계정이나 워크스페이스 작업이 끝난 뒤 다시 시작하세요."
        }
        if current == nil, session.hasOpenEditors?() == true {
            return "열린 문서를 저장하려면 먼저 현재 서버의 같은 계정으로 다시 로그인하세요."
        }
        if NSApp.modalWindow != nil || NSApp.windows.contains(where: { $0.attachedSheet != nil }) {
            return "열려 있는 대화상자에서 작업을 마친 뒤 다시 시작하세요."
        }
        if NSApp.windows.contains(where: { ($0.firstResponder as? NSTextInputClient)?.hasMarkedText() == true }) {
            return "조합 중인 글자 입력을 마친 뒤 다시 시작하세요."
        }
        for case let document as OutlineDocument in documents.documents {
            if let issue = document.editor.updateRestartIssue { return issue }
        }
        return editorWindows.lazy.compactMap(\.updateRestartIssue).first
    }

    func prepareToQuit() -> Bool {
        // Each window saves a merged archive. Write the frontmost window's selection last.
        let order = NSApp.orderedWindows
        func rank(_ owner: WorkspaceWindow) -> Int {
            order.firstIndex { $0 === owner.window } ?? Int.max
        }
        return editorWindows.sorted { rank($0) > rank($1) }.allSatisfy { $0.prepareToClose() }
    }

    func report(_ error: Error) { NSAlert(error: error).runModal() }
}
