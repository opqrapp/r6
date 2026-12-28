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
    // Each live tab occurs once, independent of selection and visual order.
    private var openOrder: [UUID] = []
    var lastOpened: UUID { openOrder.last ?? active }

    init(id: UUID = UUID(), tab: UUID, preview: Bool = false) {
        self.id = id
        tabs = [PaneTab(id: tab)]
        active = tab
        openOrder = [tab]
        if preview { previewTabID = tab }
    }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        id = try data.decode(UUID.self, forKey: .id)
        tabs = try data.decode([PaneTab].self, forKey: .tabs)
        active = try data.decode(UUID.self, forKey: .active)
        previewTabID = try data.decodeIfPresent(UUID.self, forKey: .previewTabID)
        if let order = try data.decodeIfPresent([UUID].self, forKey: .openOrder) {
            openOrder = order
        } else {
            restoreLegacyOpenOrder()
        }
    }

    mutating func restoreLegacyOpenOrder() {
        openOrder = tabs.map(\.id).filter { $0 != active }
        openOrder.append(active)
    }

    func contains(_ tab: UUID) -> Bool { tabs.contains { $0.id == tab } }

    func validate(ids: inout Set<UUID>) -> Bool {
        guard contains(active), previewTabID.map(contains) ?? true,
              openOrder.count == tabs.count, Set(openOrder) == Set(tabs.map(\.id)) else { return false }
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
        openOrder.append(tab)
        active = tab
        if preview { previewTabID = tab }
    }

    mutating func replacePreview(with tab: UUID) {
        guard let previous = previewTabID, let index = tabs.firstIndex(where: { $0.id == previous }) else {
            preconditionFailure("Missing preview tab")
        }
        openOrder.removeAll { $0 == previous }
        openOrder.append(tab)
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
        openOrder.removeAll { $0 == tab }
        if previewTabID == tab { previewTabID = nil }
        if active == tab { active = tabs[min(index, tabs.count - 1)].id }
    }
}
