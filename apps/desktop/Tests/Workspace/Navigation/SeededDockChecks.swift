import AppKit

@MainActor
func checkSeededDock(_ seed: UInt64) throws {
    let defaults = UserDefaults.standard
    let key = SidebarLayoutModel.defaultsKey
    let saved = defaults.object(forKey: key)
    defer { defaults.set(saved, forKey: key) }
    SidebarLayoutModel().save()
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory, create: true)
    defer { clearNavigationHistory(store) }
    _ = try store.create(.document, name: "사이드바 \(seed)", parent: nil)
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    let window = owner.window!
    defer { window.close() }
    let editor = owner.editor!
    let panes = owner.paneLayout
    // A local workspace has no organization service.
    let tools = SidebarMode.allCases.filter { $0 != .organizations }
    var random = EditRandom(state: seed)
    let steps = 400
    for step in 1...steps {
        let mode = random.pick(tools)
        let side = random.pick(SidebarSide.allCases)
        let before = owner.sidebarLayout
        let visible = owner.sidebarModes(.left) + owner.sidebarModes(.right)
        let operation = random.pick(["select", "toggle", "size", "search", "icons", "full", "split", "restore"])
        let context = "seed=\(seed) step=\(step) \(operation) \(mode) \(side)"
        func move(_ placement: SidebarPlacement) {
            owner.movePanel(mode, to: placement)
            if owner.sidebarLayout != before {
                precondition(SidebarLayoutModel.load() == owner.sidebarLayout, context)
            }
        }
        switch operation {
        case "toggle":
            owner.toggleNavigation(nil)
            precondition(owner.anySidebarVisible == visible.isEmpty, context)
        case "size":
            window.setContentSize(CGSize(width: random.pick([630, 681, 682, 1100]),
                                         height: random.pick([340, 520, 790])))
            precondition(owner.sidebarLayout == before, context)
        case "search" where !visible.contains(.search):
            owner.quickMove(nil)
            precondition(owner.isPanelVisible(.search) && window.firstResponder === owner.panel.search.input, context)
            owner.panel.cancel()
            precondition(owner.sidebarLayout == before && window.firstResponder === editor, context)
            precondition(owner.sidebarModes(.left) + owner.sidebarModes(.right) == visible, context)
        case "icons":
            var expected = before.icons(side).filter { $0 != mode }
            let index = random.pick(Array(0...expected.count))
            expected.insert(mode, at: index)
            move(.icons(side, index: index))
            precondition(owner.sidebarLayout.icons(side) == expected, context)
            if side == before.side(of: mode) {
                precondition(owner.sidebarLayout.visible(side) == before.visible(side), context)
                precondition(owner.sidebarLayout.weights(side) == before.weights(side), context)
            } else {
                precondition(owner.isPanelVisible(mode) == visible.contains(mode), context)
            }
        case "full":
            move(.full(side))
            precondition(owner.sidebarModes(side) == [mode], context)
        case "split" where !visible.isEmpty:
            let target = random.pick(visible)
            let above = random.pick([true, false])
            let placement = SidebarPlacement.split(target, above: above)
            let allowed = owner.canPlacePanel(mode, at: placement)
            move(placement)
            if allowed {
                let group = owner.sidebarModes(before.side(of: target))
                let pair = above ? [mode, target] : [target, mode]
                precondition(group.contains(pair), context)
            } else {
                precondition(owner.sidebarLayout == before, context)
            }
        case "restore" where before.canRestore(side) && !owner.sidebarModes(side).isEmpty:
            owner.restorePanels(side)
            precondition(owner.sidebarLayout.visible(side).count > 1, context)
        default:
            owner.selectPanel(mode)
            if mode == .search {
                precondition(owner.isPanelVisible(mode) && window.firstResponder === owner.panel.search.input, context)
            } else {
                precondition(owner.isPanelVisible(mode) != visible.contains(mode), context)
            }
        }

        window.contentView?.layoutSubtreeIfNeeded()
        let layout = owner.sidebarLayout
        precondition(layout.isValid && owner.paneLayout == panes && owner.editor === editor, context)
        for (side, strip) in [(SidebarSide.left, owner.rail.left), (.right, owner.rail.right)] {
            precondition(strip.buttons.map(\.mode) == layout.icons(side), context)
            let frames = owner.sidebarModes(side).map(owner.panelFrame)
            for (top, bottom) in zip(frames, frames.dropFirst()) {
                precondition(top.minY > bottom.maxY, context)
            }
            for button in strip.buttons {
                let shown = owner.sidebarModes(side).contains(button.mode)
                precondition(button.state == (shown ? .on : .off), context)
                let content = owner.panel.content(button.mode)!
                precondition(content.isHiddenOrHasHiddenAncestor == !shown, context)
                if shown {
                    precondition(content.superview === owner.dock.column(side), context)
                    precondition(owner.panelFrame(button.mode).height > SidebarColumn.headerHeight, context)
                }
            }
        }
    }
    print("사이드바 시드 \(seed) 분할·이동·창 크기·검색 복귀 \(steps)단계 통과")
}
