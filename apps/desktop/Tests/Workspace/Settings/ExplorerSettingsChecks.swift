import AppKit

@MainActor
func checkExplorerSettings() {
    let suite = "r6.explorer.settings." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let panes = ExplorerPanes(name: "개인", defaults: defaults)
    panes.update([], current: nil)
    let view = ExplorerSettings(explorer: panes)
    precondition(view.top.selectedSegment == 0 && view.workspace.state == .on && view.pins.state == .off)

    view.top.selectedSegment = 1
    for _ in 0..<2 {
        precondition(view.top.sendAction(view.top.action, to: view.top.target))
        precondition(panes.pinHeader.isFirst && !panes.treeHeader.isFirst)
    }
    view.pins.performClick(nil)
    view.workspace.performClick(nil)
    panes.layoutSubtreeIfNeeded()
    precondition(panes.tree.isHidden && !panes.hint.isHidden)
    precondition(panes.pinHeader.frame.minY == 0 && panes.treeHeader.frame.minY > 0)

    let restored = ExplorerPanes(name: "복원", defaults: defaults)
    restored.update([], current: nil)
    let saved = ExplorerSettings(explorer: restored)
    precondition(saved.top.selectedSegment == 1 && saved.workspace.state == .off && saved.pins.state == .on)
    restored.pinHeader.onMove?()
    restored.treeHeader.performClick(nil)
    restored.pinHeader.performClick(nil)
    let reopened = ExplorerSettings(explorer: restored)
    precondition(reopened.top.selectedSegment == 0 && reopened.workspace.state == .on && reopened.pins.state == .off)
    print("탐색기 설정의 영역 순서·펼침 변경과 복원 통과")
}
