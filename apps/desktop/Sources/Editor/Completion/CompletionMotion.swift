import AppKit

extension RowMotion {
    enum CompletionHit {
        case task(UInt64)
        case consume
    }
}

// Only the departing branch keeps its old pixels. The rows below it use the new layout.
@MainActor
final class CompletionMotion {
    let id: UInt64
    let top: CGFloat
    let height: CGFloat
    let layer = CALayer()
    private var buttons: [UInt64: CGRect] = [:]
    private var affected: CGRect

    init?(id: UInt64, rows: [RowLayout], viewport: CGRect, scale: CGFloat) {
        guard let index = rows.firstIndex(where: { $0.id == id }),
              rows[index].bottom > viewport.minY, rows[index].top < viewport.maxY else { return nil }
        let parent = rows[index]
        let children = rows[rows.index(after: index)...].prefix { $0.depth > parent.depth }
        self.id = id
        top = parent.top
        let bottom = min(viewport.maxY, children.last?.bottom ?? parent.bottom)
        height = bottom - top
        affected = CGRect(x: viewport.minX, y: top, width: viewport.width, height: height)
        assert(height > 0)
        layer.name = "r6.completed"
        layer.anchorPoint = .zero
        layer.position = CGPoint(x: viewport.minX, y: top)
        layer.bounds = CGRect(origin: layer.position, size: CGSize(width: viewport.width, height: 0))
        layer.masksToBounds = true
        layer.opacity = 0
        for row in rows[index..<children.endIndex] where row.top < bottom {
            guard let sprite = row.snapshot(in: viewport, scale: scale) else { return nil }
            layer.addSublayer(sprite)
        }
    }

    func prepare(in surface: CALayer, start: CGPoint?) {
        // Another completion may still be moving this branch at expiry.
        if let start, start.y != top {
            layer.position.y = start.y
            affected = affected.union(affected.offsetBy(dx: 0, dy: start.y - top))
        }
        surface.addSublayer(layer)
    }

    func track(_ row: RowLayout, offset: CGPoint) {
        guard offset != .zero else { return }
        buttons[row.id] = row.taskButton
        let frame = CGRect(x: affected.minX, y: row.top, width: affected.width, height: row.bottom - row.top)
        affected = affected.union(frame).union(frame.offsetBy(dx: 0, dy: offset.y))
    }

    func fade(at begin: CFTimeInterval) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.beginTime = layer.convertTime(begin, from: nil)
        fade.duration = 0.080
        fade.fromValue = 1
        fade.toValue = 0
        fade.fillMode = .backwards
        fade.timingFunction = CAMediaTimingFunction(name: .linear)
        layer.add(fade, forKey: "opacity")
    }

    // TextKit already hit-tests the destination. Only a unique visible checkbox can act here.
    func hit(at point: CGPoint, sprites: [UInt64: CALayer]) -> RowMotion.CompletionHit? {
        guard affected.contains(point) else { return nil }
        if let branch = layer.presentation(), branch.opacity > 0, branch.frame.contains(point) { return .consume }
        var target: UInt64?
        for (id, button) in buttons {
            guard let sprite = sprites[id], let shown = sprite.presentation() else { continue }
            let dx = shown.position.x - sprite.position.x
            let dy = shown.position.y - sprite.position.y
            guard button.offsetBy(dx: dx, dy: dy).contains(point) else { continue }
            guard target == nil else { return .consume }
            target = id
        }
        return target.map(RowMotion.CompletionHit.task) ?? .consume
    }
}
