import CoreGraphics
import Foundation

extension PaneLayout {
    /// Reopen a closed tab at its old index. If the pane disappeared, restore its
    /// divider when possible, otherwise fall back to the current pane.
    mutating func restoreTab(_ tab: UUID, from prior: PaneLayout, in bounds: CGRect) -> Bool {
        guard let original = prior.group(for: tab), let index = original.tabs.firstIndex(where: { $0.id == tab })
        else { return false }
        if let target = group(original.id) {
            return newTab(tab, in: target.id, at: min(index, target.tabs.count))
        }
        guard let tree, let slot = prior.tree?.slot(of: original.id) else { return newTab(tab) }
        let sibling = tree.subtree(slot.sibling.id) ?? slot.sibling.leaves.first(where: tree.contains).map(PaneTree.leaf)
        guard let sibling else { return newTab(tab) }
        let restored = tree.replacing(sibling.id, with: slot.inserting(original.id, beside: sibling))
        let group = PaneGroup(id: original.id, tab: tab)
        let ordered = restored.leaves.compactMap { $0 == original.id ? group : self.group($0) }
        let zoom = prior.zoomed == original.id ? original.id : nil
        guard restored.fits(in: bounds),
              let layout = PaneLayout(tree: restored, groups: ordered, activePane: original.id, zoomed: zoom)
        else { return newTab(tab) }
        self = layout
        return true
    }

    /// Detached windows share a launch archive. Keep each window's split ratios.
    mutating func appendWindow(_ other: PaneLayout) -> Bool {
        guard let next = other.tree else { return true }
        guard let tree, let activePane else {
            self = other
            return true
        }
        let combined = PaneTree.split(PaneCut(vertical: true), tree, next)
        guard let merged = PaneLayout(tree: combined, groups: groups + other.groups,
                                      activePane: activePane, zoomed: zoomed) else { return false }
        self = merged
        return true
    }
}

/// Version 1 stored a separate split tree per tab. Its leaf IDs already identify
/// editor locations, so they become tab IDs, with new IDs for the pane groups.
struct LegacyPaneLayout: Decodable {
    struct Tab: Decodable {
        let id: UUID
        let tree: PaneTree
        let active: UUID
        let zoomed: UUID?
    }

    let tabs: [Tab]
    let selection: UUID
    let previewTabID: UUID?

    func migrate(documents: [UUID: String]) -> PaneLayout? {
        guard tabs.count <= PaneLayout.tabLimit, let current = tabs.first(where: { $0.id == selection }) else {
            return nil
        }
        var ids = Set<UUID>()
        var locations = Set<UUID>()
        for tab in tabs {
            guard ids.insert(tab.id).inserted, tab.tree.validate(ids: &ids),
                  tab.tree.leaves.count <= PaneLayout.paneLimit, tab.tree.contains(tab.active),
                  tab.zoomed == nil || tab.zoomed == tab.active else { return nil }
            locations.formUnion(tab.tree.leaves)
        }
        guard Set(documents.keys) == locations else { return nil }

        // The active editor wins against another view of the same document, even
        // when that view is earlier in tree order.
        guard let selected = documents[current.active] else { return nil }
        var seen: Set = [selected]
        var tree = current.tree
        var groups = [PaneGroup]()
        for tab in current.tree.leaves {
            guard let document = documents[tab] else { return nil }
            if tab != current.active && !seen.insert(document).inserted {
                guard let slot = tree.slot(of: tab) else { return nil }
                tree = tree.replacing(slot.cut.id, with: slot.sibling)
                continue
            }
            let group = PaneGroup(tab: tab, preview: previewTabID == selection && current.tree.leaves.count == 1)
            groups.append(group)
            tree = tree.replacing(tab, with: .leaf(group.id))
        }
        guard let index = groups.firstIndex(where: { $0.active == current.active }) else { return nil }
        let active = groups[index].id
        let zoom = current.zoomed != nil && groups.count > 1 ? active : nil
        // Old tabs could each hold many documents. Keep the active split
        // intact and fill only the remaining slots in original tab order.
        for old in tabs where old.id != selection {
            for tab in old.tree.leaves {
                if seen.count == PaneLayout.tabLimit { break }
                guard let document = documents[tab], seen.insert(document).inserted else { continue }
                let preview = old.id == previewTabID && old.tree.leaves.count == 1
                groups[index].insert(tab, preview: preview, at: groups[index].tabs.count)
            }
        }
        groups[index].select(current.active)
        groups[index].restoreLegacyOpenOrder()
        return PaneLayout(tree: tree, groups: groups, activePane: active, zoomed: zoom)
    }
}
