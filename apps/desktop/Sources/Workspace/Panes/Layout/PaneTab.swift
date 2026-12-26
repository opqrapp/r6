import CoreGraphics
import Foundation

struct PaneTab: Equatable, Codable {
    static let limit = 64
    let id: UUID
    var tree: PaneTree
    var active: UUID
    var zoomed: UUID?
    private(set) var floating: [UUID: CGRect] = [:]
    private(set) var minimized = Set<UUID>()
    private var stacking: [UUID] = []

    init(pane: UUID) {
        id = UUID()
        tree = .leaf(pane)
        active = pane
    }

    var panes: [UUID] {
        guard !stacking.isEmpty else { return tree.leaves }
        return tree.leaves.filter { floating[$0] == nil } + stacking
    }

    func validate(ids: inout Set<UUID>) -> Bool {
        guard ids.insert(id).inserted, tree.validate(ids: &ids) else { return false }
        let leaves = tree.leaves
        guard leaves.count <= Self.limit, leaves.contains(active), !minimized.contains(active),
              zoomed == nil || zoomed == active, floating.count < leaves.count,
              floating.count == stacking.count, Set(floating.keys) == Set(stacking),
              minimized.isSubset(of: stacking), Set(stacking).isSubset(of: leaves) else { return false }
        return floating.values.allSatisfy(Self.validFrame)
    }

    private static func validFrame(_ rect: CGRect) -> Bool {
        !rect.isEmpty && rect.minX.isFinite && rect.maxX.isFinite && rect.minY.isFinite && rect.maxY.isFinite
    }

    mutating func activate(_ pane: UUID) {
        assert(tree.contains(pane))
        if active != pane { zoomed = nil }
        active = pane
        minimized.remove(pane)
        if floating[pane] != nil, stacking.last != pane {
            stacking.removeAll { $0 == pane }
            stacking.append(pane)
        }
    }

    // Removing a floating leaf can collapse an invisible branch. Prefer the visible sibling.
    mutating func remove(_ pane: UUID) {
        let sibling = (tiled.slot(of: pane) ?? tree.slot(of: pane))?.sibling
        guard let reduced = tree.excluding([pane]) else { preconditionFailure("Cannot leave an empty tab") }
        tree = reduced
        dock(pane)
        if tree.leaves.count == floating.count, let last = stacking.last { dock(last) }
        if active == pane {
            let next = sibling?.leaves.first { floating[$0] == nil } ?? tiled.leaves[0]
            activate(next)
        }
    }

    mutating func insert(_ pane: UUID, beside target: UUID, toward direction: PaneDirection,
                         in bounds: CGRect) -> Bool {
        guard tree.contains(target), tree.leaves.count < Self.limit else { return false }
        dock(target)
        let cut = PaneCut(vertical: direction.verticalDivider)
        let branch = PaneTree.Slot(cut: cut, before: direction.before, sibling: .leaf(target))
        let replacement = branch.inserting(pane, beside: .leaf(target))
        guard let available = geometry(in: bounds, ignoringZoom: true).frames[target],
              tiled.fits(in: bounds), replacement.fits(in: available) else { return false }
        tree = tree.replacing(target, with: replacement)
        activate(pane)
        return true
    }

    mutating func restore(_ pane: UUID, from prior: PaneTab, in bounds: CGRect) -> Bool {
        guard tree.leaves.count < Self.limit, let slot = prior.tree.slot(of: pane),
              tree.subtree(slot.cut.id) == nil else { return false }
        let sibling = tree.subtree(slot.sibling.id) ?? slot.sibling.leaves.first(where: tree.contains).map(PaneTree.leaf)
        guard let sibling else { return false }
        tree = tree.replacing(sibling.id, with: slot.inserting(pane, beside: sibling))
        if let frame = prior.floating[pane] {
            floating[pane] = frame
            stacking.append(pane)
        }
        guard tiled.fits(in: bounds) else { return false }
        activate(pane)
        if prior.zoomed == pane { zoomed = pane }
        return true
    }

    mutating func swap(_ pane: UUID, with other: UUID) {
        tree = tree.swapping(pane, other)
        let a = floating[pane]
        floating[pane] = floating[other]
        floating[other] = a
        stacking = stacking.map { $0 == pane ? other : ($0 == other ? pane : $0) }
        minimized.remove(pane)
        minimized.remove(other)
        zoomed = nil
        activate(pane)
    }

    private mutating func dock(_ pane: UUID) {
        floating[pane] = nil
        minimized.remove(pane)
        stacking.removeAll { $0 == pane }
    }

    mutating func toggleFloat(_ pane: UUID, in bounds: CGRect) -> Bool {
        guard tree.contains(pane), !bounds.isEmpty else { return false }
        if floating[pane] == nil {
            guard tiled.leaves.count > 1, tiled.fits(in: bounds) else { return false }
            let width = bounds.width * 0.55
            let height = bounds.height * 0.66
            let proposed = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
            floating[pane] = PaneLayout.clamped(proposed, in: bounds)
            stacking.append(pane)
        } else {
            dock(pane)
            guard tiled.fits(in: bounds) else { return false }
        }
        zoomed = nil
        activate(pane)
        return true
    }

    mutating func setFloatingFrame(_ pane: UUID, frame: CGRect, in bounds: CGRect) -> Bool {
        guard floating[pane] != nil, Self.validFrame(frame), !bounds.isEmpty else { return false }
        floating[pane] = PaneLayout.clamped(frame, in: bounds)
        return true
    }

    mutating func minimize(_ pane: UUID) -> Bool {
        guard floating[pane] != nil else { return false }
        minimized.insert(pane)
        if active == pane { activate(stacking.last { !minimized.contains($0) } ?? tiled.leaves[0]) }
        return true
    }
}
