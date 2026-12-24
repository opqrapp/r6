import AppKit

// A temporary surface for visible rows. The text system already owns the new selection and document.
@MainActor
final class RowMotion {
    enum Change {
        case move
        case fold(UInt64, collapse: Bool)
        case focus
    }

    private let surface = CALayer()
    private let change: Change
    private var starts: [UInt64: CGPoint] = [:]
    private var sprites: [UInt64: CALayer] = [:]
    private weak var caret: CALayer?
    private var caretZ: CGFloat = 0
    private let duration: CFTimeInterval
    private var begin: CFTimeInterval = 0

    init?(editor: OutlineEditor, change: Change, previous: RowMotion?) {
        guard editor.window?.isVisible == true, let host = editor.layer, !editor.hasMarkedText(),
              editor.selectedRange().length == 0,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return nil }
        self.change = change
        duration = previous == nil ? 0.19 : 0.135
        let rows = editor.visibleRows()
        guard !rows.isEmpty else { return nil }
        let viewport = editor.visibleRect
        surface.frame = viewport
        surface.bounds = viewport
        surface.zPosition = 10
        surface.masksToBounds = true
        surface.backgroundColor = editor.backgroundColor.cgColor
        surface.name = "r6.rows"
        for row in rows {
            let original = CGPoint(x: row.first.minX, y: row.top)
            if let layer = previous?.sprites[row.id], let visible = layer.presentation() {
                starts[row.id] = CGPoint(x: original.x + visible.position.x - layer.position.x,
                                         y: original.y + visible.position.y - layer.position.y)
            } else {
                starts[row.id] = original
            }
        }
        // A quick reversal can bring back children that are still sliding out of sight.
        if let previous, case .fold(_, false) = change {
            for (id, sprite) in previous.sprites where starts[id] == nil {
                if let y = sprite.presentation()?.frame.minY, let old = previous.starts[id] {
                    starts[id] = CGPoint(x: old.x, y: y)
                }
            }
        }
        if case let .fold(id, true) = change {
            for child in children(of: id, in: rows) {
                sprites[child.id] = child.snapshot(in: viewport, scale: host.contentsScale)
            }
        }
    }

    private func children(of id: UInt64, in rows: [RowLayout]) -> ArraySlice<RowLayout> {
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return [] }
        return rows[(i + 1)...].prefix { $0.depth > rows[i].depth }
    }

    func play(in editor: OutlineEditor, selection: UInt64) -> Bool {
        guard let host = editor.layer, surface.bounds == editor.visibleRect else { return false }
        let rows = editor.visibleRows()
        guard !rows.isEmpty else { return false }
        let reveal = CALayer()
        reveal.masksToBounds = true
        var height: CGFloat = 0
        var incoming: Set<UInt64> = []
        var boundary = CGFloat.infinity
        if case let .fold(id, collapse) = change, let parent = rows.first(where: { $0.id == id }) {
            boundary = parent.bottom
            let children = children(of: id, in: rows)
            incoming = Set(children.map(\.id))
            let end = collapse ? sprites.values.map(\.frame.maxY).max() : children.last?.bottom
            height = min(surface.bounds.height, max(0, (end ?? boundary) - boundary))
            let clip = CGRect(x: surface.bounds.minX, y: boundary, width: surface.bounds.width,
                              height: max(0, surface.bounds.maxY - boundary))
            reveal.frame = clip
            reveal.bounds = clip
            surface.addSublayer(reveal)
        }
        var offsets: [UInt64: CGPoint] = [:]
        let branch = Set(children(of: selection, in: rows).map(\.id))
        for row in rows where row.bottom > surface.bounds.minY && row.top < surface.bounds.maxY {
            guard let sprite = row.snapshot(in: surface.bounds, scale: host.contentsScale) else { return false }
            sprites[row.id] = sprite
            let offset: CGPoint
            if let start = starts[row.id] {
                offset = CGPoint(x: start.x - row.first.minX, y: start.y - row.top)
            } else if row.top >= boundary {
                offset = CGPoint(x: 0, y: incoming.contains(row.id) ? -height : height)
            } else {
                offset = .zero
            }
            offsets[row.id] = offset
            if row.id == selection || branch.contains(row.id) { sprite.zPosition = 1 }
            if case .move = change { sprite.backgroundColor = surface.backgroundColor }
            (incoming.contains(row.id) ? reveal : surface).addSublayer(sprite)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.addSublayer(surface)
        begin = CACurrentMediaTime()
        for (id, sprite) in sprites {
            if let offset = offsets[id] {
                slide(sprite, from: offset)
            } else {
                // Disappearing children travel up behind the stationary parent.
                reveal.addSublayer(sprite)
                let y = starts[id]?.y ?? sprite.frame.minY
                sprite.position.y -= height
                slide(sprite, from: CGPoint(x: 0, y: y - sprite.frame.minY))
            }
        }
        if let indicator = editor.subviews.first(where: { $0 is NSTextInsertionIndicator && !$0.isHidden }),
           let layer = indicator.layer, let offset = offsets[selection] {
            caret = layer
            caretZ = layer.zPosition
            layer.zPosition = surface.zPosition + 1
            slide(layer, from: offset)
        }
        CATransaction.commit()
        return true
    }

    private func slide(_ layer: CALayer, from offset: CGPoint) {
        guard offset != .zero else { return }
        let animation = CABasicAnimation(keyPath: "position")
        animation.isAdditive = true
        animation.beginTime = layer.convertTime(begin, from: nil)
        animation.fillMode = .backwards
        animation.fromValue = offset
        animation.toValue = CGPoint.zero
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.62, 0.29, 1)
        layer.add(animation, forKey: "r6.branch")
    }

    func finish(_ completion: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: completion)
    }

    func stop() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.removeFromSuperlayer()
        caret?.removeAnimation(forKey: "r6.branch")
        caret?.zPosition = caretZ
        CATransaction.commit()
    }
}

private extension RowLayout {
    func snapshot(in viewport: CGRect, scale: CGFloat) -> CALayer? {
        let rect = CGRect(x: viewport.minX, y: top, width: viewport.width, height: bottom - top)
            .intersection(viewport)
        guard !rect.isEmpty,
              let context = CGContext(data: nil, width: Int(ceil(rect.width * scale)),
                                      height: Int(ceil(rect.height * scale)), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        fragment?.draw(at: origin, in: context)
        drawControls()
        NSGraphicsContext.restoreGraphicsState()
        let sprite = CALayer()
        sprite.name = "row.\(id)"
        sprite.frame = rect
        sprite.contentsScale = scale
        sprite.contents = context.makeImage()
        return sprite
    }
}
