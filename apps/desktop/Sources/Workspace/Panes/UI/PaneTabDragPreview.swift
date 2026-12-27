import AppKit

/// One non-interactive thumbnail per gesture. Never select a background tab to render it.
@MainActor
final class PaneTabDragPreview {
    private let panel: NSPanel

    init(header: PaneHeader, source: WorkspaceWindow) {
        assert(header.isTab && header.host === source.paneView)
        let bounds = source.paneView.paneBounds
        let width: CGFloat = 272
        let height = min(192, max(120, width * bounds.height / max(1, bounds.width)))
        let frame = CGRect(x: 0, y: 0, width: width, height: height + 32)
        panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.animationBehavior = .none
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.transient, .fullScreenAuxiliary]
        let view = NSView(frame: frame)
        view.wantsLayer = true
        view.layer?.cornerRadius = 12
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        panel.contentView = view

        let hint = NSTextField(labelWithString: source.movesWindowOnTabDrag ? "창 이동" : "새 창으로 분리")
        hint.font = .r6Font(ofSize: 12, weight: .semibold)
        hint.alignment = .center
        hint.frame = CGRect(x: 0, y: height + 7, width: width, height: 18)
        view.addSubview(hint)

        guard !bounds.isEmpty, let tab = source.paneLayout.tabs.first(where: { $0.id == header.id }) else { return }
        let scaleX = (width - 8) / bounds.width
        let scaleY = (height - 4) / bounds.height
        for (id, rect) in tab.geometry(in: bounds).frames {
            guard let editor = source.panes.contents[id]?.editor else { continue }
            let tile = CGRect(x: 4 + (rect.minX - bounds.minX) * scaleX,
                              y: 4 + (bounds.maxY - rect.maxY) * scaleY,
                              width: rect.width * scaleX, height: rect.height * scaleY)
            let preview = NSView(frame: tile.insetBy(dx: 1, dy: 1))
            preview.wantsLayer = true
            preview.layer?.cornerRadius = 7
            preview.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
            let border = id == tab.active ? NSColor.controlAccentColor : NSColor.separatorColor
            preview.layer?.borderColor = border.cgColor
            preview.layer?.borderWidth = id == tab.active ? 1.5 : 1
            view.addSubview(preview)
            let area = preview.bounds.insetBy(dx: 9, dy: 7)
            guard area.width >= 20, area.height >= 15 else { continue }
            let (top, body) = area.divided(atDistance: 18, from: .maxYEdge)
            let title = NSTextField(labelWithString: source.paneTitle(id))
            title.font = .r6Font(ofSize: 11, weight: .semibold)
            title.lineBreakMode = .byTruncatingTail
            title.frame = top
            preview.addSubview(title)
            guard body.height >= 14 else { continue }
            let excerpt = NSTextField(wrappingLabelWithString: Self.excerpt(editor))
            excerpt.font = .r6Font(ofSize: 10)
            excerpt.textColor = .secondaryLabelColor
            excerpt.frame = body
            preview.addSubview(excerpt)
        }
    }

    // Read a bounded slice of the projected outline, including when its text view is hidden.
    private static func excerpt(_ editor: OutlineEditor) -> String {
        var start = editor.lines.startIndex
        if let layout = editor.textLayoutManager, let viewport = layout.textViewportLayoutController.viewportRange {
            let offset = layout.offset(from: layout.documentRange.location, to: viewport.location)
            start = editor.displayLine(at: offset)
        }
        return editor.lines[start...].prefix(10).map { line in
            let row = editor.outline.rows[line.row]
            let indent = String(repeating: "  ", count: min(6, row.depth))
            return indent + "• " + row.text.prefix(72)
        }.joined(separator: "\n")
    }

    func show(at point: CGPoint) {
        let size = panel.frame.size
        var top = CGPoint(x: point.x - size.width / 2, y: point.y + 15)
        if let area = NSScreen.screens.first(where: { $0.frame.contains(point) })?.visibleFrame {
            top.x = max(area.minX, min(top.x, area.maxX - size.width))
            top.y = min(area.maxY, max(top.y, area.minY + size.height))
        }
        panel.setFrameTopLeftPoint(top)
        guard !panel.isVisible else { return }
        panel.orderFront(nil)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = panel.contentView?.layer else { return }
        let reveal = CABasicAnimation(keyPath: "transform")
        let offset = CATransform3DMakeTranslation(0, (size.height - 32) / 2, 0)
        reveal.fromValue = CATransform3DScale(offset, 0.75, 32 / size.height, 1)
        reveal.duration = 0.13
        reveal.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(reveal, forKey: "expand")
    }

    func hide() {
        panel.orderOut(nil)
    }
}
