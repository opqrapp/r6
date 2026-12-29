import AppKit

/// One window owns two independent columns. Hiding or shrinking a window never
/// changes the saved stack. Only an explicit move or divider edit saves a layout.
@MainActor
final class SidebarDock {
    unowned let owner: WorkspaceWindow
    let left = SidebarColumn(frame: NSRect(x: 0, y: 0, width: 232, height: 600))
    weak var leftItem: NSSplitViewItem?
    private var observations: [NSKeyValueObservation] = []
    private(set) var model: SidebarLayoutModel
    private var collapsed = Set<SidebarSide>()
    private var last: SidebarMode = .pins
    private var showing: [SidebarSide: [SidebarMode]] = [.right: [.pins]]
    private var applying = false
    private var searchReturn: (() -> Void)?
    private(set) var temporarilyRevealed = false

    init(owner: WorkspaceWindow) {
        self.owner = owner
        #if !R6_RELEASE
        if owner.store.findExampleTitles != nil {
            model = SidebarLayoutModel()
            model.move(.search, to: .icons(.left, index: 0), reveal: false)
            return
        }
        #endif
        model = SidebarLayoutModel.load(hasFavorites: !owner.navigation.pins.isEmpty)
    }

    private func saveLayout() {
        #if !R6_RELEASE
        if owner.store.findExampleTitles != nil { return }
        #endif
        model.save()
    }

    func inherit(from source: SidebarDock) {
        model = source.model
        collapsed = source.collapsed
        last = source.last
    }

    func column(_ side: SidebarSide) -> SidebarColumn {
        side == .left ? left : owner.panel
    }

    private func item(_ side: SidebarSide) -> NSSplitViewItem? {
        side == .left ? leftItem : owner.sidebarItem
    }

