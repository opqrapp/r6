import AppKit

@MainActor
func checkNavigationRail(_ controller: WorkspaceWindow) {
    let window = controller.window!
    let rail = controller.rail
    let panel = controller.panel
    let buttons = [rail.explorer, rail.favorites, rail.search, rail.organizations, rail.comments, rail.settings]
    precondition(rail.left.buttons.isEmpty && rail.right.buttons == buttons)
    precondition(rail.organizations.image != nil && !rail.organizations.isEnabled)
    precondition(rail.settings.image != nil && rail.settings.isEnabled)
    precondition(rail.comments.image != nil && rail.comments.isEnabled)
    let selection = controller.editor!.selectedRange()
    func checkActive(_ active: SidebarButton?) {
        window.contentView?.layoutSubtreeIfNeeded()
        precondition(controller.sidebarItem?.isCollapsed == (active == nil))
        precondition(controller.sidebarModes(.left).isEmpty)
        precondition(controller.sidebarModes(.right) == active.map { [$0.mode] } ?? [])
        precondition(rail.right.iconBounds.width == CGFloat(buttons.count) * 30)
        precondition(rail.right.bounds.height == 28)
        for button in buttons {
            precondition(button.state == (button === active ? .on : .off))
            precondition(!button.isHiddenOrHasHiddenAncestor && !button.visibleRect.isEmpty)
        }
    }

    checkActive(rail.explorer)
    let frames = buttons.map { $0.convert($0.bounds, to: nil) }
    for (before, after) in zip(frames, frames.dropFirst()) {
        precondition(before.maxX <= after.minX && before.minY == after.minY)
    }
    precondition(panel.convert(panel.bounds, to: nil).minY >= frames[0].maxY)
    func checkContent(_ view: NSView) {
        let body = panel.bounds.divided(atDistance: SidebarColumn.headerHeight, from: .minYEdge).remainder
        precondition(view.superview === panel && view.frame == body)
    }
    let width = controller.detail.bounds.width
    rail.favorites.performClick(nil)
    checkActive(rail.favorites)
    checkContent(panel.favorites)
    precondition(panel.tree.isHidden && !panel.favorites.isHidden)
    rail.explorer.performClick(nil)
    checkActive(rail.explorer)
    checkContent(panel.tree)
    precondition(panel.favorites.isHidden && !panel.tree.isHidden)
    rail.comments.performClick(nil)
    checkActive(rail.comments)
    let comments = controller.commentUI.inbox
    checkContent(comments)
    precondition(panel.tree.isHidden && panel.find.isHidden && panel.organizations.isHidden && panel.settings.isHidden)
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
    precondition(comments.isHidden && !panel.tree.isHidden)
    rail.explorer.performClick(nil)
    checkActive(nil)
    precondition(controller.detail.bounds.width > width)
    rail.explorer.performClick(nil)
    checkActive(rail.explorer)
    rail.search.performClick(nil)
    checkActive(rail.search)
    precondition(panel.isSearching && !panel.search.isHidden && panel.search.currentEditor() === panel.search.input)
    panel.search.input.insertText("회", replacementRange: NSRange(location: NSNotFound, length: 0))
    controller.quickMove(nil)
    checkActive(rail.search)
    precondition(window.firstResponder === panel.search.input && panel.search.input.selectedRange() == NSRange(0..<1))
    rail.search.performClick(nil)
    checkActive(nil)
    precondition(panel.search.isHidden && window.firstResponder === controller.editor)
    rail.search.performClick(nil)
    checkActive(rail.search)
    precondition(panel.search.input.string == "회" && panel.search.input.selectedRange() == NSRange(0..<1))
    panel.search.input.insertText("", replacementRange: NSRange(location: NSNotFound, length: 0))
    controller.hidePanel(.search)
    checkActive(nil)
    precondition(panel.search.isHidden && window.firstResponder === controller.editor)
    controller.quickMove(nil)
    checkActive(rail.search)
    rail.explorer.performClick(nil)
    checkActive(rail.explorer)
    precondition(controller.isPanelVisible(.pins) && panel.search.isHidden && !controller.temporarilyRevealed)
    rail.settings.performClick(nil)
    checkActive(rail.settings)
    precondition(!panel.settings.isHidden)
    checkContent(panel.settings)
    precondition(panel.tree.isHidden && panel.find.isHidden && panel.organizations.isHidden)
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
    precondition(panel.settings.isHidden && !panel.tree.isHidden)
    precondition(!panel.tree.isHidden && controller.editor?.selectedRange() == selection)
}

