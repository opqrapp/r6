import AppKit

/// Only the preview follows the pointer. Recheck the front window at mouse-up before moving a tab.
@MainActor
final class PaneTabDrag {
    private enum Target {
        case bar(WorkspaceWindow, WorkspaceTabBar, index: Int, line: CGRect)
        case tile(PaneDrop)
        case detach(CGPoint)
    }

    private weak var preview: PanePreview?
    private var windowPreview: PaneTabDragPreview?

    func clear() {
        preview?.drop = nil
        preview = nil
        windowPreview?.hide()
    }

    private func show(_ drop: PaneDrop, in view: PanePreview) {
        if preview !== view {
            clear()
            preview = view
        }
        view.frame = view.superview?.bounds ?? .zero
        view.drop = drop
    }

    func update(_ header: PaneHeader, at location: CGPoint) {
        guard let source = header.host?.owner else { clear(); return }
        switch target(header, from: source, at: location) {
        case .bar(_, let bar, let index, let line):
            show(PaneDrop(action: .reorder(header.id, index), frames: [line], title: ""), in: bar.preview)
        case .tile(let drop):
            show(drop, in: source.paneView.preview)
        case .detach(let point):
            preview?.drop = nil
            preview = nil
            if windowPreview == nil { windowPreview = PaneTabDragPreview(header: header, source: source) }
            windowPreview?.show(at: point)
        case nil:
            clear()
        }
    }

    func finish(_ header: PaneHeader, at location: CGPoint) {
        guard let source = header.host?.owner else { return }
        switch target(header, from: source, at: location) {
        case .bar(let owner, let bar, let index, _):
            if owner !== source { source.transferTab(header.id, to: owner, at: index, in: bar.pane) }
            else if let pane = bar.pane { source.performPaneAction(.moveTab(header.id, pane, index)) }
        case .tile(let drop):
            source.performPaneAction(drop.action)
        case .detach(let point):
            source.detachTab(header.id, at: point)
        case nil:
            break
        }
    }

    private func target(_ header: PaneHeader, from source: WorkspaceWindow, at location: CGPoint) -> Target? {
        guard let window = header.window, window === source.window, source.canMoveTab,
              let group = source.paneLayout.group(for: header.id),
              let from = group.tabs.firstIndex(where: { $0.id == header.id }) else { return nil }
        let screen = window.convertPoint(toScreen: location)
        let outside = !window.frame.contains(screen)
        let front = outside ? NSApp.orderedWindows.first {
            $0.isVisible && !$0.isMiniaturized && !$0.ignoresMouseEvents && $0.isOnActiveSpace && $0.frame.contains(screen)
        } : window
        if let front, let owner = front.windowController as? WorkspaceWindow,
           let (bar, point) = owner.paneView.dropBar(at: front.convertPoint(fromScreen: screen)) {
            guard owner === source || source.canTransferTab(to: owner) else { return nil }
            let same = owner === source && bar.pane == group.id
            let tabs = bar.pane.flatMap { owner.paneLayout.group($0)?.tabs } ?? []
            var index = tabs.endIndex
            var x = bar.newTabAnchor.minX
            // The margins border the visible tabs, even when other tabs are hidden on either side.
            for (i, tab) in tabs.enumerated() {
                guard let item = bar.tabs[tab.id], !item.isHidden else { continue }
                if point.x <= item.frame.midX {
                    index = i
                    x = item.frame.minX
                    break
                }
                index = tabs.index(after: i)
                x = item.frame.maxX
            }
            if same {
                if index > from { index = tabs.index(before: index) }
                guard index != from else { return nil }
            }
            let strip = bar.dropBounds
            let line = CGRect(x: max(strip.minX, x - 2), y: strip.minY + 1,
                              width: 4, height: max(0, strip.height - 2))
            return .bar(owner, bar, index: index, line: line)
        }
        if !outside {
            let host = source.paneView
            let point = host.convert(location, from: nil)
            guard let tile = host.tiles[group.id] else { return nil }
            if tile.frame.contains(point) {
                // Allow a little vertical drift when reordering tabs.
                guard tile.tabBar.convert(location, from: nil).y > tile.tabBar.bounds.maxY + 12 else { return nil }
            }
            if let drop = host.tileDrop(at: point, tab: header.id) { return .tile(drop) }
            return nil
        }
        guard !source.movesWindowOnTabDrag || !window.styleMask.contains(.fullScreen) else { return nil }
        return .detach(screen)
    }
}

extension WorkspacePaneView {
    fileprivate func dropBar(at location: CGPoint) -> (WorkspaceTabBar, CGPoint)? {
        let bars = tiles.isEmpty ? [toolbar.emptyBar] : tiles.values.map(\.tabBar)
        for bar in bars where !bar.isHiddenOrHasHiddenAncestor {
            let point = bar.convert(location, from: nil)
            guard bar.visibleRect.contains(point), bar.dropBounds.contains(point) else { continue }
            return (bar, point)
        }
        return nil
    }
}
