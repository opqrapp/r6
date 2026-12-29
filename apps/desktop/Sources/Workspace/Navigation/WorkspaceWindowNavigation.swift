import AppKit

extension WorkspaceWindow {
    private func caretKey(_ store: WorkspaceStore) -> String { "r6.caret." + store.id }

    func saveForClose() throws {
        if finding.tabs != nil { previewFindHit(nil) }
        // Save conflicts must be resolved in a window that actually contains the document.
        var saved = Set<ObjectIdentifier>()
        for id in paneLayout.tabIDs {
            guard let session = panes.contents[id]?.session else { throw WorkspaceIssue("열린 문서를 찾을 수 없습니다.") }
            if saved.insert(ObjectIdentifier(session)).inserted { try saveSession(session) }
        }
        guard !preservingPaneArchive else { return }
        savePaneArchive()
    }

    func savePaneCaret(_ content: PaneContent) {
        let editor = content.editor
        guard !content.session.dirty, let row = editor.workspaceRowID else { return }
        // A new window should never reopen with text or a whole branch selected for deletion.
        let caret: [String: Any] = [
            "document": content.session.id, "revision": content.session.revision, "row": row,
            "index": editor.lines[editor.selectedLines.lowerBound].row, "column": editor.selection().start
        ]
        UserDefaults.standard.set(caret, forKey: caretKey(content.space.store))
    }

    func restoreSavedCaret() {
        guard let editor, let currentID, let currentRevision,
              let caret = UserDefaults.standard.dictionary(forKey: caretKey(store)),
              caret["document"] as? String == currentID, caret["revision"] as? Int64 == currentRevision,
              let index = caret["index"] as? Int, editor.outline.rows.indices.contains(index),
              let id = caret["row"] as? String, let column = caret["column"] as? Int else { return }
        let row = editor.outline.rows[index]
        guard editor.workspace?.ids[row.id] == id, row.collaborationColumn(column) == column else { return }
        editor.restore(.init(row.id, column))
        editor.scrollRangeToVisible(editor.selectedRange())
    }

    func connectNavigation() {
        panel.controller = self
        rail.connect(to: self)
        dock.connect()
        connectFileCommands()
        sidebar.isPinned = { [weak self] id in self?.navigation.pins.contains(.document(id)) == true }
        sidebar.onMove = { [weak self] entry, parent in
            guard let self, self.canOrganize else { return }
            do {
                try self.moveEntry(entry, to: parent)
            } catch { self.showError(error) }
        }
    }

    var currentTarget: SidebarTarget? {
        guard current?.isPrivateTab != true || activeEntry != nil else { return nil }
        if let editor, let focus = editor.focusID, let id = editor.workspace?.ids[focus] { return .branch(id) }
        return currentID.map(SidebarTarget.document)
    }

    func path(_ entry: WorkspaceEntry) -> String {
        let entries = space.explorerEntries
        var parts = [entry.name]
        var parent = entry.parent
        while let id = parent, parts.count <= entries.count, let folder = entries.first(where: { $0.id == id }) {
            parts.append(folder.name)
            parent = folder.parent
        }
        return parts.reversed().joined(separator: "  ›  ")
    }

    func updateNavigation() {
        do {
            panel.update(try navigation.destinations(entries: space.explorerEntries))
            paneView.refreshNavigation()
            panel.render()
        } catch {
            window?.subtitle = "탐색 목록을 갱신할 수 없습니다. " + error.localizedDescription
        }
    }

    func togglePin(_ target: SidebarTarget) {
        let adding = !navigation.pins.contains(target)
        do {
            // A newly typed branch might not exist in the store until this save.
            if adding, case .branch = target { try saveCurrent() }
            navigation.toggle(target)
            for owner in space.windows {
                if owner.space === space { owner.updateNavigation() }
                else { owner.paneView.refreshNavigation() }
            }
            if adding { panel.revealPin(target) }
        } catch { showError(error) }
    }

    @objc func toggleCurrentPin(_ sender: Any?) {
        editor?.finishComposition()
        if let target = currentTarget { togglePin(target) }
    }

