import AppKit

@MainActor
struct RowLayout {
    struct Controls: Equatable {
        let parent: Bool
        let collapsed: Bool
        let focused: Bool
        let style: RowStyle
        let number: Int
    }

    let index: Int
    let id: UInt64
    let depth: Int
    let first: CGRect
    let last: CGRect
    let origin: CGPoint
    let fragment: OutlineFragment?
    let controls: Controls
    let language: String?
    let backArrowCenter: CGPoint?
    let right: CGFloat

    var parent: Bool { controls.parent }
    var collapsed: Bool { controls.collapsed }
    var focused: Bool { controls.focused }

    var handle: CGRect { Self.handle(for: first.offsetBy(dx: -controls.markerWidth, dy: 0)) }

    static func handle(for first: CGRect) -> CGRect {
        CGRect(x: first.minX - 29, y: first.midY - 11, width: 22, height: 22)
    }

    enum Grip { case bullet, disclosure }

    private var hoverCircle: CGRect { handle.insetBy(dx: 2, dy: 2) }

    var gripRect: CGRect? {
        if focused { return parent ? handle : nil }
        return parent ? handle.union(handle.offsetBy(dx: -10, dy: 0)) : handle
    }

    func grip(at point: CGPoint) -> Grip? {
        guard gripRect?.contains(point) == true else { return nil }
        // The disclosure sign owns the gap up to the bullet's hover circle.
        if parent && (focused || point.x < hoverCircle.minX) { return .disclosure }
        return .bullet
    }

    func drawHover() {
        NSColor.labelColor.withAlphaComponent(0.14).setFill()
        NSBezierPath(ovalIn: hoverCircle).fill()
        if parent && !focused { drawDisclosure(at: handle.midX - 15) }
    }

    private func drawDisclosure(at x: CGFloat) {
        let y = handle.midY
        let sign = NSBezierPath()
        sign.move(to: CGPoint(x: x - 3.5, y: y))
        sign.line(to: CGPoint(x: x + 3.5, y: y))
        if collapsed {
            sign.move(to: CGPoint(x: x, y: y - 3.5))
            sign.line(to: CGPoint(x: x, y: y + 3.5))
        }
        sign.lineCapStyle = .round
        sign.lineWidth = 1.5
        NSColor.secondaryLabelColor.setStroke()
        sign.stroke()
    }

    var backButton: CGRect? {
        guard let center = backArrowCenter else { return nil }
        // Keep clicks on the next wrapped line in the text view.
        let bottom = min(center.y + 11, first.maxY)
        return CGRect(x: center.x - 11, y: bottom - 22, width: 22, height: 22)
    }

    private func drawBackArrow(at center: CGPoint) {
        let x = center.x, y = center.y
        let tip = CGPoint(x: x - 4, y: y - 4)
        let path = NSBezierPath()
        path.move(to: CGPoint(x: x + 4, y: y + 4))
        path.line(to: tip)
        path.move(to: CGPoint(x: x + 2, y: tip.y))
        path.line(to: tip)
        path.line(to: CGPoint(x: tip.x, y: y + 2))
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.lineWidth = 1.4
        NSColor.labelColor.setStroke()
        path.stroke()
    }

    static let lineHeight: CGFloat = 30
    var top: CGFloat { controls.style == .code ? first.minY - Self.codeHeaderHeight : first.midY - max(Self.lineHeight, first.height) / 2 }
    var bottom: CGFloat { controls.style == .code ? last.maxY + 8 : last.midY + max(Self.lineHeight, last.height) / 2 }

    func drawControls() {
        if controls.style == .code { drawCodeBlock() }
        drawMarker()
        let x = handle.midX, y = handle.midY
        let guides = NSBezierPath()
        for i in 0..<min(depth, Int(x / 24)) {
            let column = x - 24 * CGFloat(i + 1)
            guides.move(to: CGPoint(x: column, y: top))
            guides.line(to: CGPoint(x: column, y: bottom))
        }
        if parent && !collapsed {
            guides.move(to: CGPoint(x: x, y: y + 10))
            guides.line(to: CGPoint(x: x, y: bottom))
        }
        NSColor.labelColor.withAlphaComponent(0.12).setStroke()
        guides.stroke()

        if focused {
            if parent { drawDisclosure(at: x) }
            if let backArrowCenter { drawBackArrow(at: backArrowCenter) }
        } else {
            NSColor.labelColor.withAlphaComponent(collapsed ? 0.9 : 0.58).setFill()
            NSBezierPath(ovalIn: handle.insetBy(dx: 7.5, dy: 7.5)).fill()
        }
    }
}

extension OutlineEditor: NSTextLayoutManagerDelegate {
    nonisolated func textLayoutManager(_ manager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation,
                                       in element: NSTextElement) -> NSTextLayoutFragment {
        OutlineFragment(textElement: element, range: nil)
    }
}

final class OutlineFragment: NSTextLayoutFragment {
    override var renderingSurfaceBounds: CGRect {
        let frame = layoutFragmentFrame
        // Include the gutter, guides and back button, even for a deeper trailing blank.
        let width = max(frame.maxX + 48, textLayoutManager?.textContainer?.size.width ?? 0)
        let controls = CGRect(x: -frame.minX, y: -RowLayout.codeHeaderHeight, width: width,
                              height: frame.height + RowLayout.codeHeaderHeight + 10)
        return super.renderingSurfaceBounds.union(controls)
    }

    func drawText(at point: CGPoint, in context: CGContext) {
        super.draw(at: point, in: context)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        // Keep code backgrounds below the glyphs, including during selection.
        defer { super.draw(at: point, in: context) }
        guard Thread.isMainThread else { return }
        context.saveGState()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        // AppKit's draw override is nonisolated. Only borrow this fragment synchronously on the main thread.
        nonisolated(unsafe) let fragment = self
        MainActor.assumeIsolated {
            guard let editor = fragment.textLayoutManager?.delegate as? OutlineEditor else { return }
            editor.drawControls(for: editor.rows(in: fragment), at: point)
        }
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }
}
