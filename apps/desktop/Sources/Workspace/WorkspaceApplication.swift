import AppKit
import UniformTypeIdentifiers

final class WorkspaceButton: NSButton {
    override var isEnabled: Bool {
        didSet {
            if isEnabled != oldValue { window?.invalidateCursorRects(for: self) }
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled { addCursorRect(visibleRect, cursor: .pointingHand) }
    }
}

@MainActor
final class WorkspaceApplication: NSObject, NSApplicationDelegate {
    private var windows: [WorkspaceWindow] = []
    private var downloading: Task<Void, Never>?
    private let defaults: UserDefaults
    private let defaultWorkspace: URL
    private let recentKey = "r6.recentWorkspaces"
    private var recent: [String] { defaults.stringArray(forKey: recentKey) ?? [] }
    private var workspace: WorkspaceWindow? { NSApp.mainWindow?.windowController as? WorkspaceWindow }

    init(defaults: UserDefaults = .standard, applicationSupport: URL = .applicationSupportDirectory) {
        self.defaults = defaults
        let directory = WorktreeProfile.current?.workspaceDirectory ?? applicationSupport
            .appendingPathComponent(AppChannel.current.bundleIdentifier, isDirectory: true)
        defaultWorkspace = directory.appendingPathComponent("나의 워크스페이스.r6workspace", isDirectory: true)
        super.init()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        WorktreeProfile.current?.server?.stop()
    }

    // AppKit opens .r6 documents itself, without sending their URLs to this delegate.
    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        if let last = recent.first {
            open(URL(fileURLWithPath: last))
        } else {
            openDefaultWorkspace()
        }
        return !windows.isEmpty
    }

    private func openDefaultWorkspace() {
        let files = FileManager.default
        do {
            try files.createDirectory(at: defaultWorkspace.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            report(error)
            return
        }
        do {
            _ = try files.attributesOfItem(atPath: defaultWorkspace.path)
            open(defaultWorkspace)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
                                            error.code == NSFileReadNoSuchFileError {
            open(defaultWorkspace, create: true)
        } catch {
            report(error)
        }
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        for url in urls { open(url) }
    }

    func prepareToQuit() -> Bool {
        guard windows.allSatisfy({ $0.prepareToClose() }) else { return false }
        downloading?.cancel()
        return true
    }

    @objc func createWorkspace(_ sender: Any?) {
        let panel = NSSavePanel()
        panel.title = "새 워크스페이스"
        if let profile = WorktreeProfile.current { panel.directoryURL = profile.workspaceDirectory }
        panel.prompt = "만들기"
        panel.nameFieldStringValue = defaultWorkspace.lastPathComponent
        panel.allowedContentTypes = [.r6Workspace]
        panel.isExtensionHidden = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url, create: true)
    }

    @objc func chooseWorkspace(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.title = "워크스페이스 또는 개요 열기"
        if let profile = WorktreeProfile.current { panel.directoryURL = profile.workspaceDirectory }
        panel.allowedContentTypes = [.r6Workspace, UTType(filenameExtension: "r6") ?? .json]
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url)
    }

    @objc func downloadWorkspace(_ sender: Any?) {
        guard downloading == nil, WorktreeProfile.current?.isSync != false else { return }
        do {
            guard let endpoint = try SyncDialog.download(sender as? SyncBinding).prompt() else { return }
            let panel = NSSavePanel()
            panel.title = "서버에서 가져올 워크스페이스의 저장 위치"
            if let profile = WorktreeProfile.current { panel.directoryURL = profile.workspaceDirectory }
            panel.nameFieldStringValue = "서버 사본.r6workspace"
            panel.prompt = "가져오기"
            panel.allowedContentTypes = [.r6Workspace]
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            let progress = NSAlert()
            progress.messageText = "서버에서 워크스페이스를 가져오는 중…"
            progress.addButton(withTitle: "취소")
            let parent = NSApp.mainWindow
            downloading = Task { [weak self] in
                guard let self else { return }
                var failure: Error?
                do { try await SyncDownload.save(endpoint, to: url) }
                catch { failure = error }
                downloading = nil
                if let parent, parent.attachedSheet === progress.window {
                    parent.endSheet(progress.window, returnCode: .stop)
                }
                guard !Task.isCancelled else { return }
                if let failure { report(failure) } else { open(url) }
            }
            if let parent {
                let task = downloading
                progress.beginSheetModal(for: parent) { result in
                    if result != .stop { task?.cancel() }
                }
            }
        } catch { report(error) }
    }

