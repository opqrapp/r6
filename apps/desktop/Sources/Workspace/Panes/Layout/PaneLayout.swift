import CoreGraphics
import Foundation

// A tab owns one split tree and one focus. Edits work on values and publish only after the
// destination has accepted the move. The empty layout is used before the first document opens.
struct PaneLayout: Equatable, Codable {
    static let tabLimit = 128
    private(set) var tabs: [PaneTab] = []
    private var selection: UUID?

    var activeTab: PaneTab? { tabs.first { $0.id == selection } }
    var activePane: UUID? { activeTab?.active }
    var panes: [UUID] { tabs.flatMap(\.panes) }

    var isValid: Bool {
        guard tabs.count <= Self.tabLimit, tabs.isEmpty ? selection == nil : activeTab != nil else { return false }
        var ids = Set<UUID>()
        return tabs.allSatisfy { $0.validate(ids: &ids) }
    }

    init() {}

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        tabs = try data.decode([PaneTab].self, forKey: .tabs)
        selection = try data.decodeIfPresent(UUID.self, forKey: .selection)
        guard isValid else {
            throw DecodingError.dataCorruptedError(forKey: .tabs, in: data, debugDescription: "Invalid pane layout")
        }
    }

    private func index(of pane: UUID) -> Int? { tabs.firstIndex { $0.tree.contains(pane) } }

    private func available(_ id: UUID) -> Bool {
        !tabs.contains { $0.id == id || $0.tree.subtree(id) != nil }
    }

    @discardableResult
    mutating func newTab(_ pane: UUID) -> Bool {
        guard tabs.count < Self.tabLimit, available(pane) else { return false }
        let tab = PaneTab(pane: pane)
        tabs.append(tab)
        selection = tab.id
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func selectTab(_ id: UUID) -> Bool {
        guard tabs.contains(where: { $0.id == id }) else { return false }
        selection = id
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func focus(_ pane: UUID) -> Bool {
        guard let index = index(of: pane) else { return false }
        tabs[index].activate(pane)
        selection = tabs[index].id
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func reorder(_ tab: UUID, to index: Int) -> Bool {
        guard let old = tabs.firstIndex(where: { $0.id == tab }), tabs.indices.contains(index) else { return false }
        let moving = tabs.remove(at: old)
        tabs.insert(moving, at: index)
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func split(_ pane: UUID, adding other: UUID, toward direction: PaneDirection,
                        in bounds: CGRect) -> Bool {
        guard available(other), let index = index(of: pane) else { return false }
        var tab = tabs[index]
        guard tab.insert(other, beside: pane, toward: direction, in: bounds) else { return false }
        tabs[index] = tab
        selection = tab.id
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func swap(_ pane: UUID, with other: UUID) -> Bool {
        guard pane != other, let index = index(of: pane), tabs[index].tree.contains(other) else { return false }
        tabs[index].swap(pane, with: other)
        selection = tabs[index].id
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func move(_ pane: UUID, beside target: UUID, toward direction: PaneDirection,
                       in bounds: CGRect) -> Bool {
        guard pane != target, let source = index(of: pane) else { return false }
        var candidate = self
        let leavingTab = !tabs[source].tree.contains(target)
        let stay = leavingTab && tabs[source].panes.count > 1 && tabs[source].id == selection
        guard candidate.close(pane), candidate.split(target, adding: pane, toward: direction, in: bounds) else {
            return false
        }
        if stay { candidate.selection = selection }
        self = candidate
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func send(_ pane: UUID, to tab: UUID, in bounds: CGRect) -> Bool {
        guard let target = tabs.first(where: { $0.id == tab }), !target.tree.contains(pane) else { return false }
        return move(pane, beside: target.active, toward: .right, in: bounds) ||
            move(pane, beside: target.active, toward: .down, in: bounds)
    }

    @discardableResult
    mutating func detach(_ pane: UUID) -> Bool {
        guard let source = index(of: pane), tabs[source].panes.count > 1 else { return false }
        var candidate = self
        guard candidate.close(pane), candidate.newTab(pane) else { return false }
        self = candidate
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func toggleZoom(_ pane: UUID) -> Bool {
        guard focus(pane), let index = index(of: pane) else { return false }
        tabs[index].zoomed = tabs[index].zoomed == nil ? pane : nil
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func balance() -> Bool {
        guard let index = tabs.firstIndex(where: { $0.id == selection }) else { return false }
        tabs[index].tree = tabs[index].tree.balanced()
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func resize(_ divider: UUID, at point: CGPoint, in bounds: CGRect) -> Bool {
        guard point.x.isFinite, point.y.isFinite, let index = tabs.firstIndex(where: { $0.id == selection }),
              let line = geometry(in: bounds).dividers.first(where: { $0.id == divider }) else { return false }
        tabs[index].tree = tabs[index].tree.resizing(divider, to: line.ratio(at: point))
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func toggleFloat(_ pane: UUID, in bounds: CGRect) -> Bool {
        guard let index = index(of: pane), !bounds.isEmpty else { return false }
        var tab = tabs[index]
        guard tab.toggleFloat(pane, in: bounds) else {
            // The original slot may no longer fit after a resize. Try another axis
            // alongside a visible neighbor, and keep the editor in a new tab as a last resort.
            guard tabs[index].floating[pane] != nil else { return false }
            let visible = tabs[index].tiled
            let neighbor = visible.contains(tab.active) ? tab.active : visible.leaves[0]
            return move(pane, beside: neighbor, toward: .right, in: bounds)
                || move(pane, beside: neighbor, toward: .down, in: bounds)
                || detach(pane)
        }
        tabs[index] = tab
        selection = tab.id
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func setFloatingFrame(_ pane: UUID, frame: CGRect, in bounds: CGRect) -> Bool {
        guard let index = index(of: pane), tabs[index].setFloatingFrame(pane, frame: frame, in: bounds) else {
            return false
        }
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func minimize(_ pane: UUID) -> Bool {
        guard let index = index(of: pane), tabs[index].minimize(pane) else { return false }
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func close(_ pane: UUID) -> Bool {
        guard let index = index(of: pane) else { return false }
        if tabs[index].panes.count == 1 { return closeTab(tabs[index].id) }
        tabs[index].remove(pane)
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func closeTab(_ tab: UUID) -> Bool {
        guard let index = tabs.firstIndex(where: { $0.id == tab }) else { return false }
        tabs.remove(at: index)
        if selection == tab {
            selection = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
        }
        assert(isValid)
        return true
    }

    @discardableResult
    mutating func restore(_ pane: UUID, from previous: PaneLayout, in bounds: CGRect) -> Bool {
        guard available(pane), let prior = previous.index(of: pane) else { return false }
        let old = previous.tabs[prior]
        if old.panes.count == 1 { return restoreTab(old.id, from: previous) }
        guard let index = tabs.firstIndex(where: { $0.id == old.id }) else { return newTab(pane) }
        var tab = tabs[index]
        var afterClose = old
        afterClose.remove(pane)
        if tab == afterClose && old.tiled.fits(in: bounds) {
            // Closing the last docked pane automatically docks a floating sibling.
            // Undo that side effect too, unless the user has since rearranged the tab.
            tab = old
            tab.activate(pane)
        } else if !tab.restore(pane, from: old, in: bounds) {
            return newTab(pane)
        }
        var candidate = self
        candidate.tabs[index] = tab
        candidate.selection = tab.id
        guard candidate.isValid else { return newTab(pane) }
        self = candidate
        return true
    }

    @discardableResult
    mutating func restoreTab(_ tab: UUID, from previous: PaneLayout, at destination: Int? = nil) -> Bool {
        guard tabs.count < Self.tabLimit, let index = previous.tabs.firstIndex(where: { $0.id == tab }) else {
            return false
        }
        let insertion = destination ?? min(index, tabs.count)
        guard (0...tabs.count).contains(insertion) else { return false }
        var candidate = self
        candidate.tabs.insert(previous.tabs[index], at: insertion)
        candidate.selection = tab
        guard candidate.isValid else { return false }
        self = candidate
        return true
    }
}
