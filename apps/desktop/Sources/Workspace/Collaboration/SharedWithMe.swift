import AppKit

extension WorkspaceChoice {
    var sharedAccess: CollaborationAccess? {
        guard let access = remote?.access ?? copy?.access, access.isDirectShare else { return nil }
        return access
    }
}

extension NavigationSidebar {
    func updateShares(_ choices: [WorkspaceChoice]) {
        let count = choices.lazy.filter { $0.sharedAccess != nil }.count
        shares.title = count == 0 ? "" : "공유받은 항목  \(count)"
        shares.setAccessibilityLabel(shares.title)
        shares.toolTip = "내가 초대받은 문서와 워크스페이스"
    }

    @objc func showShares() {
        guard let library = explorerLibrary else { return }
        let menu = sharingMenu(library)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: shares.bounds.maxY), in: shares)
    }

    func sharingMenu(_ library: WorkspaceLibrary) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let choices = library.choices.filter { $0.sharedAccess != nil }
        for group in library.profile.organizations {
            let items = choices.filter { $0.organizationID == group.id }
            guard !items.isEmpty else { continue }
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(.sectionHeader(title: library.profile.organizationTitle(group)))
            for choice in items {
                guard let access = choice.sharedAccess else { continue }
                let label = choice.name + "  ·  " + access.role.title
                let item = menu.addItem(withTitle: label, action: #selector(openShare(_:)), keyEquivalent: "")
                let document = access.documentID != nil
                item.image = NSImage(systemSymbolName: document ? "doc.text" : "square.3.layers.3d",
                                     accessibilityDescription: document ? "문서" : "워크스페이스")
                item.representedObject = choice
                item.target = self
                item.state = controller?.remoteID == choice.id ? .on : .off
            }
        }
        return menu
    }

    @objc private func openShare(_ item: NSMenuItem) {
        guard let choice = item.representedObject as? WorkspaceChoice else { return }
        onExplorerAction?(.open(choice))
    }
}

extension WorkspaceApplication {
    func applicationDidBecomeActive(_ notification: Notification) {
        checkShares()
    }

    // Only one foreground window requests the catalog, even with multiple open workspaces.
    func checkShares() {
        guard let library = current, operation == nil, NSApp.modalWindow == nil,
              let owner = windows.first(where: { $0.windowIsActive }),
              owner.collaboration.access != nil, !owner.syncUI.paused, owner.window?.attachedSheet == nil,
              !owner.importing, !owner.panel.isSearching, owner.editor?.rowDrag == nil,
              ProcessInfo.processInfo.systemUptime - library.lastCatalogCheck >= 30 else { return }
        refreshExplorer(library, background: true)
    }
}
