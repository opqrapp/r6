import CoreGraphics
import Foundation

/// One split tree per window. Groups follow the tree's leaf order. Pane, tab and
/// divider identities never overlap. An empty window has no tree or selection.
struct PaneLayout: Equatable, Codable {
    static let tabLimit = 128
    static let paneLimit = 64
    private(set) var tree: PaneTree?
    private(set) var activePane: UUID?
    private(set) var zoomed: UUID?
    private(set) var groups: [PaneGroup] = []

    var tabs: [PaneTab] { groups.flatMap(\.tabs) }
    var tabIDs: [UUID] { tabs.map(\.id) }
    var activeGroup: PaneGroup? { activePane.flatMap { group($0) } }
    var activeTab: PaneTab? { activeGroup.map { PaneTab(id: $0.active) } }
    var previewTabID: UUID? { activeGroup?.previewTabID }

    func group(_ pane: UUID) -> PaneGroup? { groups.first { $0.id == pane } }
    func group(for tab: UUID) -> PaneGroup? { groups.first { $0.contains(tab) } }

    var isValid: Bool {
        guard let tree else { return groups.isEmpty && activePane == nil && zoomed == nil }
        var ids = Set<UUID>()
        guard groups.count <= Self.paneLimit, tabs.count <= Self.tabLimit,
              activeGroup != nil, zoomed == nil || zoomed == activePane,
              tree.validate(ids: &ids), tree.leaves == groups.map(\.id) else { return false }
        return groups.allSatisfy { $0.validate(ids: &ids) }
    }

    init() {}

