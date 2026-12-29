import AppKit

// Only the two visible slices participate. The focused title is the common
// reference even when replacing the document changes the scroll origin.
@MainActor
final class FocusMotion {
    let id: UInt64
    private let entering: Bool
    private let origin: CGPoint
    private let titleHeight: CGFloat
    private let firstWidth: CGFloat
    private let collapsed: Bool
    private var oldHeights: [UInt64: CGFloat] = [:]
    private var departing: [UInt64: CALayer] = [:]
    private var initialOpacity: [UInt64: Float] = [:]
    private var reveal: CALayer?
    private var initialHeight: CGFloat?
    private(set) var sprites: [UInt64: CALayer] = [:]
    private(set) var offsets: [UInt64: CGPoint] = [:]

    init?(id: UInt64, entering: Bool, rows: [RowLayout], viewport: CGRect, scale: CGFloat,
          previous: FocusMotion?) {
        guard let index = rows.firstIndex(where: { $0.id == id }),
              viewport.contains(CGPoint(x: rows[index].handle.midX, y: rows[index].first.midY)) else { return nil }
        let title = rows[index]
        self.id = id
        self.entering = entering
        origin = CGPoint(x: title.first.minX, y: title.top)
        titleHeight = title.bottom - title.top
        firstWidth = title.first.width
        collapsed = title.collapsed
        // Save old pixels before TextKit invalidates the fragments. Entering
        // keeps the branch, leaving can move its last children below the clip.
        let descendants = rows[rows.index(after: index)...].prefix { $0.depth > title.depth }
        for (i, row) in rows.enumerated() where row.bottom > viewport.minY && row.top < viewport.maxY {
            if i == index { continue }
            if descendants.indices.contains(i) {
                oldHeights[row.id] = row.bottom - row.top
                if entering { continue }
            }
            guard let layer = row.snapshot(in: viewport, scale: scale) else { return nil }
            departing[row.id] = layer
        }
        if let previous {
            for (key, sprite) in previous.sprites {
                initialOpacity[key] = sprite.presentation()?.opacity ?? previous.initialOpacity[key] ?? sprite.opacity
            }
            if previous.id == id, let clip = previous.reveal {
                initialHeight = clip.presentation()?.bounds.height ?? previous.initialHeight
            }
        }
    }