    func connect() {
        left.controller = owner
        for side in SidebarSide.allCases {
            guard let item = item(side) else { continue }
            observations.append(item.observe(\.isCollapsed) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    guard let self, !self.applying else { return }
                    // The native divider also supports collapsing a column.
                    if self.item(side)?.isCollapsed == true { self.collapsed.insert(side) }
                    else { self.collapsed.remove(side) }
                    self.apply()
                }
            })
        }
        owner.window?.contentView?.layoutSubtreeIfNeeded()
        apply()
    }

    func modes(_ side: SidebarSide) -> [SidebarMode] { showing[side] ?? [] }

    func focus(_ mode: SidebarMode) {
        last = mode
        model.focus(mode)
    }

    func show(_ mode: SidebarMode) {
        let side = model.side(of: mode)
        if mode == .search, !owner.isPanelVisible(mode) {
            temporarilyRevealed = modes(side).isEmpty
            searchReturn = restorer(for: mode)
        }
        model.show(mode)
        collapsed.remove(side)
        focus(mode)
        apply()
    }

    func hide(_ mode: SidebarMode) {
        guard owner.isPanelVisible(mode) else { return }
        model.hide(mode)
        last = mode
        apply()
    }

    func toggle() {
        if owner.anySidebarVisible {
            collapsed = Set(SidebarSide.allCases)
        } else {
            collapsed.removeAll()
            if SidebarSide.allCases.allSatisfy({ model.visible($0).isEmpty }) {
                model.show(last)
            }
        }
        apply()
    }

    func restorer(for mode: SidebarMode) -> () -> Void {
        guard !owner.isPanelVisible(mode) else { return {} }
        let side = model.side(of: mode)
        let previous = model
        var expected = model
        expected.show(mode)
        let folded = collapsed.contains(side)
        let priorFocus = last
        return { [weak self] in
            guard let self, model.side(of: mode) == side, model.icons(side) == previous.icons(side) else { return }
            guard model.visible(side) == expected.visible(side) else {
                hide(mode)
                return
            }
            model.restore(side, from: previous)
            if folded { collapsed.insert(side) }
            last = priorFocus
            apply()
        }
    }

    func endSearch() {
        if let searchReturn { searchReturn() }
        else { hide(.search) }
        clearSearchReturn()
    }

    private func clearSearchReturn() {
        temporarilyRevealed = false
        searchReturn = nil
    }

    func resize(_ side: SidebarSide, heights: [CGFloat]) {
        guard heights.count == modes(side).count, heights.count > 1 else { return }
        model.resize(side, weights: heights)
        saveLayout()
        if model.side(of: .search) == side { clearSearchReturn() }
    }

    func move(_ mode: SidebarMode, to placement: SidebarPlacement) {
        guard owner.canPlacePanel(mode, at: placement) else { return }
        let source = model.side(of: mode)
        let wasVisible = owner.isPanelVisible(mode)
        let restoreFocus = movingFocus(in: mode)
        var reveal = true
        if case .icons(let side, _) = placement {
            reveal = wasVisible && source != side
        }
        model.move(mode, to: placement, reveal: wasVisible)
        let target = model.side(of: mode)
        if reveal {
            collapsed.remove(target)
            focus(mode)
        }
        let searchSide = model.side(of: .search)
        if source == searchSide || target == searchSide { clearSearchReturn() }
        apply()
        if source != target && owner.isPanelVisible(mode) { restoreFocus?() }
        saveLayout()
    }

    // Moving a view to the opposite column ends AppKit's field editing session.
    private func movingFocus(in mode: SidebarMode) -> (() -> Void)? {
        guard let window = owner.window, let responder = window.firstResponder as? NSView,
              let view = owner.panel.content(mode),
              responder === view || responder.isDescendant(of: view) else { return nil }
        let text = responder as? NSTextView
        let range = text?.selectedRange()
        let control = text?.isFieldEditor == true ? text?.delegate as? NSControl : nil
        let target: NSView = control ?? responder
        return {
            guard target.window === window, window.makeFirstResponder(target),
                  let input = window.firstResponder as? NSTextView, let range,
                  NSMaxRange(range) <= input.string.utf16.count else { return }
            input.setSelectedRange(range)
        }
    }

    func restore(_ side: SidebarSide) {
        guard model.canRestore(side) else { return }
        model.restore(side)
        if let mode = model.preferred(side) { last = mode }
        if model.side(of: .search) == side { clearSearchReturn() }
        apply()
        saveLayout()
    }

    private func availableModes() -> [SidebarSide: [SidebarMode]] {
        var visible: [SidebarSide: [SidebarMode]] = [:]
        let height = owner.detail.bounds.height
        for side in SidebarSide.allCases where !collapsed.contains(side) {
            let modes = model.visible(side)
            if height > 0, modes.count > 1, height < SidebarColumn.requiredHeight(modes),
               let preferred = model.preferred(side) {
                visible[side] = [preferred]
            } else {
                visible[side] = modes
            }
        }
        let width = owner.window?.contentView?.bounds.width ?? 0
        if width < 320 + 2 * (SidebarColumn.minimumWidth + 1),
           visible[.left]?.isEmpty == false && visible[.right]?.isEmpty == false {
            visible[model.side(of: last) == .right ? .left : .right] = []
        }
        return visible
    }

    func windowResized() {
        guard !observations.isEmpty, !applying, availableModes() != showing else { return }
        apply()
    }

    private func apply() {
        guard !applying else { return }
        applying = true
        defer { applying = false }
        let before = Set(showing.values.joined())
        showing = availableModes()
        let after = Set(showing.values.joined())
        // A small window can temporarily hide a search without closing it.
        let searchSide = model.side(of: .search)
        if collapsed.contains(searchSide) || !model.visible(searchSide).contains(.search) {
            clearSearchReturn()
        }

        // First free the space needed by the opposite column in a small window.
        for side in SidebarSide.allCases where modes(side).isEmpty {
            if item(side)?.isCollapsed == false { item(side)?.isCollapsed = true }
        }
        for side in SidebarSide.allCases where !modes(side).isEmpty {
            if item(side)?.isCollapsed == true { item(side)?.isCollapsed = false }
        }
        for mode in before.subtracting(after) { owner.panel.updateVisibility(mode, visible: false) }
        for side in SidebarSide.allCases {
            column(side).display(modes(side), on: side, owner: owner)
        }
        for mode in after.subtracting(before) { owner.panel.updateVisibility(mode, visible: true) }
        owner.panel.render()
        owner.detail.updateSidebarInsets(for: owner)
        owner.window?.contentView?.layoutSubtreeIfNeeded()
    }
}
