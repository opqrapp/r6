import AppKit

@MainActor
struct RowLayout {
    struct Controls: Equatable {
        let parent: Bool
        let collapsed: Bool
        let focused: Bool
    }

    let index: Int
    let id: UInt64
    let depth: Int
    let first: CGRect
    let last: CGRect
    let origin: CGPoint
    let fragment: OutlineFragment?
    let controls: Controls

    var parent: Bool { controls.parent }
    var collapsed: Bool { controls.collapsed }
    var focused: Bool { controls.focused }

    var handle: CGRect { Self.handle(for: first) }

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

    var arrow: CGRect? {
        guard parent || focused else { return nil }
        return CGRect(x: first.maxX + 2, y: first.midY - 11, width: 22, height: 22)
    }

    static let lineHeight: CGFloat = 30
    var top: CGFloat { first.midY - max(Self.lineHeight, first.height) / 2 }
    var bottom: CGFloat { last.midY + max(Self.lineHeight, last.height) / 2 }

    func drawControls() {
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
        } else {
            NSColor.labelColor.withAlphaComponent(collapsed ? 0.9 : 0.58).setFill()
            NSBezierPath(ovalIn: handle.insetBy(dx: 7.5, dy: 7.5)).fill()
        }

        if let arrow {
            let delta: CGFloat = focused ? -4 : 4
            let x = arrow.midX, y = arrow.midY
            let path = NSBezierPath()
            path.move(to: CGPoint(x: x - delta, y: y - delta))
            path.line(to: CGPoint(x: x + delta, y: y + delta))
            path.move(to: CGPoint(x: x - delta / 2, y: y + delta))
            path.line(to: CGPoint(x: x + delta, y: y + delta))
            path.line(to: CGPoint(x: x + delta, y: y - delta / 2))
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.lineWidth = 1.4
            (focused ? NSColor.labelColor : .secondaryLabelColor).setStroke()
            path.stroke()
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
        // Include the gutter, guides and focus arrow, even for a deeper trailing blank.
        let controls = CGRect(x: -frame.minX, y: -6, width: frame.maxX + 48, height: frame.height + 12)
        return super.renderingSurfaceBounds.union(controls)
    }

    func drawText(at point: CGPoint, in context: CGContext) {
        super.draw(at: point, in: context)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        super.draw(at: point, in: context)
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
