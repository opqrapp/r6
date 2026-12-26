import CoreGraphics
import Foundation

struct PaneDivider: Equatable {
    let id: UUID
    let frame: CGRect
    let vertical: Bool
    let ratio: CGFloat
    fileprivate let start: CGFloat
    fileprivate let span: CGFloat
    fileprivate let limits: ClosedRange<CGFloat>

    func ratio(at point: CGPoint) -> CGFloat {
        let thickness = PaneLayout.dividerWidth
        let position = (vertical ? point.x : point.y) - start - thickness / 2
        let size = min(max(position, limits.lowerBound), limits.upperBound)
        return (size + thickness) / (span + 2 * thickness)
    }
}

// The content rect excludes the tab bar. Coordinates are flipped, including for floating frames.
struct PaneGeometry: Equatable {
    var frames: [UUID: CGRect] = [:]
    var dividers: [PaneDivider] = []
    var compact = false

    fileprivate mutating func place(_ tree: PaneTree, in bounds: CGRect) {
        guard case let .split(cut, first, last) = tree else {
            frames[tree.id] = bounds
            return
        }
        let thickness = PaneLayout.dividerWidth
        let vertical = cut.vertical
        let span = (vertical ? bounds.width : bounds.height) - thickness
        let a = first.minimumSize
        let b = last.minimumSize
        let lower = vertical ? a.width : a.height
        let upper = span - (vertical ? b.width : b.height)
        let limits = lower...max(lower, upper)
        // Each child gets its trailing separator in the ratio, even the final child.
        // This keeps three or more balanced columns equal despite nested divider widths.
        let requested = (cut.ratio * (span + 2 * thickness) - thickness).rounded()
        let size = min(max(requested, lower), limits.upperBound)
        let edge: CGRectEdge = vertical ? .minXEdge : .minYEdge
        let (leading, rest) = bounds.divided(atDistance: size, from: edge)
        let (line, trailing) = rest.divided(atDistance: thickness, from: edge)
        dividers.append(PaneDivider(id: cut.id, frame: line, vertical: vertical, ratio: size / span,
                                     start: vertical ? bounds.minX : bounds.minY, span: span, limits: limits))
        place(first, in: leading)
        place(last, in: trailing)
    }

    func neighbor(of pane: UUID, toward direction: PaneDirection) -> UUID? {
        guard let source = frames[pane] else { return nil }
        let horizontal = direction.verticalDivider
        let sign: CGFloat = direction.before ? -1 : 1
        var nearest: (id: UUID, rank: (Int, CGFloat, CGFloat, CGFloat))?
        for (other, rect) in frames where other != pane {
            let dx = rect.midX - source.midX
            let dy = rect.midY - source.midY
            let along = (horizontal ? dx : dy) * sign
            guard along > 0 else { continue }
            let across = abs(horizontal ? dy : dx)
            let overlap = horizontal ? min(source.maxY, rect.maxY) - max(source.minY, rect.minY)
                : min(source.maxX, rect.maxX) - max(source.minX, rect.minX)
            // Prefer a shared edge. Equal distances favor the top or left neighbor.
            let rank = (overlap > 0 ? 0 : 1, along + across, rect.minY, rect.minX)
            if let nearest, nearest.rank <= rank { continue }
            nearest = (other, rank)
        }
        return nearest?.id
    }
}

extension PaneTree {
    var minimumSize: CGSize {
        guard case let .split(cut, first, last) = self else { return PaneLayout.minimumSize }
        let a = first.minimumSize
        let b = last.minimumSize
        let thickness = PaneLayout.dividerWidth
        if cut.vertical {
            return CGSize(width: a.width + b.width + thickness, height: max(a.height, b.height))
        }
        return CGSize(width: max(a.width, b.width), height: a.height + b.height + thickness)
    }

    func fits(in bounds: CGRect) -> Bool {
        let required = minimumSize
        return bounds.width >= required.width && bounds.height >= required.height
    }
}

extension PaneTab {
    var tiled: PaneTree { tree.excluding(Set(floating.keys)) ?? tree }

    func geometry(in bounds: CGRect, ignoringZoom: Bool = false) -> PaneGeometry {
        var result = PaneGeometry()
        guard !bounds.isEmpty else { return result }
        let visible = tiled
        result.compact = !visible.fits(in: bounds)
        if result.compact || (!ignoringZoom && zoomed != nil) {
            result.frames[active] = bounds
            return result
        }
        result.place(visible, in: bounds)
        for (id, rect) in floating where !minimized.contains(id) {
            result.frames[id] = PaneLayout.clamped(rect, in: bounds)
        }
        return result
    }
}

extension PaneLayout {
    static let minimumSize = CGSize(width: 260, height: 150)
    static let dividerWidth: CGFloat = 5

    static func clamped(_ frame: CGRect, in bounds: CGRect) -> CGRect {
        let width = min(bounds.width, max(minimumSize.width, frame.width))
        let height = min(bounds.height, max(minimumSize.height, frame.height))
        return CGRect(x: min(max(frame.minX, bounds.minX), bounds.maxX - width),
                      y: min(max(frame.minY, bounds.minY), bounds.maxY - height),
                      width: width, height: height)
    }

    func geometry(in bounds: CGRect) -> PaneGeometry {
        activeTab?.geometry(in: bounds) ?? PaneGeometry()
    }

    func neighbor(of pane: UUID, toward direction: PaneDirection, in bounds: CGRect) -> UUID? {
        activeTab?.geometry(in: bounds, ignoringZoom: true).neighbor(of: pane, toward: direction)
    }
}
