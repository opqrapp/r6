import CoreGraphics
import Foundation

struct PaneTab: Equatable, Codable {
    static let limit = 64
    let id: UUID
    var tree: PaneTree
    var active: UUID
    var zoomed: UUID?

    init(pane: UUID) {
        id = UUID()
        tree = .leaf(pane)
        active = pane
    }

    var panes: [UUID] { tree.leaves }

    func validate(ids: inout Set<UUID>) -> Bool {
        guard ids.insert(id).inserted, tree.validate(ids: &ids) else { return false }
        let leaves = tree.leaves
        return leaves.count <= Self.limit && leaves.contains(active) && (zoomed == nil || zoomed == active)
    }

    mutating func activate(_ pane: UUID) {
        assert(tree.contains(pane))
        if active != pane { zoomed = nil }
        active = pane
    }

    mutating func remove(_ pane: UUID) {
        guard let slot = tree.slot(of: pane) else { preconditionFailure("Cannot leave an empty tab") }
        tree = tree.replacing(slot.cut.id, with: slot.sibling)
        if active == pane { activate(slot.sibling.leaves[0]) }
    }

    mutating func insert(_ pane: UUID, beside target: UUID, toward direction: PaneDirection,
                         in bounds: CGRect) -> Bool {
        guard tree.contains(target), tree.leaves.count < Self.limit, tree.fits(in: bounds) else { return false }
        let cut = PaneCut(vertical: direction.verticalDivider)
        let branch = PaneTree.Slot(cut: cut, before: direction.before, sibling: .leaf(target))
        let replacement = branch.inserting(pane, beside: .leaf(target))
        guard let available = geometry(in: bounds, ignoringZoom: true).frames[target],
              replacement.fits(in: available) else { return false }
        tree = tree.replacing(target, with: replacement)
        activate(pane)
        return true
    }

    mutating func restore(_ pane: UUID, from prior: PaneTab, in bounds: CGRect) -> Bool {
        guard tree.leaves.count < Self.limit, let slot = prior.tree.slot(of: pane),
              tree.subtree(slot.cut.id) == nil else { return false }
        let sibling = tree.subtree(slot.sibling.id) ?? slot.sibling.leaves.first(where: tree.contains).map(PaneTree.leaf)
        guard let sibling else { return false }
        let restored = tree.replacing(sibling.id, with: slot.inserting(pane, beside: sibling))
        guard restored.fits(in: bounds) else { return false }
        tree = restored
        activate(pane)
        if prior.zoomed == pane { zoomed = pane }
        return true
    }

    mutating func swap(_ pane: UUID, with other: UUID) {
        tree = tree.swapping(pane, other)
        zoomed = nil
        activate(pane)
    }
}
