import AppKit

extension WorkspaceWindow {
    // Existing single-panel scenarios should also catch an unexpected second tool.
    var visiblePanel: SidebarMode? {
        let visible = sidebarModes(.left) + sidebarModes(.right)
        precondition(visible.count <= 1)
        return visible.first
    }
}

@MainActor
func checkSidebarWindow() throws {
    let defaults = UserDefaults.standard
    let key = SidebarLayoutModel.defaultsKey
    let saved = defaults.object(forKey: key)
    defaults.removeObject(forKey: key)
    defer { defaults.set(saved, forKey: key) }
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory, create: true)
    defer { clearNavigationHistory(store) }
    _ = try store.create(.document, name: "본문 분할 유지", parent: nil)
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    let window = owner.window!
    defer { window.close() }
    let root = window.contentView!
    func size(_ width: CGFloat, _ height: CGFloat) {
        window.setContentSize(CGSize(width: width, height: height))
        root.layoutSubtreeIfNeeded()
    }
    size(1100, 790)
    let header = owner.panel.subviews.compactMap { $0 as? SidebarPanelHeader }.first!
    checkSidebarHeaderDrawing(header)
    let next = try store.create(.document, name: "아래 문서", parent: nil)
    try owner.refresh()
    try owner.openInPane(next.id, at: owner.paneLayout.activePane!, direction: .down)
    root.layoutSubtreeIfNeeded()
    let panes = owner.paneLayout
    let tiles = owner.paneView.tiles
    let frames = tiles.mapValues(\.frame)
    let editor = owner.editor!
    precondition(tiles.count == 2)
    owner.movePanel(.comments, to: .split(.pins, above: false))
    precondition(owner.sidebarModes(.right) == [.pins, .comments])
    let initial = owner.panelFrame(.pins)
    let divider = owner.panel.subviews.compactMap { $0 as? ExplorerDivider }.first!
    divider.onStep?(-1)
    root.layoutSubtreeIfNeeded()
    let adjusted = owner.panelFrame(.pins)
    precondition(adjusted.height == initial.height - 12)
    let group: [SidebarMode] = [.pins, .comments]
    owner.rail.comments.performClick(nil)
    precondition(owner.sidebarModes(.right).isEmpty && owner.sidebarItem?.isCollapsed == true)
    owner.rail.explorer.performClick(nil)
    precondition(owner.sidebarModes(.right) == group && owner.panelFrame(.pins) == adjusted)
    owner.rail.settings.performClick(nil)
    precondition(owner.sidebarModes(.right) == [.settings])
    owner.rail.comments.performClick(nil)
    precondition(owner.sidebarModes(.right) == group && owner.panelFrame(.pins) == adjusted)
    owner.quickMove(nil)
    precondition(owner.sidebarModes(.right) == [.search])
    owner.panel.cancel()
    precondition(owner.sidebarModes(.right) == group && owner.panelFrame(.pins) == adjusted)
    owner.movePanel(.comments, to: .full(.right))
    precondition(owner.sidebarModes(.right) == [.comments] && owner.sidebarLayout.canRestore(.right))
    owner.restorePanels(.right)
    precondition(owner.panelFrame(.pins) == adjusted)
    precondition(owner.paneView.tiles.mapValues(\.frame) == frames)

    owner.movePanel(.settings, to: .full(.left))
    precondition(owner.sidebarModes(.left) == [.settings])
    precondition(owner.panelFrame(.settings).maxX <= owner.detail.convert(owner.detail.bounds, to: nil).minX)
    let savedLayout = owner.sidebarLayout
    precondition(SidebarLayoutModel.load() == savedLayout)
    owner.toggleNavigation(nil)
    precondition(!owner.anySidebarVisible)
    owner.toggleNavigation(nil)
    precondition(owner.sidebarModes(.left) == [.settings] && owner.sidebarModes(.right) == [.pins, .comments])
    size(1100, 340)
    precondition(owner.sidebarModes(.right).count == 1 && owner.sidebarModes(.left) == [.settings])
    precondition(!owner.canPlacePanel(.search, at: .split(.settings, above: true)))
    size(630, 340)
    precondition(owner.sidebarModes(.right).isEmpty && owner.sidebarModes(.left) == [.settings])
    precondition(owner.detail.bounds.width >= 320)
    owner.quickMove(nil)
    precondition(owner.sidebarModes(.right) == [.search] && owner.sidebarModes(.left).isEmpty)
    owner.panel.cancel()
    precondition(owner.sidebarModes(.right).isEmpty && owner.sidebarModes(.left) == [.settings])
    // The right group is temporarily hidden for lack of space. Hiding the
    // sidebars must not free up space for that group to appear instead.
    owner.toggleNavigation(nil)
    precondition(!owner.anySidebarVisible)
    owner.quickMove(nil)
    precondition(owner.sidebarModes(.right) == [.search] && owner.sidebarModes(.left).isEmpty)
    owner.panel.cancel()
    precondition(!owner.anySidebarVisible)
    owner.toggleNavigation(nil)
    precondition(owner.sidebarModes(.right).isEmpty && owner.sidebarModes(.left) == [.settings])
    size(1100, 790)
    precondition(owner.sidebarModes(.right) == [.pins, .comments] && owner.sidebarModes(.left) == [.settings])
    owner.quickMove(nil)
    owner.dock.focus(.settings)
    size(630, 340)
    precondition(owner.sidebarModes(.right).isEmpty && owner.sidebarModes(.left) == [.settings])
    size(1100, 790)
    precondition(owner.sidebarModes(.right) == [.search])
    owner.quickMove(nil)
    owner.panel.cancel()
    precondition(owner.sidebarModes(.right) == group && owner.sidebarModes(.left) == [.settings])
    precondition(owner.sidebarLayout == savedLayout && owner.panelFrame(.pins).height == adjusted.height)
    precondition(owner.paneLayout == panes && owner.editor === editor && owner.paneView.tiles == tiles)

    let reopened = WorkspaceWindow(store: store)
    defer { reopened.window?.close() }
    precondition(reopened.sidebarLayout == savedLayout)
    precondition(reopened.sidebarModes(.right) == [.pins, .comments] && reopened.sidebarModes(.left) == [.settings])
    owner.movePanel(.search, to: .split(.pins, above: true))
    precondition(owner.sidebarModes(.right) == [.search, .pins, .comments])
    owner.quickMove(nil)
    let field = owner.panel.search.input
    field.insertText("제목 찾기", replacementRange: NSRange(location: NSNotFound, length: 0))
    let selection = NSRange(location: 3, length: 2)
    field.setSelectedRange(selection)
    owner.movePanel(.search, to: .split(.settings, above: true))
    precondition(owner.sidebarModes(.left) == [.search, .settings])
    precondition(window.firstResponder === field && field.string == "제목 찾기" && field.selectedRange() == selection)
    // This search now belongs to an explicit split. Escape hides that side, leaving the other intact.
    owner.panel.cancel()
    precondition(owner.sidebarModes(.left).isEmpty && owner.sidebarModes(.right) == group)
    owner.rail.settings.performClick(nil)
    precondition(owner.sidebarModes(.left) == [.search, .settings] && owner.sidebarModes(.right) == group)
    owner.rail.explorer.performClick(nil)
    precondition(owner.sidebarModes(.left) == [.search, .settings] && owner.sidebarModes(.right).isEmpty)
    owner.rail.comments.performClick(nil)
    precondition(owner.sidebarModes(.left) == [.search, .settings] && owner.sidebarModes(.right) == group)
    precondition(owner.paneLayout == panes)
    print("본문 페인 유지, 묶음별 높이와 검색 복귀, 양쪽 독립 전환 및 작은 창 배치 복원 통과")
}

// AppKit may supply a damage rect spanning the whole column on its first draw.
// The title background must leave the explorer underneath it untouched.
@MainActor
private func checkSidebarHeaderDrawing(_ header: SidebarPanelHeader) {
    var canvas = header.bounds
    canvas.size.height += 20
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width), pixelsHigh: Int(canvas.height),
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current!.cgContext.clear(canvas)
    header.draw(canvas)
    let painted = (0..<bitmap.pixelsHigh).filter { bitmap.colorAt(x: 5, y: $0)!.alphaComponent > 0 }
    precondition(painted.count == Int(header.bounds.height))
}