    @objc func toggleBranchPin(_ sender: Any?) {
        guard current?.isPrivateTab != true || activeEntry != nil else { return }
        editor?.finishComposition()
        if let id = editor?.workspaceRowID { togglePin(.branch(id)) }
    }

    func openDestination(_ destination: SidebarDestination, keepOpen: Bool = false) throws {
        guard let id = destination.documentID else { throw WorkspaceIssue("즐겨찾기에 추가한 항목을 찾을 수 없습니다.") }
        if let (target, tab) = space.owner(of: id, preferring: self), target !== self {
            if target.space !== space {
                try target.saveCurrent()
                target.activateTab(tab)
                guard target.space === space else { throw SyncFailure.busy }
            }
            try target.openDestination(destination, keepOpen: keepOpen)
            target.window?.makeKeyAndOrderFront(nil)
            return
        }
        if keepOpen, currentID == id, currentTarget == destination.target {
            // The first click already positioned the caret in this branch.
            try openSidebarDocument(id, keepOpen: true, reveal: false)
            return
        }
        if case .branch(let row) = destination.target {
            try saveCurrent()
            guard let header = try navigation.branchHeader(row) else {
                updateNavigation()
                throw WorkspaceIssue("즐겨찾기에 추가한 항목을 찾을 수 없습니다.")
            }
            try openSidebarDocument(header.documentID, keepOpen: keepOpen, reveal: false)
            try editor?.navigate(to: row)
        } else {
            try openSidebarDocument(id, keepOpen: keepOpen, reveal: false)
            editor?.goHome(nil)
        }
        sidebar.shortcutDocument = activeEntry
        if let index = panel.pins.firstIndex(where: { $0.target == destination.target }) {
            panel.list.select(index)
        } else {
            panel.list.deselectAll(nil)
        }
        window?.makeFirstResponder(editor)
    }

    func revealDocument(_ id: String) {
        showPanel(.pins)
        panel.list.deselectAll(nil)
        panelHost(.pins).layoutSubtreeIfNeeded()
        sidebar.reload(space.explorerEntries, currentID: currentID, selectID: id)
        window?.makeFirstResponder(editor)
    }

    @objc func revealCurrentDocument(_ sender: Any?) {
        if let id = currentID { revealDocument(id) }
    }

    @objc func showSettings(_ sender: Any?) {
        if !isPanelVisible(.settings) { selectPanel(.settings) }
        window?.contentView?.layoutSubtreeIfNeeded()
        panel.settings.focusFirstItem()
    }

    @objc func toggleNavigation(_ sender: Any?) {
        if anySidebarVisible { window?.makeFirstResponder(editor) }
        dock.toggle()
    }

    @objc func quickMove(_ sender: Any?) {
        guard !panel.search.input.hasMarkedText() else { return }
        editor?.finishComposition()
        if panel.isSearching {
            dock.focus(.search)
        } else {
            panel.beginSearch()
            window?.contentView?.layoutSubtreeIfNeeded()
        }
        let input = panel.search.input
        if window?.firstResponder !== input { window?.makeFirstResponder(panel.search) }
        guard window?.firstResponder === input else { return }
        input.setSelectedRange(NSRange(0..<input.string.utf16.count))
    }

    fileprivate var canFindInCurrentDocument: Bool {
        panel.find.canSearchCurrentDocument && !panel.search.input.hasMarkedText()
    }

    @objc func findInCurrentDocument(_ sender: Any?) {
        guard canFindInCurrentDocument else { return }
        quickMove(sender)
        panel.find.header.currentOnly = true
        panel.find.queryChanged()
    }
}

extension WorkspaceMenuCommand {
    static let openFind = Self(command: FindCommands.open, action: #selector(WorkspaceWindow.quickMove(_:))) {
        _, _ in true
    }

    static let findCurrent = Self(command: FindCommands.current,
                                  action: #selector(WorkspaceWindow.findInCurrentDocument(_:))) { owner, _ in
        owner.canFindInCurrentDocument
    }
}