@MainActor
func checkSidebarStrips() throws {
    checkSidebarIconTint()
    let key = SidebarLayoutModel.defaultsKey
    let saved = UserDefaults.standard.object(forKey: key)
    defer { UserDefaults.standard.set(saved, forKey: key) }
    SidebarLayoutModel().save()
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory, create: true)
    defer { clearNavigationHistory(store) }
    _ = try store.create(.document, name: "사이드바 아이콘", parent: nil)
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    let window = owner.window!
    defer { window.close() }
    window.setContentSize(NSSize(width: 630, height: 740))
    let root = window.contentView!
    let rail = owner.rail
    let right = rail.right
    let left = rail.left
    window.subtitle = String(repeating: "문서 저장 상태 ", count: 20)
    let glyph = owner.detail.status.symbolConfiguration
    precondition(glyph != nil && owner.syncUI.button.symbolConfiguration == glyph)
    func checkEdgeDrops(_ strip: SidebarIconStrip, side: SidebarSide) {
        let preview = SidebarDropPreview(.search)
        root.addSubview(preview)
        defer { preview.removeFromSuperview() }
        let frame = strip.convert(strip.bounds, to: nil)
        preview.update(owner, at: CGPoint(x: frame.minX + 0.5, y: frame.midY))
        precondition(preview.placement == .icons(side, index: 0))
        preview.update(owner, at: CGPoint(x: frame.maxX - 0.5, y: frame.midY))
        precondition(preview.placement == .icons(side, index: 5))
    }
    func checkSpace(_ strip: SidebarIconStrip, icons: Int) {
        root.layoutSubtreeIfNeeded()
        precondition(strip.buttons.count == icons && strip.bounds.height == 28)
        precondition(strip.subviews.compactMap { $0 as? NSButton }.count == icons)
        let side: SidebarSide = strip === left ? .left : .right
        let area = strip.iconBounds
        let line = strip.innerDivider
        precondition(area.width == CGFloat(icons) * 30 && strip.bounds.width <= SidebarColumn.minimumWidth)
        let frame = strip.convert(strip.bounds, to: root)
        precondition(root.bounds.contains(frame))
        precondition(side == .left ? frame.minX == root.bounds.minX : frame.maxX == root.bounds.maxX)
        for other in [owner.detail.status, owner.syncUI.button, owner.detail.notice] where !other.isHidden {
            precondition(!frame.intersects(other.convert(other.bounds, to: root)))
        }
        let grouped = icons > 0 && owner.sidebarModes(side).isEmpty
        precondition(!line.isEmpty == grouped && stripHasBackground(strip) == grouped)
        if icons == 0 {
            precondition(frame.width == 40)
            return
        }
        precondition(strip.bounds.contains(area))
        if grouped { precondition(strip.bounds.contains(line)) }
        if icons == 6 {
            precondition(area == strip.bounds)
            if grouped { precondition(side == .left ? line.maxX == area.maxX : line.minX == area.minX) }
        } else if grouped {
            precondition(side == .left ? line.minX >= area.maxX : line.maxX <= area.minX)
        }
        for (i, button) in strip.buttons.enumerated() {
            precondition(button.owner === owner && button.superview === strip)
            precondition(button.symbolConfiguration == glyph)
            precondition(button.frame == CGRect(x: area.minX + CGFloat(i) * 30, y: 0, width: 30, height: 28))
            precondition(area.contains(button.frame) && button.visibleRect.contains(button.bounds))
            let inset = button.frame.insetBy(dx: 1, dy: 1)
            precondition(button.hitTest(inset.origin) === button)
            precondition(button.hitTest(CGPoint(x: inset.maxX, y: inset.maxY)) === button)
        }
    }

    checkSpace(left, icons: 0)
    checkSpace(right, icons: 6)
    checkEdgeDrops(right, side: .right)
    let initial = right.buttons
    let frames = initial.map { $0.convert($0.bounds, to: root) }
    func checkSplit(_ active: [SidebarMode]) {
        checkSpace(right, icons: initial.count)
        precondition(right.buttons == initial)
        precondition(owner.sidebarModes(.right) == active)
        for (icon, frame) in zip(right.buttons, frames) {
            precondition(icon.convert(icon.bounds, to: root) == frame)
            precondition(icon.state == (active.contains(icon.mode) ? .on : .off))
        }
    }

    // A split changes the two active icons, even when other icons lie between them.
    owner.movePanel(.comments, to: .split(.pins, above: false))
    checkSplit([.pins, .comments])
    rail.favorites.performClick(nil)
    checkSplit([.favorites])
    rail.comments.performClick(nil)
    checkSplit([.pins, .comments])
    owner.movePanel(.comments, to: .split(.pins, above: true))
    checkSplit([.comments, .pins])
    rail.explorer.performClick(nil)
    checkSplit([])

    for (index, button) in initial.enumerated() {
        owner.movePanel(button.mode, to: .icons(.left, index: index))
        checkSpace(left, icons: index + 1)
        checkSpace(right, icons: initial.count - index - 1)
        precondition(left.buttons == Array(initial.prefix(index + 1)))
    }
    checkEdgeDrops(left, side: .left)
    let folded = left.buttons.map { $0.convert($0.bounds, to: root) }
    rail.explorer.performClick(nil)
    precondition(owner.sidebarModes(.left) == [.pins])
    checkSpace(left, icons: 6)
    precondition(left.buttons.map { $0.convert($0.bounds, to: root) } == folded)

    // With five icons on the closed side, even two concurrent warnings must remain reachable.
    owner.movePanel(.pins, to: .full(.right))
    let split = (window.contentViewController!.children[0] as! NSSplitViewController).splitView
    split.setPosition(320, ofDividerAt: 1)
    let save = owner.detail.status
    save.show("저장 실패 · 다시 시도", symbol: "exclamationmark.circle", for: store,
              name: "문서", help: "다시 시도", warning: .systemRed)
    owner.syncUI.showStatus(.stopped("동기화 중단"))
    checkSpace(left, icons: 5)
    checkSpace(right, icons: 1)
    for button in [save, owner.syncUI.button] {
        let frame = button.convert(button.bounds, to: root.superview)
        precondition(!button.isHiddenOrHasHiddenAncestor && frame.width >= 25)
        precondition(root.hitTest(CGPoint(x: frame.midX, y: frame.midY)) === button)
    }
    print("사이드바 분할과 접기 전후 아이콘 위치, 최소 창 너비에서 저장·동기화 경고 배치 통과")
}

