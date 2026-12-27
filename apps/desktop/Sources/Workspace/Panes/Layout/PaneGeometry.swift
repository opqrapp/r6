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

// Each frame includes its own tab strip in flipped coordinates.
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
        var nearest: (id: UUID, rank: (CGFloat, CGFloat, CGFloat, CGFloat))?
        for (other, rect) in frames where other != pane {
            let dx = rect.midX - source.midX
            let dy = rect.midY - source.midY
            let along = (horizontal ? dx : dy) * sign
            guard along > 0 else { continue }
            let across = abs(horizontal ? dy : dx)
            let overlap = horizontal ? min(source.maxY, rect.maxY) - max(source.minY, rect.minY)
                : min(source.maxX, rect.maxX) - max(source.minX, rect.minX)
            guard overlap > 0 else { continue }
            // A closer center can be behind a tall or wide neighbor. Compare edges first.
            let edge = horizontal ? (direction.before ? rect.maxX : rect.minX)
                : (direction.before ? rect.maxY : rect.minY)
            let rank = (sign * edge, along + across, rect.minY, rect.minX)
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

extension PaneLayout {
    static let minimumSize = CGSize(width: 260, height: 150)
    static let dividerWidth: CGFloat = 5

    func geometry(in bounds: CGRect, ignoringZoom: Bool = false) -> PaneGeometry {
        var result = PaneGeometry()
        guard let tree, let activePane, !bounds.isEmpty else { return result }
        result.compact = !tree.fits(in: bounds)
        if result.compact || (!ignoringZoom && zoomed != nil) {
            result.frames[activePane] = bounds
            return result
        }
        result.place(tree, in: bounds)
        return result
    }

    func neighbor(of pane: UUID, toward direction: PaneDirection, in bounds: CGRect) -> UUID? {
        geometry(in: bounds, ignoringZoom: true).neighbor(of: pane, toward: direction)
    }
}
