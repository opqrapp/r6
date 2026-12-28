import AppKit

struct PaneDrop {
    let action: PaneAction
    let frames: [CGRect]
    let title: String

    static func direction(at p: CGPoint, in rect: CGRect) -> PaneDirection? {
        guard !rect.isEmpty, rect.contains(p) else { return nil }
        let x = (p.x - rect.midX) / rect.width
        let y = (p.y - rect.midY) / rect.height
        guard max(abs(x), abs(y)) > 0.25 else { return nil }
        if abs(x) > abs(y) { return x < 0 ? .left : .right }
        return y < 0 ? .up : .down
    }
}

final class PanePreview: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    var drop: PaneDrop? {
        didSet {
            guard oldValue?.frames != drop?.frames || oldValue?.title != drop?.title else { return }
            isHidden = drop == nil
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let drop else { return }
        for rect in drop.frames {
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
            NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
            path.fill()
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = 2
            path.stroke()
        }
        guard let target = drop.frames.first, !drop.title.isEmpty else { return }
        let label = NSAttributedString(string: drop.title, attributes: [.foregroundColor: NSColor.white,
                                                                        .font: NSFont.r6Font(ofSize: 12, weight: .medium)])
        let size = label.size()
        let x = min(max(target.midX - size.width / 2, 10), bounds.width - size.width - 10)
        let y = max(8, target.midY - size.height / 2)
        let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: frame.insetBy(dx: -8, dy: -4), xRadius: 6, yRadius: 6).fill()
        label.draw(in: frame)
    }
}

extension WorkspacePaneView {
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        preview.frame = bounds
        preview.drop = proposedDrop(sender)
        return preview.drop == nil ? [] : .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { preview.drop = nil }
    override func draggingEnded(_ sender: NSDraggingInfo) { preview.drop = nil }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        preview.drop = nil
        guard let owner, let drop = proposedDrop(sender) else { return false }
        owner.performPaneAction(drop.action)
        return true
    }

    private func proposedDrop(_ info: NSDraggingInfo) -> PaneDrop? {
        guard let owner, info.draggingSourceOperationMask.contains(.move) else { return nil }
        let sidebar = owner.sidebar
        guard info.draggingSource as? NSOutlineView === sidebar.tree, sidebar.activeSpaceVisible,
              let key = info.draggingPasteboard.propertyList(forType: WorkspaceSidebar.dragType) as? [String],
              key.count == 2, key[0] == (sidebar.activeSpaceID ?? ""),
              sidebar.active.items[key[1]]?.entry.kind == .document else { return nil }
        return tileDrop(at: convert(info.draggingLocation, from: nil), document: key[1])
    }

    func headerDrop(_ header: PaneHeader, at location: CGPoint) -> PaneDrop? {
        guard !header.isTab, header.host === self else { return nil }
        return tileDrop(at: convert(location, from: nil), pane: header.id)
    }

    func previewHeaderDrop(_ header: PaneHeader, at location: CGPoint) {
        preview.frame = bounds
        preview.drop = headerDrop(header, at: location)
    }

    func tileDrop(at point: CGPoint, pane: UUID? = nil, document: String? = nil, tab: UUID? = nil) -> PaneDrop? {
        guard let owner else { return nil }
        // A strip in the window title bar is outside its tile, but still belongs to that pane.
        let target: PaneTile?
        if bounds.contains(point) {
            target = tiles.values.first { $0.frame.contains(point) && !$0.isHidden }
        } else {
            guard let id = dropBar(at: convert(point, to: nil))?.0.pane else { return nil }
            target = tiles[id]
        }
        guard let tile = target, !tile.isHidden, tile.header.id != pane else { return nil }
        let id = tile.header.id
        let rect = tile.frame
        var layout = owner.paneLayout
        let strip = tile.convert(tile.tabBar.bounds, from: tile.tabBar)
        let local = tile.convert(point, from: self)
        let edge = strip.contains(local) ? nil : PaneDrop.direction(at: point, in: rect)
        if let pane {
            guard let old = tiles[pane] else { return nil }
            guard let edge else {
                return PaneDrop(action: .move(pane, id, nil), frames: [rect, old.frame], title: "위치 교환")
            }
            guard layout.move(pane, beside: id, toward: edge, in: paneBounds),
                  let next = layout.geometry(in: paneBounds).frames[pane] else { return nil }
            return PaneDrop(action: .move(pane, id, edge), frames: [next], title: "여기로 이동")
        }
        let open = document.flatMap { owner.space.owner(of: $0, preferring: owner) }
        let existing = tab ?? (open?.window === owner ? open?.tab : nil)
        let action: PaneAction
        if let tab {
            guard let source = layout.group(for: tab), source.id != id || edge != nil else { return nil }
            if let edge { action = .splitTab(tab, id, edge) }
            else { action = .moveTab(tab, id, nil) }
        } else if let document {
            action = .document(document, id, edge)
        } else { return nil }
        guard let edge else {
            if let existing {
                if layout.group(for: existing)?.id == id {
                    return PaneDrop(action: action, frames: [rect], title: "탭 선택")
                }
                guard layout.moveTab(existing, to: id) else { return nil }
            } else if !layout.newTab(UUID(), in: id) { return nil }
            return PaneDrop(action: action, frames: [rect], title: open != nil || tab != nil ? "탭 이동" : "여기서 열기")
        }
        if let existing {
            guard layout.splitTab(existing, beside: id, toward: edge, in: paneBounds) else { return nil }
        } else if !layout.split(id, adding: UUID(), toward: edge, in: paneBounds) { return nil }
        guard let destination = layout.activePane,
              let next = layout.geometry(in: paneBounds).frames[destination] else { return nil }
        return PaneDrop(action: action, frames: [next], title: "나란히 열기")
    }
}

extension WorkspaceTabBar {
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        owner?.paneView.draggingUpdated(sender) ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { owner?.paneView.draggingExited(sender) }
    override func draggingEnded(_ sender: NSDraggingInfo) { owner?.paneView.draggingEnded(sender) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        owner?.paneView.performDragOperation(sender) ?? false
    }
}

// AppKit chooses the innermost registered destination. A text view covers the entire
// viewport, including empty paragraphs, and would otherwise refuse these local drags.
extension OutlineEditor {
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + [WorkspaceSidebar.dragType]
    }

    private func paneDestination(_ info: NSDraggingInfo?) -> WorkspacePaneView? {
        guard let info, let owner = window?.windowController as? WorkspaceWindow,
              info.draggingSource as? NSOutlineView === owner.sidebar.tree
        else { return nil }
        return owner.paneView
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        paneDestination(sender)?.draggingEntered(sender) ?? super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        paneDestination(sender)?.draggingUpdated(sender) ?? super.draggingUpdated(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if let host = paneDestination(sender) { host.draggingExited(sender) }
        else { super.draggingExited(sender) }
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let host = paneDestination(sender) { return !host.draggingUpdated(sender).isEmpty }
        return super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        paneDestination(sender)?.performDragOperation(sender) ?? super.performDragOperation(sender)
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if paneDestination(sender) == nil { super.concludeDragOperation(sender) }
    }
}
