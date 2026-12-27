import AppKit

@MainActor
func checkNavigationRail(_ controller: WorkspaceWindow) {
    let window = controller.window!
    let rail = controller.rail
    let panel = controller.panel
    let buttons = [rail.explorer, rail.search, rail.organizations, rail.comments, rail.settings]
    precondition(rail.subviews.filter { $0 is NSButton }.count == buttons.count)
    precondition(rail.organizations.image != nil && !rail.organizations.isEnabled)
    precondition(rail.settings.image != nil && rail.settings.isEnabled)
    precondition(rail.comments.image != nil && rail.comments.isEnabled)
    let highlight = rail.subviews.compactMap { $0 as? NSBox }.first { $0.boxType == .custom }!
    let selection = controller.editor!.selectedRange()
    func checkActive(_ active: NSButton?) {
        window.contentView?.layoutSubtreeIfNeeded()
        precondition(controller.sidebarItem?.isCollapsed == (active == nil))
        precondition(highlight.isHidden == (active == nil))
        if let active { precondition(highlight.frame == active.frame) }
        precondition(rail.comments.frame.minY > rail.organizations.frame.maxY)
        precondition(rail.settings.frame.minY > rail.comments.frame.maxY)
        precondition(rail.settings.frame.maxY == rail.bounds.maxY - 6)
        for button in buttons {
            precondition(button.state == (button === active ? .on : .off))
            precondition(!button.isHiddenOrHasHiddenAncestor && !button.visibleRect.isEmpty)
        }
    }

    checkActive(rail.explorer)
    let frames = buttons.map { $0.convert($0.bounds, to: nil) }
    precondition(frames[0].minY >= frames[1].maxY && frames[1].minY >= frames[2].maxY)
    precondition(panel.convert(panel.bounds, to: nil).maxX <= rail.convert(rail.bounds, to: nil).minX)
    let width = controller.detail.bounds.width
    rail.comments.performClick(nil)
    checkActive(rail.comments)
    let comments = controller.commentUI.panel
    precondition(comments.superview === panel && comments.frame == panel.bounds)
    precondition(panel.explorer.isHidden && panel.find.isHidden && panel.organizations.isHidden && panel.settings.isHidden)
    precondition(controller.detail.bounds.width == width && !comments.isHidden)
    controller.quickMove(nil)
    checkActive(rail.search)
    precondition(comments.isHidden)
    panel.cancel()
    checkActive(rail.comments)
    precondition(!comments.isHidden)
    rail.comments.performClick(nil)
    checkActive(nil)
    precondition(comments.isHidden && controller.detail.bounds.width > width)
    controller.toggleNavigation(nil)
    checkActive(rail.comments)
    precondition(!comments.isHidden && controller.detail.bounds.width == width)
    controller.sidebarItem?.isCollapsed = true
    checkActive(nil)
    precondition(comments.isHidden)
    rail.explorer.performClick(nil)
    checkActive(rail.explorer)
    precondition(comments.isHidden && !panel.explorer.isHidden)
    rail.explorer.performClick(nil)
    checkActive(nil)
    precondition(controller.detail.bounds.width > width)
    rail.explorer.performClick(nil)
    checkActive(rail.explorer)
    rail.search.performClick(nil)
    checkActive(rail.search)
    precondition(panel.isSearching && !panel.search.isHidden && panel.search.currentEditor() === panel.search.input)
    rail.search.performClick(nil)
    checkActive(nil)
    precondition(panel.search.isHidden && window.firstResponder === controller.editor)
    controller.quickMove(nil)
    checkActive(rail.search)
    rail.explorer.performClick(nil)
    checkActive(rail.explorer)
    precondition(panel.mode == .pins && panel.search.isHidden && !controller.temporarilyRevealed)
    rail.settings.performClick(nil)
    checkActive(rail.settings)
    precondition(!panel.settings.isHidden && panel.settings.frame == panel.bounds)
    precondition(panel.explorer.isHidden && panel.find.isHidden && panel.organizations.isHidden)
    precondition(window.firstResponder === controller.editor)
    let size = window.contentView!.bounds.size
    window.setContentSize(NSSize(width: size.width, height: size.height + 100))
    checkActive(rail.settings)
    window.setContentSize(size)
    rail.settings.performClick(nil)
    checkActive(nil)
    controller.showSettings(nil)
    controller.showSettings(nil)
    checkActive(rail.settings)
    precondition((window.firstResponder as? NSView)?.isDescendant(of: panel.settings) == true)
    controller.quickMove(nil)
    checkActive(rail.search)
    precondition(panel.settings.isHidden)
    panel.cancel()
    checkActive(rail.settings)
    rail.explorer.performClick(nil)
    checkActive(rail.explorer)
    precondition(panel.settings.isHidden && !panel.explorer.isHidden)
    precondition(!panel.tree.isHidden && controller.editor?.selectedRange() == selection)
}
