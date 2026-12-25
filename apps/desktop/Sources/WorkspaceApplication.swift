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
    private var welcome: NSWindow?
    private var openedByFinder = false
    private let recentKey = "r6.recentWorkspaces"
    private var recent: [String] { UserDefaults.standard.stringArray(forKey: recentKey) ?? [] }
    private var workspace: WorkspaceWindow? { NSApp.mainWindow?.windowController as? WorkspaceWindow }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !openedByFinder else { return }
        if let last = recent.first, FileManager.default.fileExists(atPath: last) {
            open(URL(fileURLWithPath: last))
        } else {
            showWelcome()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows visible: Bool) -> Bool {
        if !visible { showWelcome() }
        return false
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        openedByFinder = true
        for url in urls { open(url) }
    }

    func prepareToQuit() -> Bool {
        windows.allSatisfy { $0.prepareToClose() }
    }

    @objc func createWorkspace(_ sender: Any?) {
        let panel = NSSavePanel()
        panel.title = "새 워크스페이스"
        panel.prompt = "만들기"
        panel.nameFieldStringValue = "나의 워크스페이스.r6workspace"
        panel.allowedContentTypes = [.r6Workspace]
        panel.isExtensionHidden = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url, create: true)
    }

    @objc func chooseWorkspace(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.title = "워크스페이스 또는 개요 열기"
        panel.allowedContentTypes = [.r6Workspace, UTType(filenameExtension: "r6") ?? .json]
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url)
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

    private func open(_ url: URL, create: Bool = false) {
        if !create && url.pathExtension.lowercased() == "r6" {
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { [weak self] _, _, error in
                if let error { self?.report(error) } else { self?.welcome?.orderOut(nil) }
            }
            return
        }
        do {
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            if let existing = windows.first(where: { $0.store.url.path == path }) {
                existing.showWindow(nil)
                welcome?.orderOut(nil)
                return
            }
            let store = try WorkspaceStore(url: url, create: create)
            guard !windows.contains(where: { $0.store.id == store.id }) else {
                throw WorkspaceIssue("같은 워크스페이스의 다른 사본이 열려 있습니다. 먼저 해당 창을 닫아 주세요.")
            }
            if create { _ = try store.create(.document, name: "제목 없음", parent: nil) }
            let controller = WorkspaceWindow(store: store)
            controller.onClose = { [weak self, weak controller] in
                self?.windows.removeAll { $0 === controller }
            }
            try controller.start()
            windows.append(controller)
            welcome?.orderOut(nil)
            controller.showWindow(nil)
            controller.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            UserDefaults.standard.set([path] + recent.filter { $0 != path }.prefix(9), forKey: recentKey)
        } catch {
            report(error)
        }
    }

    private func report(_ error: Error) {
        NSAlert(error: error).runModal()
        if windows.isEmpty, NSDocumentController.shared.documents.isEmpty { showWelcome() }
    }

    @objc func openRecent(_ sender: NSMenuItem) {
        if let path = sender.representedObject as? String { open(URL(fileURLWithPath: path)) }
    }

    private func showWelcome() {
        if let welcome { welcome.makeKeyAndOrderFront(nil); return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 448, height: 338),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "r6"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        guard let content = window.contentView else { return }
        let mark = NSImageView()
        mark.image = NSImage(systemSymbolName: "list.bullet.indent", accessibilityDescription: nil)
        mark.symbolConfiguration = .init(pointSize: 46, weight: .medium)
        mark.contentTintColor = .systemOrange
        let name = NSTextField(labelWithString: "r6")
        name.font = .systemFont(ofSize: 32, weight: .bold)
        let label = NSTextField(labelWithString: "워크스페이스에 폴더와 개요 문서를 모아 보세요.")
        label.textColor = .secondaryLabelColor
        let new = WorkspaceButton(title: "새 워크스페이스 만들기…", target: self, action: #selector(createWorkspace(_:)))
        new.keyEquivalent = "\r"
        let open = WorkspaceButton(title: "워크스페이스 또는 개요 열기…", target: self, action: #selector(chooseWorkspace(_:)))
        for button in [new, open] {
            button.controlSize = .large
            button.bezelStyle = .rounded
            button.widthAnchor.constraint(equalToConstant: 245).isActive = true
        }
        let column = NSStackView(views: [mark, name, label, new, open])
        column.orientation = .vertical
        column.alignment = .centerX
        column.spacing = 9
        column.setCustomSpacing(26, after: label)
        column.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(column)
        NSLayoutConstraint.activate([
            column.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            column.centerYAnchor.constraint(equalTo: content.centerYAnchor, constant: 6)
        ])
        window.center()
        welcome = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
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
