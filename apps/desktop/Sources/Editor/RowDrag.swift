import AppKit

// A press belongs to one handle until mouseUp. Rebuilding the outline cancels it.
@MainActor
final class RowDrag {
    struct Drop {
        let target: Int
        let placement: BranchPlacement
        let marker: CGPoint
    }

    let line: Int
    let rows: Range<Int>
    let grip: RowLayout.Grip
    private let origin: CGPoint
    private let indicator = CAShapeLayer()
    private(set) var pointer: CGPoint?
    var modifiers: NSEvent.ModifierFlags = []
    var copy: Bool { modifiers.contains(.option) }
    var scrolling = false

    init(line: Int, rows: Range<Int>, grip: RowLayout.Grip, origin: CGPoint) {
        self.line = line
        self.rows = rows
        self.grip = grip
        self.origin = origin
    }

    func track(_ point: CGPoint) -> Bool {
        guard pointer != nil || hypot(point.x - origin.x, point.y - origin.y) >= 8 else { return false }
        pointer = point
        return true
    }

    func show(_ drop: Drop?, in layer: CALayer?, right: CGFloat) {
        guard let start = drop?.marker, let layer else {
            indicator.removeFromSuperlayer()
            NSCursor.operationNotAllowed.set()
            return
        }
        (copy ? NSCursor.dragCopy : NSCursor.arrow).set()
        let frame = CGRect(x: start.x - 4, y: start.y - 4, width: max(8, right - start.x + 4), height: 8)
        let path = CGMutablePath()
        path.addEllipse(in: CGRect(x: 1, y: 1, width: 6, height: 6))
        path.move(to: CGPoint(x: 7, y: 4))
        path.addLine(to: CGPoint(x: frame.width, y: 4))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        indicator.frame = frame
        indicator.name = "r6.drop"
        indicator.contentsScale = layer.contentsScale
        indicator.path = path
        indicator.fillColor = nil
        indicator.strokeColor = NSColor.controlAccentColor.cgColor
        indicator.lineWidth = 2
        indicator.zPosition = 10
        if indicator.superlayer == nil { layer.addSublayer(indicator) }
        CATransaction.commit()
    }

    func stop() {
        indicator.removeFromSuperlayer()
        if pointer != nil { NSCursor.arrow.set() }
    }
}
