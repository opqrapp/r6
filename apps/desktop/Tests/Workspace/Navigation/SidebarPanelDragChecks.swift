import AppKit

@MainActor
func checkSidebarPanelDragging() throws {
    let defaults = UserDefaults.standard
    let key = SidebarLayoutModel.defaultsKey
    let saved = defaults.object(forKey: key)
    defaults.removeObject(forKey: key)
    defer { defaults.set(saved, forKey: key) }
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory, create: true)
    defer { clearNavigationHistory(store) }
    _ = try store.create(.document, name: "사이드바 이동", parent: nil)
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    let window = owner.window!
    defer { window.close() }
    window.setContentSize(NSSize(width: 1100, height: 810))
    window.alphaValue = 0
    window.orderFront(nil)
    let root = window.contentView!
    root.layoutSubtreeIfNeeded()
    let rail = owner.rail
    let original = owner.sidebarLayout
    let panes = owner.paneLayout
    let editor = owner.editor!
    precondition(rail.right.buttons == [rail.explorer, rail.favorites, rail.search, rail.organizations,
                                        rail.comments, rail.settings])
    precondition(rail.right.buttons.allSatisfy { $0.image != nil })
    var moving = SidebarMode.pins

    func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                           clickCount: 1, pressure: 1)!
    }
    func center(_ view: NSView) -> CGPoint {
        view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    }
    func header(_ mode: SidebarMode) -> SidebarButton {
        let host = owner.panelHost(mode)
        let view = host.subviews.compactMap { $0 as? SidebarPanelHeader }.first { $0.grip.mode == mode }!
        let grip = view.grip
        precondition(grip.image != nil)
        for button in view.subviews.compactMap({ $0 as? NSButton }) where button !== grip && !button.isHidden {
            let p = root.superview!.convert(center(button), from: nil)
            precondition(!grip.frame.intersects(button.frame) && root.hitTest(p) !== grip)
        }
        return grip
    }
    func press(_ button: SidebarButton) {
        moving = button.mode
        let point = center(button)
        precondition(root.hitTest(root.superview!.convert(point, from: nil)) === button)
        window.sendEvent(mouse(.leftMouseDown, point))
    }
    func overlay() -> SidebarDropOverlay {
        let overlays = root.subviews.compactMap { $0 as? SidebarDropOverlay }
        precondition(overlays.count == 1 && !overlays[0].isHidden)
        return overlays[0]
    }
    @discardableResult
    func drag(_ point: CGPoint, _ target: SidebarPlacement?) -> CGRect {
        window.sendEvent(mouse(.leftMouseDragged, point))
        let preview = root.subviews.compactMap { $0 as? SidebarDropPreview }
        precondition(preview.count == 1 && preview[0].placement == target)
        let guides = overlay()
        let hits = guides.zones.filter { $0.frame.contains(point) }
        precondition(guides.active == target && hits.map(\.placement) == (target.map { [$0] } ?? []))
        precondition(guides.hitTest(point) == nil)
        precondition(guides.zones.allSatisfy { owner.canPlacePanel(moving, at: $0.placement) })
        let controls = [rail.left, rail.right].flatMap { strip in
            strip.subviews.compactMap { $0 as? NSButton }.filter { button in !strip.buttons.contains { $0 === button } }
        }
        for button in controls + [owner.detail.status, owner.syncUI.button] where !button.isHiddenOrHasHiddenAncestor {
            let frame = button.convert(button.bounds, to: nil)
            precondition(!guides.zones.contains { $0.frame.intersects(frame) })
        }
        let badge = preview[0]
        precondition(root.bounds.contains(badge.frame) && !badge.frame.contains(root.convert(point, from: nil)))
        precondition(badge.frame.width < 160 && badge.frame.height < 40 && badge.hitTest(badge.frame.origin) == nil)
        precondition(badge.subviews.compactMap { $0 as? NSTextField }.map(\.stringValue) == [moving.sidebarTitle])
        precondition(badge.subviews.compactMap { ($0 as? NSImageView)?.image }.count == 1)
        precondition(NSCursor.current == (target == nil ? NSCursor.operationNotAllowed : NSCursor.closedHand))
        precondition(owner.paneView.preview.isHidden)
        return badge.frame
    }
    func release(_ point: CGPoint) {
        window.sendEvent(mouse(.leftMouseUp, point))
        root.layoutSubtreeIfNeeded()
        precondition(!root.subviews.contains { $0 is SidebarDropPreview || $0 is SidebarDropOverlay })
        precondition(owner.paneLayout == panes && owner.editor === editor)
    }

    func click(_ icon: SidebarButton) {
        press(icon)
        release(center(icon))
    }

    let right = owner.sidebarFrame(.right)
    let body = center(owner.detail)
    let emptyStrip = CGPoint(x: 15, y: center(rail.comments).y)
    press(rail.settings)
    drag(CGPoint(x: 0, y: emptyStrip.y), .icons(.left, index: 0))
    let empty = overlay().zones.first { $0.placement == .icons(.left, index: 0) }!
    precondition(empty.frame.minX == 0 && empty.frame.width == 40)
    drag(CGPoint(x: 39, y: emptyStrip.y), .icons(.left, index: 0))
    release(emptyStrip)
    precondition(rail.left.buttons == [rail.settings] && owner.sidebarModes(.left).isEmpty)
    precondition(owner.sidebarModes(.right) == [.pins])
    let end = rail.comments.convert(CGPoint(x: 28, y: 14), to: nil)
    press(rail.settings)
    drag(end, .icons(.right, index: 5))
    release(end)
    precondition(owner.sidebarLayout == original)
    let fullWidth: CGFloat = 36
    let edge = CGPoint(x: right.maxX - fullWidth + 1, y: right.minY + 50)
    let lower = CGPoint(x: right.maxX - fullWidth - 1, y: edge.y)
    let upper = CGPoint(x: lower.x, y: right.maxY - 50)
    press(rail.comments)
    // All reachable destinations appear as soon as the pointer starts moving, even over the editor.
    drag(body, nil)
    let destinations = overlay().zones
    let expected: [SidebarPlacement] = [.full(.left), .full(.right), .split(.pins, above: true),
                                        .split(.pins, above: false), .icons(.left, index: 0), .icons(.right, index: 0)]
    for target in expected { precondition(destinations.contains { $0.placement == target }) }
    for zone in destinations {
        if case .full = zone.placement { precondition(zone.frame.width == fullWidth) }
    }
    overlay().displayIfNeeded()
    let atEdge = drag(edge, .full(.right))
    let atLower = drag(lower, .split(.pins, above: false))
    let atUpper = drag(upper, .split(.pins, above: true))
    precondition(atEdge.minX > atLower.minX && atUpper.minY > atLower.maxY)
    drag(body, nil)
    release(body)
    precondition(owner.sidebarLayout == original)

    press(rail.comments)
    drag(lower, .split(.pins, above: false))
    let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                  windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                  charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
    NSApp.sendEvent(escape)
    precondition(!root.subviews.contains { $0 is SidebarDropPreview || $0 is SidebarDropOverlay })
    release(lower)
    precondition(owner.sidebarLayout == original)

    // Release can move after the final drag event. Recheck its actual target.
    press(rail.comments)
    drag(upper, .split(.pins, above: true))
    release(lower)
    precondition(owner.sidebarModes(.right) == [.pins, .comments])
    precondition(rail.comments.state == .on && rail.explorer.state == .on)
    precondition(owner.panelFrame(.comments).maxY < owner.panelFrame(.pins).minY)

    let explorer = header(.pins)
    let responder = window.firstResponder
    press(explorer)
    release(center(explorer))
    precondition(owner.sidebarLayout.preferred(.right) == .pins && window.firstResponder === responder)
    precondition(owner.sidebarModes(.right) == [.pins, .comments])
    press(header(.comments))
    drag(edge, .full(.right))
    release(edge)
    precondition(owner.sidebarModes(.right) == [.comments])
    let grip = header(.comments)
    let restoreMenu = grip.menu(for: mouse(.rightMouseDown, center(grip)))!
    let restoreIndex = restoreMenu.indexOfItem(withTitle: "이전 분할로 돌아가기")
    precondition(restoreIndex >= 0)
    restoreMenu.performActionForItem(at: restoreIndex)
    root.layoutSubtreeIfNeeded()
    precondition(owner.sidebarModes(.right) == [.pins, .comments])

    let left = owner.sidebarFrame(.left)
    let leftEdge = CGPoint(x: left.minX + 6, y: left.midY)
    press(header(.comments))
    drag(CGPoint(x: left.midX, y: left.midY), nil)
    drag(leftEdge, .full(.left))
    release(leftEdge)
    precondition(owner.sidebarModes(.left) == [.comments] && owner.sidebarModes(.right) == [.pins])
    precondition(rail.comments.superview === rail.left && rail.comments.state == .on)
    precondition(owner.commentUI.inbox.superview === owner.dock.left)

    // Only explicit splits create a group. Both status buttons recall the same two panels.
    func checkRight(_ modes: [SidebarMode]) {
        precondition(owner.sidebarModes(.right) == modes)
        precondition(owner.sidebarModes(.left) == [.comments] && rail.comments.state == .on)
        for button in rail.right.buttons {
            let shown = modes.contains(button.mode)
            precondition(button.state == (shown ? .on : .off))
            precondition(owner.panel.content(button.mode)?.isHiddenOrHasHiddenAncestor == !shown)
        }
    }
    click(rail.favorites)
    checkRight([.favorites])
    click(rail.search)
    checkRight([.search])
    let search = owner.panelFrame(.search)
    let belowSearch = CGPoint(x: search.midX, y: search.minY + 40)
    press(rail.favorites)
    drag(belowSearch, .split(.search, above: false))
    release(belowSearch)
    let group: [SidebarMode] = [.search, .favorites]
    checkRight(group)
    precondition(owner.panelFrame(.favorites).maxY < owner.panelFrame(.search).minY)

    // A third icon can sit between two split panels without changing the split.
    let gap = rail.search.convert(CGPoint(x: 2, y: 14), to: nil)
    press(rail.settings)
    drag(gap, .icons(.right, index: 2))
    for index in 0...3 {
        precondition(overlay().zones.contains { $0.placement == .icons(.right, index: index) })
    }
    release(gap)
    precondition(rail.right.buttons == [rail.explorer, rail.favorites, rail.settings, rail.search, rail.organizations])
    checkRight(group)

    // One member can move all the way to the end without its partner.
    let endOfStrip = rail.organizations.convert(CGPoint(x: 28, y: 14), to: nil)
    press(rail.favorites)
    drag(endOfStrip, .icons(.right, index: 4))
    release(endOfStrip)
    precondition(rail.right.buttons == [rail.explorer, rail.settings, rail.search, rail.organizations, rail.favorites])
    checkRight(group)
    click(rail.explorer)
    checkRight([.pins])
    click(rail.search)
    checkRight(group)
    precondition(window.firstResponder === owner.panel.search.input)
    click(rail.favorites)
    checkRight([])
    precondition(window.firstResponder === editor)
    click(rail.favorites)
    checkRight(group)
    click(rail.favorites)
    checkRight([])
    click(rail.search)
    checkRight(group)
    precondition(window.firstResponder === owner.panel.search.input)
    click(rail.search)
    checkRight([])
    precondition(window.firstResponder === editor)
    click(rail.explorer)
    checkRight([.pins])

    // Move only the dragged panel out of the hidden group, then detach it using the outer strip.
    let tree = owner.panelFrame(.pins)
    let belowTree = CGPoint(x: tree.midX, y: tree.minY + 40)
    press(rail.favorites)
    drag(belowTree, .split(.pins, above: false))
    release(belowTree)
    checkRight([.pins, .favorites])
    click(rail.search)
    checkRight([.search])
    click(rail.favorites)
    checkRight([.pins, .favorites])
    let outside = CGPoint(x: tree.maxX - 5, y: tree.midY)
    press(header(.favorites))
    drag(outside, .full(.right))
    release(outside)
    checkRight([.favorites])
    click(rail.explorer)
    checkRight([.pins])
    click(rail.favorites)
    checkRight([.favorites])
    click(rail.explorer)
    checkRight([.pins])

    // Reorder a closed button without opening it. Menu commands share the same targets.
    let first = rail.explorer.convert(CGPoint(x: 2, y: 14), to: nil)
    press(rail.settings)
    drag(first, .icons(.right, index: 0))
    release(first)
    precondition(rail.right.buttons.first === rail.settings && !owner.isPanelVisible(.settings))
    let menu = rail.settings.menu(for: mouse(.rightMouseDown, center(rail.settings)))!
    let item = menu.items.first { ($0.representedObject as? SidebarPlacement) == .icons(.left, index: 1) }!
    menu.performActionForItem(at: menu.index(of: item))
    root.layoutSubtreeIfNeeded()
    precondition(rail.left.buttons == [rail.comments, rail.settings] && !owner.isPanelVisible(.settings))

    let point = center(rail.comments)
    press(rail.comments)
    release(CGPoint(x: point.x + 2, y: point.y))
    precondition(owner.sidebarModes(.left).isEmpty && owner.sidebarModes(.right) == [.pins])

    let beforeComments = rail.comments.convert(CGPoint(x: 2, y: 14), to: nil)
    press(rail.favorites)
    drag(beforeComments, .icons(.left, index: 0))
    release(beforeComments)
    precondition(rail.left.buttons == [rail.favorites, rail.comments, rail.settings])
    precondition(owner.sidebarModes(.left).isEmpty && owner.sidebarModes(.right) == [.pins])
    rail.favorites.performClick(nil)
    root.layoutSubtreeIfNeeded()
    precondition(owner.sidebarModes(.left) == [.favorites] && owner.sidebarModes(.right) == [.pins])
    precondition(header(.favorites).title == "즐겨찾기")
    print("드롭 안내·강조와 취소, 패널 드래그와 포인터 추적, 개별 아이콘 정렬과 분할 유지, 단독 분리와 반대쪽 독립 동작 통과")
}
