import AppKit

/// Only the preview follows the pointer. Recheck the front window at mouse-up before moving a tab.
@MainActor
final class PaneTabDrag {
    private enum Target {
        case bar(WorkspaceWindow, index: Int, line: CGRect)
        case detach(CGPoint)
    }

    private weak var preview: PanePreview?
    private var windowPreview: PaneTabDragPreview?

    func clear() {
        preview?.drop = nil
        preview = nil
        windowPreview?.hide()
    }

    func update(_ header: PaneHeader, at location: CGPoint) {
        guard let source = header.host?.owner else { clear(); return }
        switch target(header, from: source, at: location) {
        case .bar(let owner, let index, let line):
            let bar = owner.paneView.tabBar
            if preview !== bar.preview {
                clear()
                preview = bar.preview
            }
            bar.preview.frame = bar.bounds
            bar.preview.drop = PaneDrop(action: .reorder(header.id, index), frames: [line], title: "")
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
        case .bar(let owner, let index, _):
            if owner === source { source.performPaneAction(.reorder(header.id, index)) }
            else { source.transferTab(header.id, to: owner, at: index) }
        case .detach(let point):
            source.detachTab(header.id, at: point)
        case nil:
            break
        }
    }

    private func target(_ header: PaneHeader, from source: WorkspaceWindow, at location: CGPoint) -> Target? {
        guard let window = header.window, window === source.window,
              let from = source.paneLayout.tabs.firstIndex(where: { $0.id == header.id }) else { return nil }
        let screen = window.convertPoint(toScreen: location)
        let outside = !window.frame.contains(screen)
        let front = outside ? NSApp.orderedWindows.first {
            $0.isVisible && !$0.isMiniaturized && !$0.ignoresMouseEvents && $0.isOnActiveSpace && $0.frame.contains(screen)
        } : window
        guard let front, let owner = front.windowController as? WorkspaceWindow,
              let point = owner.paneView.tabBar.dropPoint(front.convertPoint(fromScreen: screen)) else {
            // Allow vertical drift while reordering. A maximized window has no reachable outside edge.
            let bar = source.paneView.tabBar
            guard outside || bar.convert(location, from: nil).y > bar.bounds.maxY + 12,
                  source.canMoveTab,
                  !source.movesWindowOnTabDrag || !window.styleMask.contains(.fullScreen) else { return nil }
            return .detach(screen)
        }
        guard owner === source || source.canTransferTab(to: owner) else { return nil }
        let host = owner.paneView
        let tabs = owner.paneLayout.tabs
        var index = tabs.endIndex
        var x = host.tabBar.newTabAnchor.minX
        if let tab = host.tabs.values.first(where: { !$0.isHidden && $0.frame.contains(point) }),
           let i = tabs.firstIndex(where: { $0.id == tab.id }) {
            let after = point.x > tab.frame.midX
            index = after ? tabs.index(after: i) : i
            x = after ? tab.frame.maxX : tab.frame.minX
        }
        if owner === source {
            if index > from { index = tabs.index(before: index) }
            guard index != from else { return nil }
        }
        let strip = host.tabBar.dropBounds
        let line = CGRect(x: max(strip.minX, x - 2), y: strip.minY + 1,
                          width: 4, height: max(0, strip.height - 2))
        return .bar(owner, index: index, line: line)
    }
}

extension WorkspaceTabBar {
    func dropPoint(_ location: CGPoint) -> CGPoint? {
        let point = convert(location, from: nil)
        guard !isHiddenOrHasHiddenAncestor, visibleRect.contains(point), dropBounds.contains(point) else { return nil }
        // Include the narrow margin above each rounded tab in its drop target.
        return CGPoint(x: point.x, y: dropBounds.midY)
    }
}
