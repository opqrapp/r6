import Foundation

/// Identifies one document view. Moving it between panes preserves the editor.
struct PaneTab: Equatable, Codable {
    let id: UUID
}

/// A leaf always has a selection. Only its own preview can be replaced by navigation.
struct PaneGroup: Equatable, Codable {
    let id: UUID
    private(set) var tabs: [PaneTab]
    private(set) var active: UUID
    private(set) var previewTabID: UUID?

    init(id: UUID = UUID(), tab: UUID, preview: Bool = false) {
        self.id = id
        tabs = [PaneTab(id: tab)]
        active = tab
        if preview { previewTabID = tab }
    }

    func contains(_ tab: UUID) -> Bool { tabs.contains { $0.id == tab } }

    func validate(ids: inout Set<UUID>) -> Bool {
        guard contains(active), previewTabID.map(contains) ?? true else { return false }
        return tabs.allSatisfy { ids.insert($0.id).inserted }
    }

    mutating func select(_ tab: UUID) {
        assert(contains(tab))
        active = tab
    }

    mutating func keepPreview() { previewTabID = nil }

    mutating func insert(_ tab: UUID, preview: Bool, at index: Int) {
        assert(!contains(tab) && (!preview || previewTabID == nil))
        tabs.insert(PaneTab(id: tab), at: index)
        active = tab
        if preview { previewTabID = tab }
    }

    mutating func replacePreview(with tab: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == previewTabID }) else {
            preconditionFailure("Missing preview tab")
        }
        tabs[index] = PaneTab(id: tab)
        active = tab
        previewTabID = tab
    }

    mutating func reorder(_ tab: UUID, to index: Int) -> Bool {
        guard let old = tabs.firstIndex(where: { $0.id == tab }), tabs.indices.contains(index) else { return false }
        let moving = tabs.remove(at: old)
        tabs.insert(moving, at: index)
        return true
    }

    mutating func remove(_ tab: UUID) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == tab }) else {
            preconditionFailure("Cannot leave an empty pane")
        }
        tabs.remove(at: index)
        if previewTabID == tab { previewTabID = nil }
        if active == tab { active = tabs[min(index, tabs.count - 1)].id }
    }
}
