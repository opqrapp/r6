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
    override var tag: Int { Int.max }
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
                                                                        .font: NSFont.systemFont(ofSize: 12, weight: .medium)])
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
        let point = convert(info.draggingLocation, from: nil)
        guard bounds.contains(point) else { return nil }
        let sidebar = owner.sidebar
        guard info.draggingSource as? NSOutlineView === sidebar.tree, sidebar.activeSpaceVisible,
              let key = info.draggingPasteboard.propertyList(forType: WorkspaceSidebar.dragType) as? [String],
              key.count == 2, key[0] == (sidebar.activeSpaceID ?? ""),
              sidebar.active.items[key[1]]?.entry.kind == .document else { return nil }
        return tileDrop(at: point, document: key[1])
    }

    func headerDrop(_ header: PaneHeader, at location: CGPoint) -> PaneDrop? {
        guard let owner, header.host === self else { return nil }
        let point = convert(location, from: nil)
        guard bounds.contains(point) else { return nil }
        if point.y < paneBounds.minY { return tabDrop(header, point, owner.paneLayout) }
        guard !header.isTab else { return nil }
        return tileDrop(at: point, pane: header.id)
    }

    private func tabDrop(_ source: PaneHeader, _ point: CGPoint, _ current: PaneLayout) -> PaneDrop? {
        var layout = current
        let target = tabs.values.first { !$0.isHidden && $0.frame.contains(point) }
        if source.isTab {
            guard let from = layout.tabs.firstIndex(where: { $0.id == source.id }) else { return nil }
            var index = layout.tabs.count
            var x = newTabAnchor?.frame.minX ?? point.x
            if let target, let i = layout.tabs.firstIndex(where: { $0.id == target.id }) {
                let after = point.x > target.frame.midX
                index = after ? i + 1 : i
                x = after ? target.frame.maxX : target.frame.minX
            }
            if index > from { index -= 1 }
            guard index != from else { return nil }
            let line = CGRect(x: max(0, x - 2), y: 1, width: 4, height: 30)
            return PaneDrop(action: .reorder(source.id, index), frames: [line], title: "")
        }
        if let target {
            guard layout.send(source.id, to: target.id, in: paneBounds),
                  let tab = layout.tabs.first(where: { $0.id == target.id }),
                  let slot = tab.tree.slot(of: source.id) else { return nil }
            return PaneDrop(action: .send(source.id, target.id), frames: [target.frame],
                            title: slot.cut.vertical ? "오른쪽에 놓기" : "아래에 놓기")
        }
        guard layout.detach(source.id), let anchor = newTabAnchor else { return nil }
        return PaneDrop(action: .send(source.id, nil), frames: [anchor.frame], title: "새 탭으로 이동")
    }

    func tileDrop(at point: CGPoint, pane: UUID? = nil, document: String? = nil) -> PaneDrop? {
        guard var layout = owner?.paneLayout, let tab = layout.activeTab,
              let id = tab.panes.reversed().first(where: { tiles[$0]?.isHidden == false && tiles[$0]?.frame.contains(point) == true }),
              id != pane, let rect = tiles[id]?.frame else { return nil }
        let edge = PaneDrop.direction(at: point, in: rect)
        if let pane {
            guard tab.panes.contains(pane), let old = tiles[pane] else { return nil }
            guard let edge else {
                return PaneDrop(action: .move(pane, id, nil), frames: [rect, old.frame], title: "위치 교환")
            }
            guard layout.move(pane, beside: id, toward: edge, in: paneBounds),
                  let next = layout.geometry(in: paneBounds).frames[pane] else { return nil }
            return PaneDrop(action: .move(pane, id, edge), frames: [next], title: "여기로 이동")
        }
        guard let document else { return nil }
        let action = PaneAction.document(document, id, edge)
        guard let edge else { return PaneDrop(action: action, frames: [rect], title: "여기서 열기") }
        let newID = UUID()
        guard layout.split(id, adding: newID, toward: edge, in: paneBounds),
              let next = layout.geometry(in: paneBounds).frames[newID] else { return nil }
        return PaneDrop(action: action, frames: [next], title: "나란히 열기")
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
