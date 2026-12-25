import AppKit

extension WorkspaceWindow {
    func connectNavigation() {
        panel.controller = self
        sidebar.isPinned = { [weak self] id in self?.navigation.pins.contains(.document(id)) == true }
        sidebar.onTogglePin = { [weak self] entry in self?.togglePin(.document(entry.id)) }
        sidebar.onMove = { [weak self] entry, parent in
            guard let self else { return }
            do {
                try self.store.update(entry.id, name: entry.name, parent: parent)
                try self.refresh(selectID: entry.id)
            } catch { self.showError(error) }
        }
    }

    var currentTarget: SidebarTarget? {
        if let editor, let focus = editor.focusID, let id = editor.workspace?.ids[focus] { return .branch(id) }
        return currentID.map(SidebarTarget.document)
    }

    func updateLocation() {
        var location = activeEntry.map(path)
        if let row = editor?.focusedWorkspaceRow { location?.append("  ›  " + row.navigationTitle) }
        let pinned = currentTarget.map(navigation.pins.contains) == true
        detail.show(path: location, pinned: pinned, showingContents: panel.contents != nil)
        panel.render()
    }

    func updateNavigation() {
        do {
            let pins = try navigation.destinations(entries: entries)
            let contents = panel.contents == nil ? nil : try documentContents()
            panel.update(pins, contents: contents)
            updateLocation()
        } catch {
            window?.subtitle = "탐색 목록을 갱신할 수 없습니다. " + error.localizedDescription
        }
    }

    private func documentContents() throws -> [SidebarDestination] {
        guard let id = currentID, let editor, let workspace = editor.workspace else { return [] }
        let rows = editor.outline.rows
        // Root entries and parents form the contents. A long list of leaves stays in the editor.
        let headings = rows.enumerated().compactMap { index, row in
            row.depth == 0 || editor.hasChildren(index) ? row : nil
        }
        return try workspace.rows(headings).map {
            SidebarDestination(target: .branch($0.id), documentID: id, title: $0.navigationTitle,
                               path: "", depth: $0.depth)
        }
    }

    func togglePin(_ target: SidebarTarget) {
        let adding = !navigation.pins.contains(target)
        do {
            // A newly typed branch might not exist in the store until this save.
            if adding, case .branch = target { try saveCurrent() }
            navigation.toggle(target)
            updateNavigation()
            if adding { panel.revealPin(target) }
        } catch { showError(error) }
    }

    @objc func toggleCurrentPin(_ sender: Any?) {
        editor?.finishComposition()
        if let target = currentTarget { togglePin(target) }
    }

    @objc func toggleBranchPin(_ sender: Any?) {
        editor?.finishComposition()
        if let id = editor?.workspaceRowID { togglePin(.branch(id)) }
    }

    func openDestination(_ destination: SidebarDestination, from mode: NavigationList.Mode) throws {
        guard let id = destination.documentID else { throw WorkspaceIssue("바로가기 대상이 없습니다.") }
        if mode == .contents {
            guard case .branch(let row) = destination.target, id == currentID else { return }
            try editor?.navigate(to: row, focus: false)
            window?.makeFirstResponder(editor)
            return
        }
        try saveCurrent()
        if case .branch(let row) = destination.target {
            guard let header = try store.branchHeader(row) else {
                updateNavigation()
                throw WorkspaceIssue("바로가기 대상이 없습니다.")
            }
            try openDocument(header.documentID, reveal: false)
            try editor?.navigate(to: row, focus: true)
        } else {
            try openDocument(id, reveal: false)
            editor?.goHome(nil)
        }
        sidebar.shortcutDocument = activeEntry
        returnToTree()
        if let index = panel.pins.firstIndex(where: { $0.target == destination.target }) {
            panel.list.select(index)
        } else {
            panel.list.deselectAll(nil)
        }
        window?.makeFirstResponder(editor)
    }

    func returnToTree() {
        panel.endSearch()
        if panel.contents != nil {
            panel.update(panel.pins)
            updateLocation()
        }
    }

    func revealDocument(_ id: String) {
        temporarilyRevealed = false
        returnToTree()
        sidebarItem?.isCollapsed = false
        panel.list.deselectAll(nil)
        panel.layoutSubtreeIfNeeded()
        sidebar.reload(entries, currentID: currentID, selectID: id)
        window?.makeFirstResponder(editor)
    }

    @objc func revealCurrentDocument(_ sender: Any?) {
        if let id = currentID { revealDocument(id) }
    }

    @objc func toggleNavigation(_ sender: Any?) {
        guard let sidebarItem else { return }
        temporarilyRevealed = false
        panel.endSearch()
        if !sidebarItem.isCollapsed { window?.makeFirstResponder(editor) }
        sidebarItem.isCollapsed.toggle()
    }

    @objc func quickMove(_ sender: Any?) {
        editor?.finishComposition()
        if sidebarItem?.isCollapsed == true {
            temporarilyRevealed = true
            sidebarItem?.isCollapsed = false
            window?.contentView?.layoutSubtreeIfNeeded()
        }
        window?.makeFirstResponder(panel.search)
        panel.search.selectText(nil)
        panel.beginSearch()
    }

    func restoreAfterSearch() {
        if temporarilyRevealed {
            temporarilyRevealed = false
            sidebarItem?.isCollapsed = true
        }
    }

    @objc func toggleContents(_ sender: Any?) {
        guard let editor else { return }
        editor.finishComposition()
        temporarilyRevealed = false
        panel.endSearch()
        sidebarItem?.isCollapsed = false
        if panel.contents != nil {
            returnToTree()
            window?.makeFirstResponder(editor)
            return
        }
        do {
            let contents = try documentContents()
            panel.update(panel.pins, contents: contents)
            updateLocation()
            panel.layoutSubtreeIfNeeded()
            if let selected = editor.selectedHeadingID,
               let index = contents.firstIndex(where: { $0.target == .branch(selected) }) {
                panel.list.select(index)
            }
            window?.makeFirstResponder(panel.list)
        } catch { showError(error) }
    }
}

extension WorkspaceWindow: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleNavigation(_:)):
            item.title = sidebarItem?.isCollapsed == true ? "사이드바 보기" : "사이드바 가리기"
        case #selector(toggleContents(_:)):
            item.title = panel.contents == nil ? "이 문서 목차" : "폴더와 문서로 돌아가기"
            return editor != nil
        case #selector(toggleBranchPin(_:)):
            guard let row = editor?.workspaceRowID else { return false }
            item.title = navigation.pins.contains(.branch(row)) ? "이 가지를 바로가기에서 해제" : "이 가지를 바로가기에 추가"
        case #selector(revealCurrentDocument(_:)):
            return currentID != nil
        default: break
        }
        return true
    }
}
