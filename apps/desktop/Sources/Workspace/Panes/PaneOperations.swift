import AppKit

extension WorkspaceWindow {
    func performPaneAction(_ action: PaneAction) {
        guard !importing, window?.attachedSheet == nil, !panes.switching else { return }
        finding.opening = nil
        do {
            switch action {
            case .ancestor(let id, let destination):
                guard paneView.tiles[id]?.isHidden == false else { return }
                activatePane(id)
                guard paneLayout.activePane == id, let editor else { return }
                clearFindHighlight()
                switch destination {
                case .document(let document):
                    if document == currentID { editor.goHome(nil) }
                case .branch(let row):
                    editor.returnToAncestor(row)
                }
            case .newTab: chooseTabDocument()
            case .close(let pane):
                if let tab = paneLayout.group(pane)?.active { try closeTab(tab) }
            case .closeTab(let tab): try closeTab(tab)
            case .reopen: try reopenPanes()
            case .split(let pane, let direction):
                try splitDocument(in: pane, toward: direction)
            case .document(let document, let id, let direction):
                try openInPane(document, at: id, direction: direction)
            case .back, .forward:
                let back: Bool
                if case .back = action { back = true } else { back = false }
                if let id = paneHistory.step(back: back, in: paneLayout) { activateTab(id) }
            default: rearrange(action)
            }
        } catch { showError(error) }
    }

    private func rearrange(_ action: PaneAction) {
        let bounds = paneView.paneBounds
        var layout = paneLayout
        let changed: Bool
        switch action {
        case .activate(let id):
            activatePane(id)
            return
        case .selectTab(let id):
            activateTab(id)
            return
        case .nextTab(let forward):
            guard let tabs = layout.activeGroup?.tabs else { return }
            guard let i = tabs.firstIndex(where: { $0.id == layout.activeTab?.id }) else { return }
            let next = (i + (forward ? 1 : tabs.count - 1)) % tabs.count
            changed = layout.selectTab(tabs[next].id)
        case .move(let id, let other, let direction):
            if let direction { changed = layout.move(id, beside: other, toward: direction, in: bounds) }
            else { changed = layout.swap(id, with: other) }
        case .moveTab(let tab, let pane, let index):
            changed = layout.moveTab(tab, to: pane, at: index)
        case .splitTab(let tab, let pane, let direction):
            changed = layout.splitTab(tab, beside: pane, toward: direction, in: bounds)
        case .reorder(let id, let index): changed = layout.reorder(id, to: index)
        case .zoom(let id): changed = layout.toggleZoom(id)
        case .balance: changed = layout.balance()
        case .focus(let direction), .shift(let direction):
            guard let active = layout.activePane,
                  let target = layout.neighbor(of: active, toward: direction, in: bounds) else { return }
            if case .focus = action { changed = layout.focus(target) }
            else { changed = layout.move(active, beside: target, toward: direction, in: bounds) }
        default: return
        }
        if changed { applyLayout(layout) }
    }

    private func splitDocument(in pane: UUID, toward direction: PaneDirection) throws {
        guard let group = paneLayout.group(pane), let source = panes.contents[group.active],
              !source.session.privateActionPending else { return }
        var layout = paneLayout
        let tab = UUID()
        guard layout.split(pane, adding: tab, toward: direction, in: paneView.paneBounds) else {
            window?.subtitle = "패널을 나눌 공간이 부족하거나 탭이 가득 찼습니다."
            return
        }

        // The button can belong to a different pane than the one composing text.
        editor?.finishComposition()
        let copy = try PaneContent(source.session, space: source.space, copying: source)
        layout.keepTab(group.active)
        attach(copy, at: tab)
        applyLayout(layout)
    }

    // Explicit drops move an existing tab. Ordinary opens only select it.
    func openInPane(_ document: String, at pane: UUID, direction: PaneDirection? = nil) throws {
        guard let group = paneLayout.group(pane) else { return }
        var layout = paneLayout
        if let existing = space.owner(of: document, preferring: self) {
            let tab = existing.tab
            if existing.window !== self {
                existing.window.transferTab(tab, to: self, at: group.tabs.count, in: pane, direction: direction)
                return
            }
            if let direction {
                guard layout.splitTab(tab, beside: pane, toward: direction, in: paneView.paneBounds) else {
                    window?.subtitle = "이 탭을 여기로 분할할 수 없습니다."
                    return
                }
            } else if layout.group(for: tab)?.id == pane {
                layout.selectTab(tab)
            } else {
                guard layout.moveTab(tab, to: pane) else { return }
            }
            layout.keepTab(tab)
            applyLayout(layout)
            return
        }

        let tab = UUID()
        if let direction {
            guard layout.split(pane, adding: tab, toward: direction, in: paneView.paneBounds) else {
                window?.subtitle = "패널을 나눌 공간이 부족하거나 탭이 가득 찼습니다."
                return
            }
        } else if !layout.newTab(tab, in: pane) {
            throw WorkspaceIssue("탭을 닫은 뒤 문서를 다시 열어 주세요.")
        }
        let session = try self.document(document, in: store, entries: entries)
        try showContent(session, at: tab, layout: layout)
    }