    func prepare(rows: [RowLayout], viewport: CGRect, starts: [UInt64: CGPoint],
                 surface: CALayer, scale: CGFloat) -> Bool {
        guard let start = starts[id], let index = rows.firstIndex(where: { $0.id == id }),
              viewport.contains(CGPoint(x: rows[index].handle.midX, y: rows[index].first.midY)) else { return false }
        let title = rows[index]
        // If the anchor rewrapped, a sliding snapshot would change the text under the caret.
        guard abs(titleHeight - (title.bottom - title.top)) < 1,
              title.first.minY == title.last.minY || abs(firstWidth - title.first.width) < 1 else { return false }
        let scroll = CGPoint(x: viewport.minX - surface.bounds.minX, y: viewport.minY - surface.bounds.minY)
        let delta = CGPoint(x: start.x + scroll.x - title.first.minX, y: start.y + scroll.y - title.top)
        surface.frame = viewport
        surface.bounds = viewport
        let children = rows[rows.index(after: index)...].prefix { $0.depth > title.depth }
        let shift = CGPoint(x: title.first.minX - origin.x, y: title.top - origin.y)
        let folding = collapsed != title.collapsed
        if folding {
            let last = entering ? children.last?.bottom : departing.values.map { $0.frame.maxY + shift.y }.max()
            let height = min(viewport.height, max(0, (last ?? title.bottom) - title.bottom))
            clipChildren(in: surface, below: title.bottom, height: height)
        }

        // Track the bottom of the branch, including any partial fold on reversal.
        var followingOffsetY = delta.y + (initialHeight ?? 0) - (reveal?.bounds.height ?? 0)
        // A partially visible last row may have started fully inside the viewport.
        let capture = viewport.insetBy(dx: 0, dy: -min(viewport.height, abs(delta.y)))
        for (i, row) in rows.enumerated() where row.bottom > viewport.minY && row.top < viewport.maxY {
            guard let layer = row.snapshot(in: capture, scale: scale) else { return false }
            let child = children.indices.contains(i)
            var offset = delta
            if child && !folding {
                offset.y = followingOffsetY
                if let old = starts[row.id], let height = oldHeights[row.id] {
                    offset = CGPoint(x: old.x + scroll.x - row.first.minX, y: old.y + scroll.y - row.top)
                    followingOffsetY = offset.y + height - (row.bottom - row.top)
                }
            } else if !entering && i != index && !child {
                initialOpacity[row.id] = initialOpacity[row.id] ?? 0
                if i > index { offset.y = followingOffsetY }
            }
            sprites[row.id] = layer
            offsets[row.id] = offset
            (child ? reveal ?? surface : surface).addSublayer(layer)
        }
        for (key, layer) in departing where sprites[key] == nil {
            var offset = delta
            layer.position.x += shift.x
            layer.position.y += shift.y
            if layer.frame.minY >= title.bottom && (entering || !folding) {
                layer.position.y += reveal?.bounds.height ?? (delta.y - followingOffsetY)
                offset.y = followingOffsetY
            }
            if entering {
                initialOpacity[key] = initialOpacity[key] ?? 1
                layer.opacity = 0
            }
            sprites[key] = layer
            offsets[key] = offset
            (entering ? surface : reveal ?? surface).addSublayer(layer)
        }
        departing.removeAll()
        assert(sprites.count == offsets.count && offsets[id] == delta)
        return true
    }

    private func clipChildren(in surface: CALayer, below top: CGFloat, height: CGFloat) {
        initialHeight = min(initialHeight ?? (entering ? 0 : height), height)
        let clip = CALayer()
        clip.name = "r6.focusChildren"
        clip.masksToBounds = true
        clip.anchorPoint = .zero
        clip.bounds = CGRect(x: surface.bounds.minX, y: top, width: surface.bounds.width,
                             height: entering ? height : 0)
        clip.position = clip.bounds.origin
        surface.addSublayer(clip)
        reveal = clip
    }

    func animate(using motion: RowMotion) {
        if let reveal, let initialHeight, let offset = offsets[id] {
            motion.slide(reveal, from: offset)
            motion.animate(reveal, key: "r6.focusReveal", path: "bounds.size.height",
                           from: initialHeight, to: reveal.bounds.height)
        }
        for (key, layer) in sprites {
            if layer.superlayer !== reveal, let offset = offsets[key] {
                motion.slide(layer, from: offset)
            }
            // Deeper indentation can wrap a child onto an extra line. Reveal it
            // only as the following row moves down to make room.
            if let height = oldHeights[key], layer.bounds.height > height + 0.5 {
                let mask = CALayer()
                mask.anchorPoint = .zero
                mask.bounds = layer.bounds
                mask.backgroundColor = CGColor(gray: 0, alpha: 1)
                layer.mask = mask
                motion.animate(mask, key: "r6.focusReveal", path: "bounds.size.height",
                               from: height, to: mask.bounds.height)
            }
            if let from = initialOpacity[key], from != layer.opacity {
                motion.animate(layer, key: "r6.focusFade", path: "opacity", from: from, to: layer.opacity)
            }
        }
    }

    // Pointer hit testing already uses the destination document.
    var blocksClick: Bool {
        if let reveal, abs((reveal.presentation()?.bounds.height ?? initialHeight ?? 0) - reveal.bounds.height) > 0.5 {
            return true
        }
        return sprites.values.contains { layer in
            guard let shown = layer.presentation() else { return true }
            return abs(shown.position.x - layer.position.x) > 0.5 ||
                abs(shown.position.y - layer.position.y) > 0.5 || abs(shown.opacity - layer.opacity) > 0.05
        }
    }
}