@MainActor
private func stripHasBackground(_ strip: SidebarIconStrip) -> Bool {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(strip.bounds.width),
                                  pixelsHigh: Int(strip.bounds.height), bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                  bytesPerRow: Int(strip.bounds.width) * 4, bitsPerPixel: 32)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current!.cgContext.clear(strip.bounds)
    strip.draw(strip.bounds)
    return bitmap.colorAt(x: Int(strip.bounds.midX), y: Int(strip.bounds.midY))!.alphaComponent > 0
}

@MainActor
private func checkSidebarIconTint() {
    guard !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast else { return }
    let icon = SidebarButton(.pins)
    icon.showSelection(false)
    func opacity() -> CGFloat {
        let image = icon.bitmapImageRepForCachingDisplay(in: icon.bounds)!
        icon.cacheDisplay(in: icon.bounds, to: image)
        var peak: CGFloat = 0
        for y in 0..<image.pixelsHigh {
            for x in 0..<image.pixelsWide {
                peak = max(peak, image.colorAt(x: x, y: y)!.alphaComponent)
            }
        }
        return peak
    }

    func event(_ type: NSEvent.EventType) -> NSEvent {
        NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                               context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
    }
    // AppKit can ignore a button's configured tint when drawing a template symbol.
    let idle = opacity()
    icon.mouseEntered(with: event(.mouseEntered))
    let hovered = opacity()
    icon.mouseExited(with: event(.mouseExited))
    precondition(idle > 0 && idle < hovered && opacity() == idle && icon.state == .off)
}
