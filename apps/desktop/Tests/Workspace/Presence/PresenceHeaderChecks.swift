import AppKit

@MainActor
func checkPresenceButtons(in owner: WorkspaceWindow) -> [NSButton] {
    let root = owner.window!.contentView!
    root.layoutSubtreeIfNeeded()
    let tile = owner.paneView.tiles[owner.paneLayout.activePane!]!
    let avatars = owner.detail.presence.avatars
    precondition(avatars.superview === tile.header && !avatars.isHiddenOrHasHiddenAncestor)
    precondition(tile.header.bounds.contains(avatars.frame))
    precondition(tile.header.breadcrumb!.frame.maxX <= avatars.frame.minX)
    precondition(avatars.frame.maxX == tile.star.frame.minX && avatars.frame.midY == tile.star.frame.midY)
    let controls = avatars.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden }
    for button in controls {
        let center = CGPoint(x: button.bounds.midX, y: button.bounds.midY)
        precondition(avatars.bounds.contains(button.frame) && !button.frame.isEmpty)
        precondition(root.hitTest(button.convert(center, to: root.superview)) === button)
    }
    return controls
}

@MainActor
func checkSplitPresence(in owner: WorkspaceWindow) throws {
    let window = owner.window!
    let root = window.contentView!
    window.setContentSize(CGSize(width: 1_220, height: 680))
    root.layoutSubtreeIfNeeded()
    let host = owner.paneView
    let ui = owner.detail.presence
    let left = owner.paneLayout.activePane!
    let rows = ["한국", "여행", "봄", "꽃", "일정"].enumerated().map {
        WorkspaceRow(depth: $0.offset, content: [.init(type: .text, text: $0.element)])
    }
    let document = try owner.store.create(.document, name: "여행 노트", parent: nil, rows: rows)
    try owner.refresh()
    try owner.openInPane(document.id, at: left, direction: .right)
    let right = owner.paneLayout.activePane!
    let tab = owner.paneLayout.activeTab!.id
    let tile = host.tiles[right]!
    precondition(left != right && ui.peers.isEmpty && checkPresenceButtons(in: owner).count == 1)
    let editor = owner.editor!
    editor.allowsMotion = false
    try editor.navigate(to: rows[3].id)
    let peers = ["민지", "서진"].map { name in
        let location = PresenceLocation(clientID: UUID().uuidString, documentID: document.id,
                                        rowID: rows[4].id, offset: 0, endRowID: rows[4].id, endOffset: 0,
                                        outline: false, viewport: nil, activity: .viewing)
        return PresencePeer(location: location, userID: UUID().uuidString, email: name + "@example.invalid", role: "editor")
    }
    ui.update(peers: peers, in: owner)
    let full = checkPresenceButtons(in: owner)
    precondition(full.count == 3 && Set(full.map(\.title)).isSuperset(of: ["민", "서"]))
    let divider = owner.paneLayout.geometry(in: host.bounds).dividers.first!
    precondition(host.resize(divider, at: CGPoint(x: host.bounds.maxX, y: 0)))
    tile.showComments(count: 123, expanded: false)
    let path = tile.header.breadcrumb!
    func compactButtons() -> [NSButton] {
        let buttons = checkPresenceButtons(in: owner)
        checkDocumentButtons(in: tile, visibleCount: 123)
        precondition(tile.bounds.width == 260 && !path.root.isHidden && tile.header.title.frame.width > 0)
        let parent = path.subviews.compactMap { $0 as? NSButton }.first { !$0.isHidden && $0.title == "봄" }!
        precondition(parent.frame.width > 0 && parent.frame.maxX <= tile.header.title.frame.minX)
        precondition(!path.ancestorMenu().items.isEmpty)
        precondition(buttons.contains { $0.image != nil })
        return buttons
    }
    precondition(Set(compactButtons().map(\.title)).isSuperset(of: ["민", "서"]))
    checkViewHistory(in: owner, peers: peers)
    _ = compactButtons()
    let menu = ui.avatars.participantMenu()!
    let index = menu.items.firstIndex { $0.representedObject as? String == peers[0].clientID }!
    menu.performActionForItem(at: index)
    precondition(ui.followingID == peers[0].clientID)
    let stop = compactButtons().first { $0.toolTip?.contains("중단 (Esc)") == true }!
    precondition(stop.title == "민×" && stop.toolTip?.contains("민지") == true)
    stop.performClick(nil)
    precondition(ui.followingID == nil && compactButtons().count == 3)

    // The empty root path has room for both peers at the very same pane width.
    path.root.performClick(nil)
    precondition(path.root.isHidden && checkPresenceButtons(in: owner).count == 3)

    owner.activatePane(left)
    precondition(ui.peers.isEmpty && checkPresenceButtons(in: owner).count == 1)
    precondition(!tile.header.subviews.contains { $0 is PresenceAvatars })
    owner.createTabDocument(in: right)
    root.layoutSubtreeIfNeeded()
    precondition(owner.current?.isPrivateTab == true && ui.avatars.isHidden)
    owner.activateTab(tab)
    precondition(owner.editor === editor && checkPresenceButtons(in: owner).count == 1)
}

