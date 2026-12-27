import AppKit

@MainActor
func checkExplorerSettings(_ owner: WorkspaceWindow) {
    let settings = owner.panel.settings
    let originalPanes = owner.paneLayout
    func open() -> ExplorerSettings {
        owner.showSettings(nil)
        settings.explorer.performClick(nil)
        precondition(settings.explorer.title == "사이드바 배치" && settings.popover.isShown)
        let detail = settings.popover.contentViewController as! SettingsDetail
        return detail.body as! ExplorerSettings
    }

    func select(_ control: NSSegmentedControl, _ segment: Int) {
        control.selectedSegment = segment
        precondition(control.sendAction(control.action, to: control.target))
    }

    let view = open()
    precondition(view.explorer.selectedSegment == 1 && view.favorites.selectedSegment == 1)
    select(view.favorites, 0)
    precondition(owner.sidebarLayout.side(of: .favorites) == .left && !owner.isPanelVisible(.favorites))
    precondition(owner.isPanelVisible(.settings) && owner.isPanelVisible(.pins))
    let order = owner.sidebarLayout.icons(.left)
    select(view.favorites, 0)
    precondition(owner.sidebarLayout.icons(.left) == order)

    // Moving the visible explorer to the settings slot also dismisses its popover.
    select(view.explorer, 0)
    precondition(!settings.popover.isShown && owner.sidebarModes(.left) == [.pins])
    precondition(owner.sidebarModes(.right).isEmpty && owner.paneLayout == originalPanes)
    let reopened = open()
    precondition(reopened.explorer.selectedSegment == 0 && reopened.favorites.selectedSegment == 0)
    select(reopened.favorites, 1)
    let saved = SidebarLayoutModel.load()
    precondition(saved.side(of: .pins) == .left && saved.side(of: .favorites) == .right)
    precondition(!owner.isPanelVisible(.favorites) && owner.paneLayout == originalPanes)
    settings.dismissPopover()
    print("사이드바 설정에서 탐색기·즐겨찾기 좌우 이동과 열린 상태 유지 통과")
}