    init?(tree: PaneTree, groups: [PaneGroup], activePane: UUID, zoomed: UUID? = nil) {
        self.tree = tree
        self.groups = groups
        self.activePane = activePane
        self.zoomed = zoomed
        guard isValid else { return nil }
    }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        tree = try data.decodeIfPresent(PaneTree.self, forKey: .tree)
        activePane = try data.decodeIfPresent(UUID.self, forKey: .activePane)
        zoomed = try data.decodeIfPresent(UUID.self, forKey: .zoomed)
        groups = try data.decode([PaneGroup].self, forKey: .groups)
        guard isValid else {
            throw DecodingError.dataCorruptedError(forKey: .groups, in: data, debugDescription: "Invalid pane layout")
        }
    }

    private func available(_ tab: UUID) -> Bool {
        tabs.count < Self.tabLimit && group(for: tab) == nil && tree?.subtree(tab) == nil
    }

    @discardableResult
    mutating func newTab(_ id: UUID, preview: Bool = false, in pane: UUID? = nil, at index: Int? = nil) -> Bool {
        guard available(id) else { return false }
        if let target = pane ?? activePane {
            guard let i = groups.firstIndex(where: { $0.id == target }),
                  !preview || groups[i].previewTabID == nil else { return false }
            let position = index ?? groups[i].tabs.count
            guard (0...groups[i].tabs.count).contains(position) else { return false }
            groups[i].insert(id, preview: preview, at: position)
            focus(target)
        } else {
            guard index == nil || index == 0 else { return false }
            let first = PaneGroup(tab: id, preview: preview)
            groups = [first]
            tree = .leaf(first.id)
            activePane = first.id
        }
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func selectPreview() -> Bool {
        let tab = UUID()
        guard let index = groups.firstIndex(where: { $0.id == activePane }), previewTabID != nil else {
            return newTab(tab, preview: true)
        }
        groups[index].replacePreview(with: tab)
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func keepTab(_ tab: UUID) -> Bool {
        guard let i = groups.firstIndex(where: { $0.previewTabID == tab }) else { return false }
        groups[i].keepPreview()
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func selectTab(_ tab: UUID) -> Bool {
        guard let i = groups.firstIndex(where: { $0.contains(tab) }) else { return false }
        groups[i].select(tab)
        return focus(groups[i].id)
    }

    @discardableResult
    mutating func focus(_ pane: UUID) -> Bool {
        guard group(pane) != nil else { return false }
        if activePane != pane { zoomed = nil }
        activePane = pane
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func reorder(_ tab: UUID, to index: Int) -> Bool {
        guard let i = groups.firstIndex(where: { $0.contains(tab) }) else { return false }
        let moved = groups[i].reorder(tab, to: index)
        assert(isValid)
        return moved
    }

    @discardableResult
    mutating func closeTab(_ tab: UUID) -> Bool {
        guard let i = groups.firstIndex(where: { $0.contains(tab) }) else { return false }
        if groups[i].tabs.count == 1 { removeGroup(at: i) }
        else { groups[i].remove(tab) }
        assert(isValid)
        return true
    }

    private mutating func removeGroup(at index: Int) {
        let removed = groups.remove(at: index)
        guard let slot = tree?.slot(of: removed.id) else {
            assert(groups.isEmpty)
            self = PaneLayout()
            return
        }
        tree = tree?.replacing(slot.cut.id, with: slot.sibling)
        if removed.id == activePane { activePane = slot.sibling.leaves.first }
        if removed.id == zoomed || groups.count == 1 { zoomed = nil }
        assert(isValid)
    }

    @discardableResult
    mutating func moveTab(_ tab: UUID, to pane: UUID, at index: Int? = nil) -> Bool {
        guard let source = group(for: tab) else { return false }
        if source.id == pane { return reorder(tab, to: index ?? (source.tabs.count - 1)) }
        var next = self
        guard next.closeTab(tab), next.newTab(tab, in: pane, at: index) else { return false }
        self = next
        return true
    }

    @discardableResult
    mutating func splitTab(_ tab: UUID, beside pane: UUID, toward direction: PaneDirection,
                           in bounds: CGRect) -> Bool {
        var next = self
        guard next.closeTab(tab), next.split(pane, adding: tab, toward: direction, in: bounds) else { return false }
        self = next
        return true
    }

    @discardableResult
    mutating func split(_ pane: UUID, adding tab: UUID, toward direction: PaneDirection, in bounds: CGRect) -> Bool {
        guard available(tab) else { return false }
        return insert(PaneGroup(tab: tab), beside: pane, toward: direction, in: bounds)
    }

    private mutating func insert(_ group: PaneGroup, beside pane: UUID, toward direction: PaneDirection,
                                 in bounds: CGRect) -> Bool {
        guard let tree, groups.count < Self.paneLimit, tree.fits(in: bounds),
              let index = groups.firstIndex(where: { $0.id == pane }) else { return false }
        let cut = PaneCut(vertical: direction.verticalDivider)
        let branch = PaneTree.Slot(cut: cut, before: direction.before, sibling: .leaf(pane))
        let replacement = branch.inserting(group.id, beside: branch.sibling)
        guard let available = geometry(in: bounds, ignoringZoom: true).frames[pane],
              replacement.fits(in: available) else { return false }
        self.tree = tree.replacing(pane, with: replacement)
        groups.insert(group, at: direction.before ? index : groups.index(after: index))
        return focus(group.id)
    }

    @discardableResult
    mutating func move(_ pane: UUID, beside target: UUID, toward direction: PaneDirection, in bounds: CGRect) -> Bool {
        guard pane != target, let index = groups.firstIndex(where: { $0.id == pane }) else { return false }
        var next = self
        next.removeGroup(at: index)
        guard next.insert(groups[index], beside: target, toward: direction, in: bounds) else { return false }
        self = next
        return true
    }

    @discardableResult
    mutating func swap(_ pane: UUID, with other: UUID) -> Bool {
        guard pane != other, let a = groups.firstIndex(where: { $0.id == pane }),
              let b = groups.firstIndex(where: { $0.id == other }) else { return false }
        tree = tree?.swapping(pane, other)
        groups.swapAt(a, b)
        zoomed = nil
        return focus(pane)
    }

    @discardableResult
    mutating func toggleZoom(_ pane: UUID) -> Bool {
        guard groups.count > 1, focus(pane) else { return false }
        zoomed = zoomed == pane ? nil : pane
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func balance() -> Bool {
        guard let tree else { return false }
        self.tree = tree.balanced()
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func resize(_ divider: UUID, at point: CGPoint, in bounds: CGRect) -> Bool {
        guard point.x.isFinite, point.y.isFinite,
              let line = geometry(in: bounds).dividers.first(where: { $0.id == divider }) else { return false }
        tree = tree?.resizing(divider, to: line.ratio(at: point))
        assert(isValid)
        return true
    }
}