    func openPaneTab(_ documentID: String) throws {
        guard !focusDocument(documentID) else { return }
        var layout = paneLayout
        let tab = UUID()
        guard layout.newTab(tab) else { throw WorkspaceIssue("탭을 닫은 뒤 문서를 다시 열어 주세요.") }
        let session = try document(documentID, in: store, entries: entries)
        try showContent(session, at: tab, layout: layout)
    }

    func showContent(_ session: DocumentSession, at id: UUID, layout: PaneLayout, in target: PaneWorkspace? = nil) throws {
        let source = target ?? space
        assert(layout.activeTab?.id == id && panes.contents[id] == nil && panes.session(for: session.id, in: source) == nil)
        editor?.finishComposition()
        editor?.endTypingGroup()
        let content = try PaneContent(session, space: source)
        // A preview replacement gets a new tab ID. Never remove the previous editor until
        // the replacement is ready and the previous tab is still an unedited preview.
        if let previous = paneLayout.previewTabID, layout.group(for: previous) == nil {
            if previous == paneLayout.activeTab?.id {
                clearFindHighlight()
                window?.makeFirstResponder(nil)
            }
            panes.release(previous)
        }
        attach(content, at: id)
        applyLayout(layout, replacing: true)
    }

    private func closeTab(_ id: UUID) throws {
        guard let content = panes.contents[id], paneLayout.group(for: id) != nil else { return }
        if content.visibility == .draft {
            guard !content.session.privateActionPending else { return }
            if finding.tabs?.temporary == id { previewFindHit(nil); return }
            for peer in content.space.windows {
                if let preview = peer.finding.tabs?.temporary, peer.panes.contents[preview]?.session === content.session {
                    peer.previewFindHit(nil)
                }
            }
            if !content.session.hasMultipleViews {
                content.editor.finishComposition()
                try closePrivateTab(id, content: content)
                return
            }
        }
        if paneLayout.tabs.count == 1 {
            window?.performClose(nil)
            return
        }
        editor?.finishComposition()
        if !content.session.hasMultipleViews { try saveSession(content.session) }
        var next = paneLayout
        guard next.closeTab(id) else { return }
        if content.visibility != .draft {
            closedPanes.append(ClosedPanes(layout: paneLayout, tab: id, content: content))
            if closedPanes.count > 12 { closedPanes.removeFirst() }
        }
        let removedActive = paneLayout.activeTab?.id == id
        if removedActive {
            clearFindHighlight()
            window?.makeFirstResponder(nil)
        }
        panes.release(id)
        applyLayout(next, replacing: removedActive)
    }
}

extension WorkspaceWindow {
    private func chooseTabDocument() {
        let bar = paneView.tabBar
        let menu = tabDocumentMenu()
        guard !menu.items.isEmpty else { return }
        let anchor = bar.newTabAnchor
        menu.popUp(positioning: nil, at: CGPoint(x: anchor.minX, y: anchor.maxY), in: bar)
    }

    func tabDocumentMenu() -> NSMenu {
        let menu = NSMenu.r6Menu()
        func add(_ title: String, _ id: String?, image: NSImage?) {
            let item = menu.addItem(withTitle: title, action: #selector(pickTabDocument(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = id.map { (space.store.id, $0) }
            item.image = image
        }
        for entry in space.explorerEntries where entry.kind == .document && !entry.isDraft {
            add(path(entry), entry.id, image: NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil))
        }
        if !space.privateEntries.isEmpty {
            let personal = try? store.existingPrivateTabStore()
            for entry in space.privateEntries where space.draft(entry.id)?.isDraft != false {
                let title = privateTabMenuTitle(entry, personal: personal)
                add(title, entry.id, image: PrivateTabIcon.image)
            }
        }
        if canAddToSelection {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            add("새 문서…", nil, image: NSImage(systemSymbolName: "plus", accessibilityDescription: nil))
        }
        return menu
    }

    private func privateTabMenuTitle(_ entry: WorkspaceEntry, personal: WorkspaceStore?) -> String {
        let row: WorkspaceRow?
        if let editor = panes.session(for: entry.id, in: space)?.editor, let first = editor.outline.rows.first {
            row = try? editor.workspace?.export.row(first)
        } else {
            row = try? personal?.privateTabHeading(entry.id)
        }
        guard let row, !row.content.isEmpty else { return entry.name }
        let text = row.content.lazy.compactMap { $0.text ?? $0.caption ?? $0.name }.joined()
        let excerpt = String(text.prefix(48).prefix { !$0.isNewline }).trimmingCharacters(in: .whitespaces)
        return excerpt.isEmpty ? entry.name : entry.name + " · " + excerpt
    }

    @objc private func pickTabDocument(_ item: NSMenuItem) {
        guard !importing, window?.attachedSheet == nil, !panes.switching else { return }
        do {
            if let (workspace, document) = item.representedObject as? (String, String) {
                guard store.id == workspace,
                      space.byID[document]?.kind == .document || space.isPrivateTab(document) else { return }
                try openPaneTab(document)
            } else if item.representedObject == nil, canAddToSelection {
                editEntryName(.document(sidebar.selection))
            }
        } catch { showError(error) }
    }
}