    @objc func newDocumentHere(_ sender: Any?) {
        if let workspace {
            workspace.newWorkspaceDocument(sender)
        } else if NSApp.mainWindow?.windowController?.document is OutlineDocument {
            NSDocumentController.shared.newDocument(sender)
        } else {
            createWorkspace(sender)
        }
    }

    static func leaseForEditing(_ store: WorkspaceStore) throws -> WorkspaceLease {
        let lease = try WorkspaceLease(url: store.url)
        // Even offline edits enter the outbox and could be sent by another build.
        if let binding = try store.syncBinding() {
            let saved = try SyncBinding.validated(server: binding.server, workspace: binding.workspace)
            guard AppChannel.current.allows(server: saved.server) else {
                if WorktreeProfile.current != nil {
                    throw WorkspaceIssue("이 워크트리에서 사용할 수 없는 서버에 연결된 워크스페이스입니다.")
                }
                let target = AppChannel.allCases.first { $0.allows(server: saved.server) }
                throw WorkspaceIssue("이 워크스페이스는 다른 서버에 연결되어 있습니다. \(target?.name ?? "연결한 앱")에서 열어 주세요.")
            }
        }
        return lease
    }

    private func open(_ url: URL, create: Bool = false) {
        if !create && url.pathExtension.lowercased() == "r6" {
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { [weak self] _, _, error in
                if let error { self?.report(error) }
            }
            return
        }
        do {
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            if let existing = windows.first(where: { $0.store.url.path == path }) {
                existing.showWindow(nil)
                return
            }
            let store = try WorkspaceStore(url: url, create: create)
            guard !windows.contains(where: { $0.store.id == store.id }) else {
                throw WorkspaceIssue("같은 워크스페이스의 다른 사본이 열려 있습니다. 먼저 해당 창을 닫아 주세요.")
            }
            let lease = try Self.leaseForEditing(store)
            if create { _ = try store.create(.document, name: "제목 없음", parent: nil) }
            let controller = WorkspaceWindow(store: store)
            controller.lease = lease
            controller.onClose = { [weak self, weak controller] in
                self?.windows.removeAll { $0 === controller }
            }
            try controller.start()
            windows.append(controller)
            controller.showWindow(nil)
            controller.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            defaults.set([path] + recent.filter { $0 != path }.prefix(9), forKey: recentKey)
        } catch {
            report(error)
        }
    }

    private func report(_ error: Error) {
        guard windows.isEmpty, NSDocumentController.shared.documents.isEmpty else {
            NSAlert(error: error).runModal()
            return
        }
        let alert = NSAlert()
        alert.messageText = error.localizedDescription
        alert.addButton(withTitle: "다른 파일 열기…")
        alert.addButton(withTitle: "새 워크스페이스…")
        alert.addButton(withTitle: "취소")
        switch alert.runModal() {
        case .alertFirstButtonReturn: chooseWorkspace(nil)
        case .alertSecondButtonReturn: createWorkspace(nil)
        default: break
        }
    }

    @objc func openRecent(_ sender: NSMenuItem) {
        if let path = sender.representedObject as? String { open(URL(fileURLWithPath: path)) }
    }
}

extension WorkspaceApplication: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for path in recent {
            let url = URL(fileURLWithPath: path)
            let item = menu.addItem(withTitle: url.deletingPathExtension().lastPathComponent,
                                    action: #selector(openRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = path
            item.toolTip = path
        }
        if menu.items.isEmpty {
            menu.addItem(withTitle: "최근 워크스페이스 없음", action: nil, keyEquivalent: "")
        }
    }
}

extension UTType {
    static let r6Workspace = UTType(exportedAs: "com.opqrapp.r6.workspace", conformingTo: .package)
}
