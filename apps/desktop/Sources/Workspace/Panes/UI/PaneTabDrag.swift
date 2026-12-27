import AppKit

/// Only the preview follows the pointer. Recheck the front window at mouse-up before moving a tab.
@MainActor
final class PaneTabDrag {
    private enum Target {
        case bar(WorkspaceWindow, index: Int, line: CGRect)
        case outside(CGPoint)
    }

    private weak var preview: PanePreview?
    private var badge: NSPanel?

    func clear() {
        preview?.drop = nil
        preview = nil
        badge?.orderOut(nil)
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
        case .outside(let point):
            preview?.drop = nil
            preview = nil
            showBadge(source.paneLayout.tabs.count == 1 ? "창 이동" : "새 창으로 분리", at: point)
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
        case .outside(let point):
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
            return outside ? .outside(screen) : nil
        }
        guard owner === source || source.canTransferTab(to: owner) else { return nil }
        let host = owner.paneView
        let tabs = owner.paneLayout.tabs
        var index = tabs.endIndex
        var x = host.newTabAnchor?.frame.minX ?? point.x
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

    private func showBadge(_ text: String, at point: CGPoint) {
        if badge == nil {
            let label = NSTextField(labelWithString: text)
            label.font = .systemFont(ofSize: 12, weight: .medium)
            label.textColor = .white
            label.sizeToFit()
            label.setFrameOrigin(CGPoint(x: 10, y: 6))
            let panel = NSPanel(contentRect: label.frame.insetBy(dx: -10, dy: -6),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.ignoresMouseEvents = true
            panel.level = .floating
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.contentView?.wantsLayer = true
            panel.contentView?.layer?.cornerRadius = 6
            panel.contentView?.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            panel.contentView?.addSubview(label)
            badge = panel
        }
        guard let badge else { return }
        var topLeft = CGPoint(x: point.x + 16, y: point.y - 12)
        if let area = NSScreen.screens.first(where: { $0.frame.contains(point) })?.visibleFrame {
            if topLeft.x + badge.frame.width > area.maxX { topLeft.x = point.x - badge.frame.width - 16 }
            topLeft.y = max(area.minY + badge.frame.height, min(topLeft.y, area.maxY))
        }
        badge.setFrameTopLeftPoint(topLeft)
        if !badge.isVisible { badge.orderFront(nil) }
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
