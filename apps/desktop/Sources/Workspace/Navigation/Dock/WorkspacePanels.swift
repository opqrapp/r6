import AppKit

extension WorkspaceWindow {
    var sidebarLayout: SidebarLayoutModel { dock.model }
    var anySidebarVisible: Bool { SidebarSide.allCases.contains { !dock.modes($0).isEmpty } }
    var temporarilyRevealed: Bool { dock.temporarilyRevealed }

    func sidebarModes(_ side: SidebarSide) -> [SidebarMode] { dock.modes(side) }

    func isPanelVisible(_ mode: SidebarMode) -> Bool {
        dock.modes(sidebarLayout.side(of: mode)).contains(mode)
    }

    func panelHost(_ mode: SidebarMode) -> NSView {
        dock.column(sidebarLayout.side(of: mode))
    }

    func panelFrame(_ mode: SidebarMode) -> CGRect {
        dock.column(sidebarLayout.side(of: mode)).frameInWindow(mode)
    }

    func sidebarFrame(_ side: SidebarSide) -> CGRect {
        let column = dock.column(side)
        if !dock.modes(side).isEmpty { return column.convert(column.bounds, to: nil) }
        guard let root = window?.contentView else { return .zero }
        let content = detail.convert(detail.bounds, to: nil)
        let width = max(SidebarColumn.minimumWidth, min(400, root.bounds.width * 0.235))
        return CGRect(x: side == .left ? 0 : root.bounds.width - width, y: content.minY,
                      width: width, height: content.height)
    }

    func selectPanel(_ mode: SidebarMode) {
        if mode == .search, panel.search.input.hasMarkedText() {
            // The on/off button already changed state. Leave the composition intact.
            rail.search.showSelection(isPanelVisible(mode))
            return
        }
        if isPanelVisible(mode) { hidePanel(mode); return }
        if mode == .search { quickMove(nil); return }
        editor?.finishComposition()
        window?.makeFirstResponder(editor)
        showPanel(mode)
    }

    func showPanel(_ mode: SidebarMode) { dock.show(mode) }

    func hidePanel(_ mode: SidebarMode) {
        guard isPanelVisible(mode) else { return }
        // Closing a group can hide a focused sibling.
        let host = panelHost(mode)
        let responder = window?.firstResponder as? NSView
        let returnFocus = responder === host || responder?.isDescendant(of: host) == true
        dock.hide(mode)
        // Closing a temporary search preview can change which editor is active.
        if returnFocus { window?.makeFirstResponder(editor) }
    }

    func panelRestorer(for mode: SidebarMode) -> () -> Void { dock.restorer(for: mode) }

    func canPlacePanel(_ mode: SidebarMode, at placement: SidebarPlacement) -> Bool {
        guard window?.attachedSheet == nil else { return false }
        var next = sidebarLayout
        switch placement {
        case .split(let target, _):
            guard mode != target, isPanelVisible(target) else { return false }
            let side = next.side(of: target)
            next.move(mode, to: placement)
            guard next.visible(side).contains(mode), next.visible(side).contains(target),
                  SidebarColumn.requiredHeight(next.visible(side)) <= sidebarFrame(side).height else { return false }
            return next.visible(side) != sidebarLayout.visible(side)
        case .full(let side):
            return !isPanelVisible(mode) || next.visible(side) != [mode]
        case .icons(let side, _):
            next.move(mode, to: placement, reveal: false)
            return next.icons(side) != sidebarLayout.icons(side)
        }
    }

    func movePanel(_ mode: SidebarMode, to placement: SidebarPlacement) {
        dock.move(mode, to: placement)
    }

    func restorePanels(_ side: SidebarSide) { dock.restore(side) }

    func windowDidResize(_ notification: Notification) {
        if sidebarItem != nil { dock.windowResized() }
    }
}
