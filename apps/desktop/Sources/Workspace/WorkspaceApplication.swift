import AppKit
import UniformTypeIdentifiers

@MainActor
final class WorkspaceApplication: NSObject, NSApplicationDelegate {
    private let session: AuthSession
    private let documents: AuthDocumentController
    private var library: WorkspaceLibrary?
    private(set) var windows: [WorkspaceWindow] = []
    private var queued: [URL] = []
    let outgoing = WorkspaceOutgoing()
    var catalogRefresh: Task<Void, Never>?
    private(set) var operation: Task<Void, Never>?
    private var signingOut = false

    var current: WorkspaceLibrary? {
        guard !signingOut, session.api == library?.api else { return nil }
        return library
    }

    init(session: AuthSession, documents: AuthDocumentController) {
        self.session = session
        self.documents = documents
        super.init()
        session.hasOpenEditors = { [weak self] in
            self?.windows.isEmpty == false || !NSDocumentController.shared.documents.isEmpty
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
        else if windows.isEmpty { openDefault() }
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { _ = applicationOpenUntitledFile(sender) }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        WorktreeProfile.current?.server?.stop()
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        queued.append(contentsOf: urls.filter(\.isFileURL).prefix(max(0, 32 - queued.count)))
        if current == nil { session.showLogin() } else { nextFile() }
    }

    private func nextFile() {
        guard operation == nil, !queued.isEmpty, current != nil else { return }
        openFile(queued.removeFirst())
    }

    private func cancelPending() {
        catalogRefresh?.cancel()
        outgoing.cancelAll()
        for owner in windows { owner.previews.cancelAll() }
        operation?.cancel()
        operation = nil
        queued.removeAll()
        documents.cancelPending()
    }

    private func signedIn() {
        guard let api = session.api, let profile = session.profile else { return }
        do {
            let library = try WorkspaceLibrary(api: api, profile: profile, offline: session.isOffline)
            self.library = library
            for doc in documents.documents {
                for controller in doc.windowControllers { controller.window?.isExcludedFromWindowsMenu = false }
                doc.showWindows()
            }
            let opening = documents.resumePending()
            if !queued.isEmpty && windows.isEmpty { nextFile(); return }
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

    func openDefault() {
        guard windows.isEmpty else { return }
        runOperation { [weak self] library in
            guard let self else { return }
            let opened = try await defaultWorkspace(library)
            try present(opened, library: library)
        }
    }

    func defaultWorkspace(_ library: WorkspaceLibrary) async throws -> OpenWorkspace {
        if let copy = library.copies.first(where: { $0.isDefault == true }) {
            outgoing.cancel(path: copy.path)
        }
        return try await library.openDefault()
    }

    func runOperation(_ action: @escaping @MainActor (WorkspaceLibrary) async throws -> Void) {
        guard operation == nil, let library = current else { return }
        catalogRefresh?.cancel()
        operation = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do { try await action(library) }
            catch {
                guard !Task.isCancelled, current === library else { return }
                if case SyncFailure.authentication = error {
                    session.expire(library.api)
                } else if !(error is CancellationError) {
                    if windows.isEmpty && documents.documents.isEmpty {
                        operation = nil
                        retryOpening(error, library: library)
                        return
                    }
                    report(error)
                }
            }
            guard !Task.isCancelled, current === library else { return }
            operation = nil
            nextFile()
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
    }

    func activate(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        outgoing.cancel(path: path)
        guard let window = windows.first(where: { $0.store.url.path == path }) else { return false }
        if window.window?.isExcludedFromWindowsMenu == true {
            runOperation { [weak self] library in
                guard let self else { return }
                do { try await unlock(window, library: library) }
                catch AccountError.notFound { revoke(window) }
            }
        } else {
            window.window?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func present(_ opened: OpenWorkspace, library: WorkspaceLibrary) throws {
        try requireCurrent(library)
        let store = opened.store
        guard !windows.contains(where: { $0.store.id == store.id }) else {
            throw WorkspaceIssue("같은 워크스페이스의 다른 사본이 열려 있습니다. 먼저 해당 창을 닫아 주세요.")
        }
        let controller = WorkspaceWindow(store: store)
        controller.lease = opened.lease
        controller.remoteID = opened.binding.workspace
        connectExplorer(controller, library: library)
        controller.onClose = { [weak self, weak controller] in
            guard let self else { return }
            windows.removeAll { $0 === controller }
        }
        try controller.start()
        try authorize(controller, library: library)
        windows.append(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        refreshExplorer(library)
        NSApp.activate(ignoringOtherApps: true)
    }

    func authorize(_ window: WorkspaceWindow, library: WorkspaceLibrary) throws {
        guard let binding = try window.store.syncBinding() else { return }
        let api = library.api
        if try window.store.syncCursor() == 0 {
            // The catalog omits new spaces until the first upload has committed.
            window.syncUI.onFirstSync = { [weak self, weak library] in
                guard let self, let library, current === library,
                      !library.available.contains(where: { $0.id == binding.workspace }) else { return }
                refreshExplorer(library)
            }
        }
        window.syncUI.onAccessFailure = { [weak self, weak window] failure in
            guard let self, let window, session.api == api else { return }
            if case .authentication = failure { session.expire(api) }
            else { revoke(window) }
        }
        try window.syncUI.authorize(SyncEndpoint(api: api, binding: binding))
    }

    func revoke(_ controller: WorkspaceWindow) {
        guard let id = controller.remoteID else { return }
        current?.revoke(id)
        outgoing.cancel(remoteID: id)
        for target in windows where target.remoteID == id {
            target.syncUI.stop()
            target.previews.cancelAll()
            hideEditor(target.window)
            if target.prepareToClose() { target.close() }
        }
        if let current {
            if windows.isEmpty {
                cancelPending()
                openDefault()
            } else {
                updateExplorers(current)
            }
        }
    }

    private func unlock(_ window: WorkspaceWindow, library: WorkspaceLibrary) async throws {
        guard let binding = try WorkspaceStore.readBinding(window.store.db),
              binding.account?.userID == library.api.userID else { throw AccountError.notFound }
        let remote = try await library.verifiedWorkspace(binding.workspace)
        try requireCurrent(library)
        guard windows.contains(where: { $0 === window }) else { return }
        guard try library.binding(for: remote) == binding else { throw AccountError.notFound }
        try authorize(window, library: library)
        window.window?.isExcludedFromWindowsMenu = false
        connectExplorer(window, library: library)
        window.showWindow(nil)
        refreshExplorer(library)
    }

    private func hideEditor(_ window: NSWindow?) {
        window?.isExcludedFromWindowsMenu = true
        window?.orderOut(nil)
    }

    private func lock() {
        cancelPending()
        library = nil
        for window in windows {
            window.syncUI.stop()
            hideEditor(window.window)
        }
        for doc in documents.documents {
            for controller in doc.windowControllers { hideEditor(controller.window) }
        }
    }

    @objc func logout(_ sender: Any?) {
        guard current != nil, windows.allSatisfy({ $0.prepareToClose() }) else { return }
        signingOut = true
        cancelPending()
        documents.closeAllDocuments(withDelegate: self, didCloseAllSelector: #selector(didClose(_:all:context:)),
                                    contextInfo: nil)
    }

    @objc private func didClose(_ sender: NSDocumentController, all closed: Bool,
                                context: UnsafeMutableRawPointer?) {
        defer { signingOut = false }
        guard closed, windows.allSatisfy({ $0.prepareToClose() }) else { return }
        for window in windows { window.close() }
        lock()
        session.logout()
    }

    func prepareToQuit() -> Bool {
        guard windows.allSatisfy({ $0.prepareToClose() }) else { return false }
        cancelPending()
        return true
    }

    func report(_ error: Error) { NSAlert(error: error).runModal() }
}

extension UTType {
    static let r6Workspace = UTType(exportedAs: "com.opqrapp.r6.workspace", conformingTo: .package)
}
