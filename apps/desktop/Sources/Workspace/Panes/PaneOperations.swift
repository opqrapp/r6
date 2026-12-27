import AppKit

extension WorkspaceWindow {
    func performPaneAction(_ action: PaneAction) {
        guard !importing, window?.attachedSheet == nil, !panes.switching else { return }
        finding.opening = nil
        do {
            switch action {
            case .ancestor(let id, let destination), .favorite(let id, let destination):
                guard paneView.tiles[id]?.isHidden == false else { return }
                activatePane(id)
                guard paneLayout.activePane == id, let editor else { return }
                if case .favorite = action {
                    editor.finishComposition()
                    if currentTarget == destination { togglePin(destination) }
                    return
                }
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
                guard paneLayout.group(pane) != nil else { return }
                chooseTabDocument(split: PaneSplit(pane: pane, direction: direction))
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
        case .selectTab(let id): changed = layout.selectTab(id)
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

    // Explicit drops and split choices move an existing tab. Ordinary opens only select it.
    func openInPane(_ document: String, at pane: UUID, direction: PaneDirection? = nil) throws {
        guard let group = paneLayout.group(pane) else { return }
        var layout = paneLayout
        if let existing = panes.owner(of: document) {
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

    func showContent(_ session: DocumentSession, at id: UUID, layout: PaneLayout) throws {
        assert(layout.activeTab?.id == id && panes.contents[id] == nil && panes.session(for: session.id) == nil)
        editor?.finishComposition()
        editor?.endTypingGroup()
        let content = try PaneContent(session)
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
        if paneLayout.tabs.count == 1 {
            window?.performClose(nil)
            return
        }
        editor?.finishComposition()
        try saveSession(content.session)
        var next = paneLayout
        guard next.closeTab(id) else { return }
        closedPanes.append(ClosedPanes(layout: paneLayout, tab: id, location: PaneLocation(content)))
        if closedPanes.count > 12 { closedPanes.removeFirst() }
        let removedActive = paneLayout.activeTab?.id == id
        if removedActive {
            clearFindHighlight()
            window?.makeFirstResponder(nil)
        }
        panes.release(id)
        applyLayout(next, replacing: removedActive)
    }
}

struct PaneSplit {
    let pane: UUID
    let direction: PaneDirection
}

extension WorkspaceWindow {
    private struct DocumentChoice {
        let document: String?
        let split: PaneSplit?
    }

    private func chooseTabDocument(split: PaneSplit? = nil) {
        let bar = split.flatMap { paneView.tiles[$0.pane]?.tabBar } ?? paneView.tabBar
        let menu = NSMenu.r6Menu()
        func add(_ title: String, _ id: String?, symbol: String) {
            let item = menu.addItem(withTitle: title, action: #selector(pickTabDocument(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = DocumentChoice(document: id, split: split)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        for entry in entries where entry.kind == .document {
            if let split, let existing = panes.owner(of: entry.id) {
                if let group = paneLayout.group(split.pane), group.tabs.count == 1, group.active == existing.tab {
                    continue
                }
                add(path(entry) + "  ·  탭 이동", entry.id, symbol: "arrow.right")
            } else {
                add(path(entry), entry.id, symbol: "doc.text")
            }
        }
        if canAddToSelection {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            add("새 문서…", nil, symbol: "plus")
        }
        guard !menu.items.isEmpty else { return }
        let anchor = bar.menuAnchor(for: split?.direction)
        menu.popUp(positioning: nil, at: CGPoint(x: anchor.minX, y: anchor.maxY), in: bar)
    }

    @objc private func pickTabDocument(_ item: NSMenuItem) {
        guard let choice = item.representedObject as? DocumentChoice,
              !importing, window?.attachedSheet == nil, !panes.switching else { return }
        do {
            if let document = choice.document {
                if let split = choice.split {
                    try openInPane(document, at: split.pane, direction: split.direction)
                } else {
                    try openPaneTab(document)
                }
            } else if canAddToSelection {
                editEntryName(.document(sidebar.selection), split: choice.split)
            }
        } catch { showError(error) }
    }
}
