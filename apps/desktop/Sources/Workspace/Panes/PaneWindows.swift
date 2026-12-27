import AppKit

extension WorkspaceWindow {
    // Only the primary retains the other controllers. The session points back weakly.
    var paneWindows: [WorkspaceWindow] {
        guard let primary = panes.primary else { return [self] }
        return [primary] + primary.detachedWindows
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let editor else { return }
        current?.activate(editor)
        syncUI.comments.showDocument(currentID)
    }

    func windowDidResignKey(_ notification: Notification) {
        guard paneWindows.count > 1 else { return }
        editor?.finishComposition()
        editor?.endTypingGroup()
    }

    private var canMoveTab: Bool {
        !importing && !panes.switching && window?.attachedSheet == nil &&
            window?.isExcludedFromWindowsMenu == false && paneWindows.contains { $0 === self }
    }

    func canTransferTab(to target: WorkspaceWindow) -> Bool {
        self !== target && panes === target.panes && store === target.store &&
            target.paneLayout.tabs.count < PaneLayout.tabLimit && canMoveTab && target.canMoveTab
    }

    @discardableResult
    func detachTab(_ id: UUID, at point: CGPoint) -> WorkspaceWindow? {
        guard canMoveTab, let primary = panes.primary, let window,
              point.x.isFinite, point.y.isFinite, paneLayout.tabs.contains(where: { $0.id == id }) else { return nil }
        if paneLayout.tabs.count == 1 {
            if !window.styleMask.contains(.fullScreen) { positionTabWindow(at: point) }
            return self
        }

        let target = WorkspaceWindow(store: store, sharing: self)
        primary.detachedWindows.append(target)
        target.syncUI.start(in: target)
        do {
            if let app = finding.application {
                guard let library = app.current else { throw CancellationError() }
                app.connectExplorer(target, library: library)
                try app.authorize(target, library: library)
                app.registerWindow(target)
            }
        } catch {
            target.close()
            if !(error is CancellationError) { showError(error) }
            return nil
        }

        target.sidebarItem?.isCollapsed = sidebarItem?.isCollapsed == true
        target.window?.setFrame(window.frame, display: false)
        target.window?.contentView?.layoutSubtreeIfNeeded()
        target.refreshPaneChrome()
        guard transferTab(id, to: target, at: 0) else {
            target.close()
            return nil
        }
        target.positionTabWindow(at: point, revealing: paneView)
        target.window?.makeKeyAndOrderFront(nil)
        return target
    }

    // Validate both layouts before touching the responder chain or moving a scroll view.
    @discardableResult
    func transferTab(_ id: UUID, to target: WorkspaceWindow, at index: Int) -> Bool {
        guard canTransferTab(to: target) else { return false }
        var source = paneLayout
        var destination = target.paneLayout
        let creatingWindow = destination.tabs.isEmpty
        guard destination.restoreTab(id, from: source, at: index), source.closeTab(id),
              let tab = destination.activeTab,
              tab.panes.allSatisfy({ panes.contents[$0] != nil }) else { return false }

        let moving = Set(tab.panes.compactMap { panes.contents[$0]?.session.id })
        let staying = source.panes.compactMap { panes.contents[$0]?.session.id }
        let documents = source.tabs.isEmpty ? nil : moving.subtracting(staying)
        guard commentUI.transferDrafts(to: target.commentUI, documents: documents) else {
            window?.subtitle = "두 창에 같은 댓글의 초안이 있습니다. 한쪽 초안을 정리한 뒤 다시 옮겨 주세요."
            return false
        }
        finding.opening = nil
        target.finding.opening = nil
        if paneLayout.activeTab?.id == id {
            previewFindHit(nil)
            editor?.finishComposition()
            if paneLayout.previewTabID != id { destination.keepTab(id) }
            editor?.endTypingGroup()
            window?.makeFirstResponder(nil)
        }
        if source.tabs.isEmpty {
            paneLayout = source
            paneView.render(in: self)
            detail.presence.didShowDocument()
        } else {
            applyLayout(source)
            updateStatus()
        }
        for pane in tab.panes {
            if let content = panes.contents[pane] { target.attach(content, at: pane) }
        }
        target.applyLayout(destination)
        assert(Set(paneWindows.flatMap { $0.paneLayout.panes }) == Set(panes.contents.keys))
        if source.tabs.isEmpty { close() }
        if !creatingWindow { target.window?.makeKeyAndOrderFront(nil) }
        return true
    }

    private func positionTabWindow(at point: CGPoint, revealing source: WorkspacePaneView? = nil) {
        guard let window, let id = paneLayout.activeTab?.id, let header = paneView.tabs[id],
              let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? window.screen else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        let bar = header.convert(header.bounds, to: nil)
        let area = screen.visibleFrame
        var frame = window.frame
        frame.size.width = min(frame.width, area.width)
        frame.size.height = min(frame.height, area.height)
        let top = window.frame.height - bar.midY
        frame.origin.x = max(area.minX, min(point.x - bar.midX, area.maxX - frame.width))
        frame.origin.y = max(area.minY, min(point.y + top, area.maxY) - frame.height)
        if let source, let original = source.window {
            let strip = source.tabBar
            let tabBar = original.convertToScreen(strip.convert(strip.dropBounds, to: nil))
            let available = tabBar.minY - area.minY
            // Leave a drop target visible even when the original fills the screen.
            if frame.contains(tabBar.insetBy(dx: 48, dy: 0)), available >= window.minSize.height {
                frame.size.height = min(frame.height, available)
                frame.origin.y = tabBar.minY - frame.height
            }
        }
        window.setFrame(frame, display: true)
    }

    /// Leaving a shared store releases only the views that did not move to another window.
    func leavePaneWindows() -> Bool {
        guard let primary = panes.primary, paneWindows.contains(where: { $0 === self }),
              let remaining = paneWindows.first(where: { $0 !== self }) else {
            return false
        }
        if primary === self {
            detachedWindows.removeAll { $0 === remaining }
            remaining.detachedWindows = detachedWindows
            detachedWindows.removeAll()
            panes.primary = remaining
            syncUI.handoff(to: remaining.syncUI)
        } else {
            primary.detachedWindows.removeAll { $0 === self }
            syncUI.stop()
        }
        for id in paneLayout.panes { panes.release(id) }
        paneLayout = PaneLayout()
        paneView.render(in: self)
        return true
    }
}
