import Foundation

/// A wheel can move the visible range off the selected document without selecting another one.
struct PaneTabViewport: Equatable {
    private(set) var visible = 0..<0
    private(set) var total = 0
    private var leadingTab: UUID?
    private var hiddenSelection: UUID?

    mutating func layout(_ group: PaneGroup, count: Int, revealSelection: Bool = false) {
        assert(count > 0 && count <= group.tabs.count)
        guard let selected = group.tabs.firstIndex(where: { $0.id == group.active }) else {
            assertionFailure("A pane must have a selected tab")
            return
        }
        total = group.tabs.count
        let lastStart = total - count
        var start = max(0, min(selected - count / 2, lastStart))
        if let leadingTab, lastStart > 0 {
            // Keep the same first tab when a tab before it closes.
            let index = group.tabs.firstIndex { $0.id == leadingTab } ?? visible.lowerBound
            start = min(index, lastStart)
            if revealSelection || hiddenSelection != group.active {
                start = min(selected, max(start, selected - count + 1))
            }
            self.leadingTab = group.tabs[start].id
        } else {
            leadingTab = nil
        }
        visible = start..<(start + count)
        if visible.contains(selected) { hiddenSelection = nil }
        assert(visible.contains(selected) || hiddenSelection == group.active)
        assert(visible.lowerBound >= 0 && visible.upperBound <= total)
    }

    // Shift can remap a vertical wheel notch onto the horizontal axis.
    static func wheelDelta(x: CGFloat, y: CGFloat, shift: Bool) -> CGFloat {
        if abs(y) > abs(x) { return y }
        if shift && abs(x) > abs(y) { return x }
        return 0
    }

    mutating func scroll(in group: PaneGroup, forward: Bool) -> Bool {
        guard total == group.tabs.count, !visible.isEmpty else { return false }
        guard forward ? visible.upperBound < total : visible.lowerBound > 0 else { return false }
        let start = visible.lowerBound + (forward ? 1 : -1)
        visible = start..<(start + visible.count)
        leadingTab = group.tabs[start].id
        hiddenSelection = group.tabs[visible].contains { $0.id == group.active } ? nil : group.active
        assert(visible.lowerBound >= 0 && visible.upperBound <= total)
        return true
    }
}
