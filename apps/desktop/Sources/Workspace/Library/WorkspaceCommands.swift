import AppKit
import UniformTypeIdentifiers

extension UTType {
    static let r6Workspace = UTType(exportedAs: "com.opqrapp.r6.workspace", conformingTo: .package)
}

extension WorkspaceApplication: NSMenuItemValidation {
    @objc func chooseFile(_ sender: Any?) {
        guard let library = current else { return }
        let panel = NSOpenPanel()
        panel.title = "워크스페이스 또는 개요 열기"
        if let profile = WorktreeProfile.current { panel.directoryURL = profile.workspaceDirectory }
        panel.allowedContentTypes = [.r6Workspace, UTType(filenameExtension: "r6") ?? .json]
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK, let url = panel.url, current === library else { return }
        application(NSApp, open: [url])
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

    func openFile(_ url: URL) {
        guard let library = current else { return }
        if !url.isFileURL {
            if let link = InvitationLink(url) {
                if let target = link.server, target != SyncServer.current {
                    switchServer(to: target, forLink: true)
                    return
                }
                library.invitationFocus = .link
                if windows.isEmpty { openDefault() } else { refreshExplorer(library, manual: true) }
            } else if let link = DocumentLink(url) {
                openDocumentLink(link)
            }
            return
        }
        if url.pathExtension.lowercased() == "r6" {
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { [weak self] _, _, error in
                if let error, self?.current === library { self?.report(error) }
            }
            return
        }
        if activate(url) { return }
        do {
            let path = try WorkspaceStore.packageRoot(at: url).path
            if let known = library.copies.first(where: { $0.path == path }) {
                runOperation { [weak self] library in try await self?.openCopy(known, library: library) }
            } else if try WorkspaceStore.connection(at: url) == nil {
                let title = url.deletingPathExtension().lastPathComponent
                guard let (name, org) = SyncDialog.registration(profile: library.profile, initialName: title),
                      current === library else { return }
                runOperation { [weak self] library in
                    let imported = try await library.create(name: name, organizationID: org, source: url)
                    try self?.present(imported, library: library)
                }
            } else {
                runOperation { [weak self] library in
                    let opened = try await library.open(url, confirm: SyncDialog.confirm)
                    try self?.present(opened, library: library)
                }
            }
        } catch { report(error) }
    }

    func activate(_ url: URL) -> Bool {
        guard let path = try? WorkspaceStore.packageRoot(at: url).path else { return false }
        outgoing.cancel(path: path)
        guard let space = openSpaces.first(where: { $0.store.url.path == path }),
              let window = space.selectedWindows.first ?? space.windows.first else { return false }
        if window.window?.isExcludedFromWindowsMenu == true {
            runOperation { [weak self] library in
                guard let self else { return }
                do { try await unlock(window, library: library) }
                catch AccountError.notFound { revoke(window) }
            }
        } else {
            if let id = window.paneLayout.tabIDs.first(where: { window.panes.contents[$0]?.space === space }),
               window.space !== space { window.activateTab(id) }
            window.window?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func openCopy(_ item: WorkspaceCopy, library: WorkspaceLibrary) async throws {
        if activate(item.url) { return }
        let opened = try await library.resume(item)
        try present(opened, library: library)
    }

    @objc func downloadWorkspace(_ sender: Any?) {
        guard let binding = sender as? SyncBinding, let library = current else { return }
        let panel = NSSavePanel()
        panel.title = "서버판 따로 가져오기"
        panel.nameFieldStringValue = "서버 사본.r6workspace"
        panel.directoryURL = WorktreeProfile.current?.workspaceDirectory
        panel.allowedContentTypes = [.r6Workspace]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url, current === library else { return }
        runOperation { [weak self] library in
            let remote = try await library.verifiedWorkspace(binding.workspace)
            let opened = try await library.download(remote, to: url)
            try self?.present(opened, library: library)
        }
    }

    @objc func newDocumentHere(_ sender: Any?) {
        guard current != nil else { return }
        if let workspace = NSApp.mainWindow?.windowController as? WorkspaceWindow {
            workspace.newWorkspaceDocument(sender)
        } else if NSApp.mainWindow?.windowController?.document is OutlineDocument {
            NSDocumentController.shared.newDocument(sender)
        } else {
            _ = applicationOpenUntitledFile(NSApp)
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem is CommandMenuItem, let key = NSApp.keyWindow,
           let owner = (key.sheetParent ?? key).windowController as? WorkspaceWindow,
           owner.shortcutEditor != nil || owner.commandPalette != nil { return false }
        if menuItem.action == #selector(newDocumentHere(_:)),
           let workspace = NSApp.mainWindow?.windowController as? WorkspaceWindow {
            return current != nil && workspace.canAddToSelection
        }
        return current != nil
    }
}
