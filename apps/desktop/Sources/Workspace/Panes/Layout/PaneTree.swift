import CoreGraphics
import Foundation

enum PaneDirection: CaseIterable {
    case left, right, up, down

    var verticalDivider: Bool { self == .left || self == .right }
    var before: Bool { self == .left || self == .up }
}

struct PaneCut: Equatable, Codable {
    let id: UUID
    let vertical: Bool
    var ratio: CGFloat

    init(vertical: Bool) {
        id = UUID()
        self.vertical = vertical
        ratio = 0.5
    }
}

// Leaf IDs follow their editors. Divider IDs and fractions belong to the positions.
indirect enum PaneTree: Equatable, Codable {
    case leaf(UUID)
    case split(PaneCut, PaneTree, PaneTree)

    var id: UUID {
        switch self {
        case .leaf(let id): id
        case .split(let cut, _, _): cut.id
        }
    }

    var leaves: [UUID] {
        switch self {
        case .leaf(let id): [id]
        case .split(_, let first, let last): first.leaves + last.leaves
        }
    }

    func contains(_ pane: UUID) -> Bool {
        switch self {
        case .leaf(let id): id == pane
        case .split(_, let first, let last): first.contains(pane) || last.contains(pane)
        }
    }

    func validate(ids: inout Set<UUID>, depth: Int = 1) -> Bool {
        guard depth <= PaneTab.limit, ids.insert(id).inserted else { return false }
        guard case let .split(cut, first, last) = self else { return true }
        return cut.ratio > 0 && cut.ratio < 1 && first.validate(ids: &ids, depth: depth + 1)
            && last.validate(ids: &ids, depth: depth + 1)
    }

    // Hidden floating panes retain their exact dock position in the underlying tree.
    func excluding(_ hidden: Set<UUID>) -> PaneTree? {
        guard !hidden.isEmpty else { return self }
        switch self {
        case .leaf(let id): return hidden.contains(id) ? nil : self
        case .split(let cut, let first, let last):
            let a = first.excluding(hidden)
            let b = last.excluding(hidden)
            guard let a, let b else { return a ?? b }
            return .split(cut, a, b)
        }
    }

    func replacing(_ target: UUID, with replacement: PaneTree) -> PaneTree {
        if id == target { return replacement }
        guard case let .split(cut, first, last) = self else { return self }
        return .split(cut, first.replacing(target, with: replacement), last.replacing(target, with: replacement))
    }

    func swapping(_ a: UUID, _ b: UUID) -> PaneTree {
        switch self {
        case .leaf(let id): id == a ? .leaf(b) : (id == b ? .leaf(a) : self)
        case .split(let cut, let first, let last): .split(cut, first.swapping(a, b), last.swapping(a, b))
        }
    }

    func resizing(_ divider: UUID, to ratio: CGFloat) -> PaneTree {
        guard case let .split(cut, first, last) = self else { return self }
        if cut.id == divider {
            var updated = cut
            updated.ratio = ratio
            return .split(updated, first, last)
        }
        return .split(cut, first.resizing(divider, to: ratio), last.resizing(divider, to: ratio))
    }

    // Three columns in a binary tree need a 1:2 split followed by 1:1.
    private func weight(vertical: Bool) -> CGFloat {
        guard case let .split(cut, first, last) = self, cut.vertical == vertical else { return 1 }
        return first.weight(vertical: vertical) + last.weight(vertical: vertical)
    }

    func balanced() -> PaneTree {
        guard case let .split(cut, first, last) = self else { return self }
        var next = cut
        let a = first.weight(vertical: cut.vertical)
        next.ratio = a / (a + last.weight(vertical: cut.vertical))
        return .split(next, first.balanced(), last.balanced())
    }

    struct Slot {
        let cut: PaneCut
        let before: Bool
        let sibling: PaneTree

        func inserting(_ pane: UUID, beside neighbor: PaneTree) -> PaneTree {
            before ? .split(cut, .leaf(pane), neighbor) : .split(cut, neighbor, .leaf(pane))
        }
    }

    func slot(of pane: UUID) -> Slot? {
        guard case let .split(cut, first, last) = self else { return nil }
        if first.id == pane { return Slot(cut: cut, before: true, sibling: last) }
        if last.id == pane { return Slot(cut: cut, before: false, sibling: first) }
        return first.slot(of: pane) ?? last.slot(of: pane)
    }

    func subtree(_ target: UUID) -> PaneTree? {
        if id == target { return self }
        guard case let .split(_, first, last) = self else { return nil }
        return first.subtree(target) ?? last.subtree(target)
    }
}
