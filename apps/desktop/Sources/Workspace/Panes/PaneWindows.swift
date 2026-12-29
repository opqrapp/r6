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
        commandPalette?.cancel()
        commandChord.cancel()
        editor?.cancelImagePaste("창이 바뀌어 이미지 붙여넣기를 취소했습니다.")
        guard paneWindows.count > 1 else { return }
        editor?.finishComposition()
        editor?.endTypingGroup()
    }

    var canMoveTab: Bool {
        !importing && !panes.switching && window?.attachedSheet == nil &&
            window?.isExcludedFromWindowsMenu == false && paneWindows.contains { $0 === self }
    }

    // The primary is also the workspace's landing window, even when its last tab is torn off.
    var movesWindowOnTabDrag: Bool { panes.primary !== self && paneLayout.tabs.count == 1 }

    func canTransferTab(to target: WorkspaceWindow) -> Bool {
        self !== target && panes === target.panes &&
            target.paneLayout.tabs.count < PaneLayout.tabLimit && canMoveTab && target.canMoveTab
    }

    @discardableResult
    func detachTab(_ id: UUID, at point: CGPoint) -> WorkspaceWindow? {
        guard canMoveTab, let primary = panes.primary, let window,
              point.x.isFinite, point.y.isFinite, paneLayout.tabs.contains(where: { $0.id == id }) else { return nil }
        if movesWindowOnTabDrag {
            if !window.styleMask.contains(.fullScreen) { positionTabWindow(at: point) }
            return self
        }

        let target = WorkspaceWindow(store: store, sharing: self)
        primary.detachedWindows.append(target)
        target.syncUI.start(in: target)
        #if !R6_RELEASE
        if store.findExampleTitles != nil {
            (NSApp.delegate as? WorkspaceApplication)?.registerFindExample(target)
        }
        #endif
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

        target.window?.setFrame(window.frame, display: false)
        target.window?.contentView?.layoutSubtreeIfNeeded()
        target.refreshPaneChrome()
        guard transferTab(id, to: target, at: 0, creatingWindow: true) else {
            target.close()
            return nil
        }
        target.positionTabWindow(at: point, revealing: paneView.tabBar)
        target.window?.makeKeyAndOrderFront(nil)
        return target
    }

    // Validate both layouts before touching the responder chain or moving a scroll view.
    @discardableResult
    func transferTab(_ id: UUID, to target: WorkspaceWindow, at index: Int, in pane: UUID? = nil,
                     direction: PaneDirection? = nil, creatingWindow: Bool = false) -> Bool {
        guard canTransferTab(to: target) else { return false }
        var source = paneLayout
        var destination = target.paneLayout
        assert(!creatingWindow || destination.tabs.isEmpty)
        guard let content = panes.contents[id], source.closeTab(id) else { return false }
        if let direction {
            guard let pane, destination.split(pane, adding: id, toward: direction,
                                              in: target.paneView.paneBounds) else { return false }
        } else {
            guard destination.newTab(id, in: pane, at: index) else { return false }
        }

        let closingSource = source.tabs.isEmpty && !creatingWindow
        // A draft stays with this window while another tab still shows the document.
        let stays = source.tabIDs.contains { panes.contents[$0]?.session === content.session }
        guard stays || commentUI.transferDrafts(to: target.commentUI, moving: closingSource ? nil : content) else {
            window?.subtitle = "두 창에 같은 댓글의 초안이 있습니다. 한쪽 초안을 정리한 뒤 다시 옮겨 주세요."
            return false
        }
        finding.opening = nil
        target.finding.opening = nil
        if paneLayout.activeTab?.id == id {
            leaveFindPreview()
            editor?.finishComposition()
            editor?.endTypingGroup()
            window?.makeFirstResponder(nil)
        }
        content.space.join(target)
        if source.tabs.isEmpty {
            paneLayout = source
            paneView.render(in: self)
            if closingSource { detail.presence.didShowDocument() }
            else { showEmpty("탭을 이 창의 탭 줄로 끌어오거나 탐색기에서 문서를 여세요.") }
        } else {
            applyLayout(source)
        }
        target.attach(content, at: id)
        target.applyLayout(destination)
        assert(Set(paneWindows.flatMap { $0.paneLayout.tabIDs }) == Set(panes.contents.keys))
        if closingSource { close() }
        if !creatingWindow { target.window?.makeKeyAndOrderFront(nil) }
        return true
    }

    private func positionTabWindow(at point: CGPoint, revealing strip: WorkspaceTabBar? = nil) {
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
        if let strip, let original = strip.window {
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
        } else {
            primary.detachedWindows.removeAll { $0 === self }
        }
        for id in paneLayout.tabIDs { panes.release(id) }
        paneLayout = PaneLayout()
        paneView.render(in: self)
        return true
    }
}
