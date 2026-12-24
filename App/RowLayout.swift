import AppKit

@MainActor
struct RowLayout {
    let index: Int
    let id: UInt64
    let depth: Int
    let first: CGRect
    let last: CGRect
    let origin: CGPoint
    let fragment: NSTextLayoutFragment?
    let empty: Bool
    let parent: Bool
    let collapsed: Bool
    let focused: Bool

    var handle: CGRect {
        CGRect(x: first.minX - 29, y: first.midY - 11, width: 22, height: 22)
    }

    var arrow: CGRect? {
        guard parent || focused else { return nil }
        return CGRect(x: first.maxX + 2, y: first.midY - 11, width: 22, height: 22)
    }

    var top: CGFloat { first.midY - 15 }
    var bottom: CGFloat { last.midY + 15 }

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

        guard !empty || parent || focused else { return }
        let triangle = NSBezierPath()
        if parent && !collapsed {
            triangle.move(to: CGPoint(x: x - 5, y: y - 3))
            triangle.line(to: CGPoint(x: x + 5, y: y - 3))
            triangle.line(to: CGPoint(x: x, y: y + 3.5))
        } else {
            triangle.move(to: CGPoint(x: x - 3, y: y - 5))
            triangle.line(to: CGPoint(x: x + 3.5, y: y))
            triangle.line(to: CGPoint(x: x - 3, y: y + 5))
        }
        triangle.close()
        (collapsed ? NSColor.labelColor : .tertiaryLabelColor).setFill()
        triangle.fill()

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
