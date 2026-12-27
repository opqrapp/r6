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
            case .close(let id): try closePanes([id], tab: nil)
            case .closeTab(let id):
                if let tab = paneLayout.tabs.first(where: { $0.id == id }) {
                    try closePanes(tab.panes, tab: id)
                }
            case .reopen: try reopenPanes()
            case .split(let id, let direction):
                guard let content = panes.contents[id] else { return }
                try insertPane(content.session, beside: id, direction: direction, source: content.editor)
            case .document(let document, let id, let direction):
                try openInPane(document, at: id, direction: direction)
            case .back, .forward:
                let back: Bool
                if case .back = action { back = true } else { back = false }
                if let id = panes.step(back: back, in: paneLayout) { activatePane(id) }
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
            let tabs = layout.tabs
            guard let i = tabs.firstIndex(where: { $0.id == layout.activeTab?.id }) else { return }
            let next = (i + (forward ? 1 : tabs.count - 1)) % tabs.count
            changed = layout.selectTab(tabs[next].id)
        case .move(let id, let other, let direction):
            if let direction { changed = layout.move(id, beside: other, toward: direction, in: bounds) }
            else { changed = layout.swap(id, with: other) }
        case .send(let id, let tab):
            if let tab { changed = layout.send(id, to: tab, in: bounds) }
            else { changed = layout.detach(id) }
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

    func openInPane(_ document: String, at id: UUID, direction: PaneDirection? = nil) throws {
        guard let old = panes.contents[id] else { return }
        if old.session.id == document && direction == nil {
            activatePane(id)
            return
        }
        if direction == nil, old.session.editors.count == 1 { try saveSession(old.session) }
        let session = try self.document(document, in: store, entries: entries)
        if let direction {
            try insertPane(session, beside: id, direction: direction)
        } else {
            var layout = paneLayout
            layout.focus(id)
            try showContent(session, at: id, layout: layout)
        }
    }

    private func insertPane(_ session: DocumentSession, beside id: UUID, direction: PaneDirection,
                            source: OutlineEditor? = nil) throws {
        var layout = paneLayout
        let next = UUID()
        guard layout.split(id, adding: next, toward: direction, in: paneView.paneBounds) else {
            window?.subtitle = "패널을 나눌 공간이 부족합니다."
            return
        }
        try showContent(session, at: next, layout: layout, source: source)
    }

    func openPaneTab(_ documentID: String) throws {
        var layout = paneLayout
        let next = UUID()
        guard layout.newTab(next) else { NSSound.beep(); return }
        let session = try document(documentID, in: store, entries: entries)
        try showContent(session, at: next, layout: layout)
    }

    func showContent(_ session: DocumentSession, at id: UUID, layout: PaneLayout,
                     source: OutlineEditor? = nil) throws {
        let previous = panes.contents[id]
        let existing = panes.session(for: session.id)
        assert(existing == nil || existing === session)
        editor?.finishComposition()
        editor?.endTypingGroup()
        let content = try PaneContent(session, duplicating: source ?? existing?.editor)
        if previous != nil {
            clearFindHighlight()
            if previous?.editor === window?.firstResponder { window?.makeFirstResponder(nil) }
        }
        attach(content, at: id)
        applyLayout(layout, replacing: true)
    }

    /// Stage every replacement before removing an editor. Reloading after a transfer
    /// must invalidate stale undo targets in all views of the changed document.
    func replaceViews(with next: DocumentSession, replacing session: DocumentSession? = nil,
                      resetting target: UUID? = nil) throws {
        let old = session ?? panes.session(for: next.id)
        guard let old, old !== next else { return }
        var staged = [UUID: PaneContent]()
        // Explicit reload starts the selected view at the root. A remote refresh
        // keeps all surviving positions, even when the document is in a hidden tab.
        if let target { staged[target] = try PaneContent(next) }
        for (id, original) in panes.contents where original.session === old && id != target {
            let view = try PaneContent(next, duplicating: staged.isEmpty ? nil : next.editor)
            restorePosition(from: original.editor, in: view.editor)
            staged[id] = view
        }
        for owner in paneWindows {
            let local = owner.paneLayout.panes.filter { staged[$0] != nil }
            guard !local.isEmpty else { continue }
            let active = old === owner.current
            let focused = active && owner.window?.firstResponder === owner.editor
            if active { owner.clearFindHighlight() }
            if focused { owner.window?.makeFirstResponder(nil) }
            for id in local {
                if let view = staged[id] { owner.attach(view, at: id) }
            }
            if active { owner.applyLayout(owner.paneLayout, focusEditor: focused, replacing: true) }
            else { owner.paneView.render(in: owner) }
        }
    }

    private func closePanes(_ ids: [UUID], tab: UUID?) throws {
        guard let id = ids.first, panes.contents[id] != nil else { return }
        if ids.count == paneLayout.panes.count {
            window?.performClose(nil)
            return
        }
        var next = paneLayout
        if let tab { guard next.closeTab(tab) else { return } }
        else { guard next.close(id) else { return } }
        editor?.finishComposition()
        let closing = Set(ids)
        let remaining = Set(panes.contents.compactMap { closing.contains($0.key) ? nil : $0.value.session.id })
        for session in panes.sessions where !remaining.contains(session.id) { try saveSession(session) }

        let closed = ClosedPanes(layout: paneLayout, tab: tab, contents: panes.contents, ids: ids)
        closedPanes.append(closed)
        if closedPanes.count > 12 { closedPanes.removeFirst() }
        let removedActive = paneLayout.activePane != next.activePane
        if removedActive {
            finding.opening = nil
            clearFindHighlight()
            window?.makeFirstResponder(nil)
        }
        for id in ids { panes.release(id) }
        applyLayout(next, replacing: removedActive)
    }

    private func chooseTabDocument() {
        let bar = paneView.tabBar
        let menu = NSMenu.r6Menu()
        for entry in entries where entry.kind == .document {
            let item = menu.addItem(withTitle: path(entry), action: #selector(pickTabDocument(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.id
            item.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
        }
        if canAddToSelection {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            let item = menu.addItem(withTitle: "새 문서…", action: #selector(pickTabDocument(_:)), keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        }
        guard !menu.items.isEmpty else { return }
        menu.popUp(positioning: nil, at: CGPoint(x: bar.newTabAnchor.minX, y: bar.newTabAnchor.maxY), in: bar)
    }

    @objc private func pickTabDocument(_ item: NSMenuItem) {
        if let document = item.representedObject as? String {
            do { try openPaneTab(document) } catch { showError(error) }
        } else {
            newWorkspaceDocument(nil)
        }
    }
}
