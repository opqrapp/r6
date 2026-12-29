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
        precondition(buttons.count == 2 && buttons.contains { $0.image != nil })
        return buttons
    }
    precondition(compactButtons().contains { $0.title == "2" })
    let menu = ui.avatars.participantMenu()!
    let index = menu.items.firstIndex { $0.representedObject as? String == peers[0].clientID }!
    menu.performActionForItem(at: index)
    precondition(ui.followingID == peers[0].clientID)
    let stop = compactButtons().first { $0.toolTip?.contains("중단 (Esc)") == true }!
    precondition(stop.title == "민×" && stop.toolTip?.contains("민지") == true)
    stop.performClick(nil)
    precondition(ui.followingID == nil && compactButtons().contains { $0.title == "2" })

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
