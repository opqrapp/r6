import AppKit

@MainActor
struct RowLayout {
    struct Controls: Equatable {
        let parent: Bool
        let collapsed: Bool
        let focused: Bool
        let style: RowStyle
        let number: Int
        var inheritedCompletion = false
        var hiddenCompletedChildCount = 0
        var allChildrenHidden = false

        var hasHiddenCompletedChildren: Bool { hiddenCompletedChildCount > 0 }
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
    let right: CGFloat
    let bodyRowHeight: CGFloat

    var parent: Bool { controls.parent }
    var collapsed: Bool { controls.collapsed }
    var focused: Bool { controls.focused }
    private var showsDisclosure: Bool { parent && !controls.allChildrenHidden }

    var handle: CGRect { Self.handle(for: first.offsetBy(dx: -controls.markerWidth, dy: 0)) }

    static func handle(for first: CGRect) -> CGRect {
        CGRect(x: first.minX - 29, y: first.midY - 11, width: 22, height: 22)
    }

    enum Grip { case bullet, disclosure }

    var hoverCircle: CGRect { handle.insetBy(dx: 2, dy: 2) }

    var gripRect: CGRect? {
        if focused && !showsDisclosure { return nil }
        return showsDisclosure ? handle.union(handle.offsetBy(dx: -10, dy: 0)) : handle
    }

    func grip(at point: CGPoint) -> Grip? {
        guard gripRect?.contains(point) == true else { return nil }
        // Clicking the focused parent's bullet also toggles its children.
        if showsDisclosure && (focused || point.x < hoverCircle.minX) { return .disclosure }
        return .bullet
    }

    func drawHover() {
        NSColor.padoInk.withAlphaComponent(0.14).setFill()
        NSBezierPath(ovalIn: hoverCircle).fill()
        if showsDisclosure { drawDisclosure(at: handle.midX - 15) }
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
        NSColor.padoSecondary.setStroke()
        sign.stroke()
    }

    var top: CGFloat {
        controls.style == .code ? first.minY - Self.codeHeaderHeight : first.midY - max(bodyRowHeight, first.height) / 2
    }

    var bottom: CGFloat {
        controls.style == .code ? last.maxY + 8 : last.midY + max(bodyRowHeight, last.height) / 2
    }

    func drawControls(showLinks: Bool = true) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.drawWithCompletionOpacity(controls.inheritedCompletion) {
            drawRowControls(showLinks: showLinks)
        }
    }

    private func drawRowControls(showLinks: Bool) {
        if controls.style == .code { drawCodeBlock() }
        else if showLinks, let fragment {
            for line in fragment.textLineFragments {
                line.enumerateWebLinkButtons(at: origin) { $0.draw() }
            }
        }
        drawMarker()
        let x = handle.midX, y = handle.midY
        let guides = NSBezierPath()
        for i in 0..<min(depth, Int(x / 24)) {
            let column = x - 24 * CGFloat(i + 1)
            guides.move(to: CGPoint(x: column, y: top))
            guides.line(to: CGPoint(x: column, y: bottom))
        }
        if showsDisclosure && !collapsed {
            guides.move(to: CGPoint(x: x, y: y + 10))
            guides.line(to: CGPoint(x: x, y: bottom))
        }
        NSColor.padoSeparator.setStroke()
        guides.stroke()

        if collapsed || controls.hasHiddenCompletedChildren {
            let ring = NSBezierPath(ovalIn: hoverCircle.insetBy(dx: 1, dy: 1))
            ring.lineWidth = collapsed ? 2 : 1
            if !collapsed {
                ring.setLineDash([3, 2.6], count: 2, phase: 1.5)
            }
            NSColor.secondaryLabelColor.setStroke()
            ring.stroke()
        }
        (collapsed ? NSColor.labelColor : NSColor.padoSecondary).setFill()
        NSBezierPath(ovalIn: handle.insetBy(dx: 7.5, dy: 7.5)).fill()
    }
}

private extension CGContext {
    func drawWithCompletionOpacity(_ inheritedCompletion: Bool, _ draw: () -> Void) {
        guard inheritedCompletion else {
            draw()
            return
        }
        saveGState()
        defer { restoreGState() }
        setAlpha(0.72)
        draw()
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
        // Include the gutter and guides, even for a deeper trailing blank.
        let width = max(frame.maxX + 48, textLayoutManager?.textContainer?.size.width ?? 0)
        let controls = CGRect(x: -frame.minX, y: -RowLayout.codeHeaderHeight, width: width,
                              height: frame.height + RowLayout.codeHeaderHeight + 10)
        return super.renderingSurfaceBounds.union(controls)
    }

    func drawText(at point: CGPoint, in context: CGContext, inheritedCompletion: Bool = false) {
        context.drawWithCompletionOpacity(inheritedCompletion) {
            super.draw(at: point, in: context)
        }
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        guard Thread.isMainThread else {
            drawText(at: point, in: context)
            return
        }
        context.saveGState()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        // AppKit's draw override is nonisolated. Only borrow this fragment synchronously on the main thread.
        nonisolated(unsafe) let fragment = self
        let inheritedCompletion = MainActor.assumeIsolated {
            guard let editor = fragment.textLayoutManager?.delegate as? OutlineEditor else { return false }
            let rows = editor.rows(in: fragment)
            editor.drawControls(for: rows, at: point)
            return rows.first?.controls.inheritedCompletion == true
        }
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
        // Keep code backgrounds below the glyphs, including during selection.
        drawText(at: point, in: context, inheritedCompletion: inheritedCompletion)
    }
}