@MainActor
private func checkViewHistory(in owner: WorkspaceWindow, peers: [PresencePeer]) {
    let ui = owner.detail.presence
    let root = owner.window!.contentView!
    let editor = owner.editor!
    let selection = editor.selectedRange()
    let focus = owner.window!.firstResponder
    let time = Int64(Date().timeIntervalSince1970) - 300
    let history = (1...12).map { index in
        DocumentViewer(userID: UUID().uuidString, email: "열람자\(index)@example.invalid", openedAt: time)
    }
    let viewer = DocumentViewer(userID: peers[0].userID, email: peers[0].email, openedAt: time)
    ui.update(peers: peers, viewers: [viewer] + history, in: owner)
    let collapsed = checkPresenceButtons(in: owner)
    let overflow = collapsed.first { $0.title == "+13" } as! PresenceAvatar
    let position = root.convert(overflow.bounds, from: overflow)
    let width = ui.avatars.frame.width
    ui.avatars.enter(overflow)
    let expanded = checkPresenceButtons(in: owner)
    precondition(ui.avatars.frame.width > width && root.convert(overflow.bounds, from: overflow) == position)
    let live = expanded.first { $0.title == "민" }!
    precondition(live.accessibilityLabel()!.contains("지금 참여 중") && live.accessibilityLabel()!.contains("열람"))
    let past = expanded.first { $0.title == "열" } as! PresenceAvatar
    precondition(past.accessibilityLabel()!.contains("열람자1") && !past.accessibilityLabel()!.contains("따라가기"))
    ui.avatars.enter(past)
    let hint = root.subviews.first { $0 is PresenceAvatarHint }!
    precondition(hint.hitTest(CGPoint(x: hint.frame.midX, y: hint.frame.midY)) == nil)
    past.performClick(nil)
    precondition(ui.followingID == nil && editor.selectedRange() == selection && owner.window!.firstResponder === focus)
    ui.avatars.enter(overflow)
    precondition(hint.superview == nil)
    var seen = Set<String>()
    for _ in 0..<ui.badges.count {
        let faces = checkPresenceButtons(in: owner).compactMap { ($0 as? PresenceAvatar)?.person?.userID }
        if seen.isSuperset(of: faces) { break }
        seen.formUnion(faces)
        overflow.performClick(nil)
    }
    precondition(seen == Set(ui.badges.map { $0.person.userID }))
    ui.update(peers: [], viewers: history, in: owner)
    let lone = checkPresenceButtons(in: owner).first { $0.title == "열" } as! PresenceAvatar
    ui.avatars.enter(lone)
    precondition(hint.superview === root)
    ui.update(peers: peers, viewers: [], in: owner)
    precondition(checkPresenceButtons(in: owner).count == 3 && hint.superview == nil)
}
