import AppKit

@MainActor
func checkWorkspacePresence() throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory.appendingPathComponent("함께.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let rows = [(0, "공동 👩🏽‍💻"), (1, "한글"), (2, "숨겨진 행")].map {
        WorkspaceRow(depth: $0.0, content: [.init(type: .text, text: $0.1)])
    } + (1...80).map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: "안건 \($0)")]) }
    let document = try store.create(.document, name: "협업", parent: nil, rows: rows)
    let other = try store.create(.document, name: "개인", parent: nil)
    let host = WorkspaceWindow(store: store)
    defer { host.window?.close() }
    try host.start()
    try host.openDocument(document.id)
    let editor = host.editor!
    editor.allowsMotion = false
    let ui = host.detail.presence
    precondition(ui.avatars.isHidden && ui.share.isHidden && ui.snapshot(for: host) == nil)
    let me = UUID().uuidString
    ui.configure(email: "a@example.invalid", role: "owner", userID: me)
    precondition(ui.memberColors()[me] == ui.account?.color)
    host.window?.contentView?.layoutSubtreeIfNeeded()
    editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
    precondition(!ui.avatars.isHidden && !ui.share.isHidden && ui.share.target === host)
    precondition(ui.share.action == #selector(host.shareWorkspace(_:)))
    func visibleButtons() -> [NSButton] { checkPresenceButtons(in: host) }
    let solo = visibleButtons()
    precondition(solo.count == 1 && solo[0].image != nil && solo[0].toolTip == "참여자 1명 보기")
    precondition(ui.avatars.bounds.width == 26 && solo[0].frame.width == 26)
    let ownRole = "a@example.invalid · 나 · " + ui.account!.roleTitle
    precondition(ui.avatars.participantMenu()?.items.map(\.title) == [ownRole])

    let now = ProcessInfo.processInfo.systemUptime
    precondition(ui.activity(active: true, now: now) == .viewing)
    precondition(ui.activity(active: true, now: now + 61) == .idle)
    precondition(ui.activity(active: false, now: now) == .idle)
    editor.setSelectedRange(NSRange(location: 1, length: editor.lines[1].start + 2))
    let selected = ui.snapshot(for: host)!
    precondition(selected.clientID == ui.clientID && selected.documentID == document.id)
    precondition(selected.rowID == rows[0].id && selected.endRowID == rows[1].id)
    precondition(selected.offset == 1 && selected.endOffset == 3 && !selected.outline)
    precondition(editor.presencePosition(line: 0, offset: 4) == 3)
    precondition(editor.presencePosition(line: 1, offset: 2) == editor.lines[1].start)
    precondition(editor.presencePosition(line: 1, offset: Int.max) == editor.lines[1].start + 4)
    editor.toggleOutlineMode(nil)
    precondition(ui.snapshot(for: host)?.outline == true)
    editor.toggleOutlineMode(nil)

    let remote = UUID().uuidString
    let client = UUID().uuidString
    func peer(_ index: Int, id: String = client, user: String = remote,
              doc: String = document.id, view: String? = nil) -> PresencePeer {
        let row = rows[index].id
        let location = PresenceLocation(clientID: id, documentID: doc, rowID: row, offset: 0,
                                        endRowID: row, endOffset: 1, outline: false, viewport: view,
                                        activity: .editing, pointerRowID: row, pointerOffset: 2)
        return PresencePeer(location: location, userID: user, email: "b@example.invalid", role: "editor")
    }
    let first = peer(1)
    try checkPresenceEncoding(first)
    let second = peer(2, id: UUID().uuidString)
    let alias = PresencePeer(location: second.location, userID: UUID().uuidString,
                             email: "b@other.invalid", role: "viewer")
    ui.update(peers: [alias, first], in: host)
    precondition(ui.name(for: first) == first.email && ui.name(for: alias) == alias.email)
    precondition(ui.description(for: alias).contains(CollaborationRole.viewer.title))
    let promoted = PresencePeer(location: alias.location, userID: alias.userID, email: alias.email, role: "editor")
    let previousColor = ui.color(for: alias.clientID)
    let shared = String(repeating: "a", count: 22)
    let groupA = shared + String(repeating: "b", count: 15)
    let groupB = shared + String(repeating: "c", count: 15)
    let extra = peer(2, id: UUID().uuidString)
    let fourth = peer(1, id: UUID().uuidString, user: UUID().uuidString)
    let fifth = peer(2, id: UUID().uuidString, user: UUID().uuidString)
    let separate = [first, extra, alias, fourth, fifth].enumerated().map { index, peer in
        let group = index < 3 ? groupA : groupB
        return PresencePeer(location: peer.location, userID: peer.userID,
                            email: group + peer.userID.prefix(8) + "@example.invalid", role: peer.role)
    }
    ui.update(peers: separate, in: host)
    // Two windows of one account share a face, even when the display names collide.
    precondition(visibleButtons().compactMap { ($0 as? PresenceAvatar)?.person }.count == 4)
    let labels = separate.map { ui.name(for: $0) }
    precondition(Set(labels).count == 5 && labels[0].prefix(2) != labels[2].prefix(2))
    ui.update(peers: separate.reversed(), in: host)
    precondition(separate.map { ui.name(for: $0) } == labels)
    ui.update(peers: [alias, first], in: host)
    ui.update(peers: [first, promoted], in: host)
    precondition(ui.description(for: promoted).contains(CollaborationRole.editor.title))
    precondition(ui.color(for: promoted.clientID) == previousColor)
    let sameUser = peer(2, id: UUID().uuidString, user: me)
    ui.update(peers: [first, first, second, sameUser, peer(0, id: ui.clientID),
                      peer(0, id: UUID().uuidString, doc: other.id)], in: host)
    precondition(ui.peers.count == 3 && ui.name(for: first) != ui.name(for: second))
    precondition(ui.name(for: sameUser).contains("다른 창"))
    precondition(ui.color(for: first.clientID) != ui.color(for: second.clientID))
    let firstWindow = min(first.clientID, second.clientID)
    precondition(ui.memberColors()[me] == ui.color(for: ui.clientID))
    precondition(ui.memberColors()[remote] == ui.color(for: firstWindow))
    let colors = PresencePerson.colors(for: [second.person, ui.account!, first.person, sameUser.person])
    precondition(colors.allSatisfy { ui.color(for: $0.key) == $0.value })
    precondition(ui.description(for: first).contains("2행"))
    host.window?.contentView?.layoutSubtreeIfNeeded()
    let image = editor.bitmapImageRepForCachingDisplay(in: editor.visibleRect)!
    editor.cacheDisplay(in: editor.visibleRect, to: image)
    let controls = visibleButtons()
    precondition(controls.contains { $0.toolTip == "참여자 2명 보기" })
    precondition(controls.count == 3 && controls.contains { $0.accessibilityLabel()?.contains("내 다른 창") == true })
    precondition(controls.filter { $0.accessibilityLabel()?.contains("따라가기") == true }.count == 2)
    let representative = controls.compactMap { $0 as? PresenceAvatar }.first { $0.person?.userID == remote }!
    precondition(representative.person?.clientID == firstWindow)
    representative.performClick(nil)
    precondition(ui.followingID == firstWindow)
    ui.toggleFollowing(firstWindow)
    let roster = ui.avatars.participantMenu()!
    precondition(roster.items.first?.title == ownRole)
    precondition(roster.items.compactMap { $0.representedObject as? String } == ui.peers.map(\.clientID))
    if let window = host.window, let view = window.contentView {
        let previous = view.bounds.size
        window.setContentSize(window.contentMinSize)
        view.layoutSubtreeIfNeeded()
        let frame = view.convert(ui.share.bounds, from: ui.share)
        let bar = host.paneView.toolbar.emptyBar
        let tools = view.convert(bar.dropBounds, from: bar)
        precondition(ui.share.image != nil && ui.share.imagePosition == .imageOnly)
        precondition(view.bounds.contains(frame) && frame.width >= 26 && frame.height >= 26)
        precondition(ui.share.isDescendant(of: host.paneView.toolbar) && frame.minX >= tools.maxX)
        precondition(!visibleButtons().isEmpty && ui.avatars.bounds.width >= 45)
        let center = CGPoint(x: frame.midX, y: frame.midY)
        precondition(view.hitTest(view.convert(center, to: view.superview)) === ui.share)
        window.setContentSize(previous)
        view.layoutSubtreeIfNeeded()
    }

    editor.setSelectedRange(NSRange(location: 0, length: 0))
    editor.collapseRow(nil)
    precondition(editor.lines.index(ofRow: 2) == nil)
    // The menu still targets each individual window, including a non-representative one.
    let target = roster.items.firstIndex { $0.representedObject as? String == second.clientID }!
    roster.performActionForItem(at: target)
    precondition(editor.lines.index(ofRow: 2) != nil && ui.followingID == second.clientID)
    precondition(visibleButtons().contains { $0.toolTip?.contains("중단 (Esc)") == true })
    precondition(editor.selectedRange() == NSRange(location: 0, length: 0))
    editor.cancelOperation(nil)
    precondition(ui.followingID == nil && !editor.isOutlineMode)
    precondition(visibleButtons().count == controls.count)
    ui.update(peers: [peer(1, view: rows[70].id)], in: host)
    let overlay = editor.subviews.compactMap { $0 as? PeerOverlay }.first!
    ui.toggleFollowing(client)
    precondition(editor.visibleRect.minY > 0 && ui.snapshot(for: host)?.viewport != nil)
    precondition(overlay.frame == editor.visibleRect && overlay.bounds == editor.visibleRect)
    precondition(editor.workspaceRowID == rows[0].id && !host.window!.isDocumentEdited)
    ui.update(peers: [peer(0)], in: host)
    precondition(editor.visibleRect.minY < 45)
    ui.update(peers: [], in: host)
    precondition(ui.peers.isEmpty && ui.followingID == nil && overlay.superview == nil)
    precondition(visibleButtons() == solo)
    precondition(ui.memberColors()[me] == ui.account?.color && ui.memberColors()[remote] == nil)

    let here = NSRange(location: NSNotFound, length: 0)
    editor.setMarkedText("값", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(ui.activity(active: true, now: ProcessInfo.processInfo.systemUptime) == .editing)
    precondition(ui.snapshot(for: host)?.offset == 0 && editor.hasMarkedText())
    precondition(editor.presencePosition(line: 0, offset: 0) == 0)
    precondition(editor.presencePosition(line: 0, offset: 1) == 2)
    precondition(editor.presencePosition(line: 1, offset: 0) == editor.lines[1].start + 1)
    ui.update(peers: [peer(4)], in: host)
    editor.cacheDisplay(in: editor.visibleRect, to: image)
    ui.toggleFollowing(client)
    precondition(editor.hasMarkedText() && ui.followingID == nil)
    editor.finishComposition()
    precondition(ui.rowIndex(rows[1].id) == 1)
    editor.insertNewline(nil)
    precondition(ui.rowIndex(rows[1].id) == 2)
    precondition(ui.rowIndex(editor.workspaceRowID!) == 1)
    editor.undo(nil)
    precondition(ui.rowIndex(rows[1].id) == 1)
    ui.toggleFollowing(client)
    editor.insertText("확인", replacementRange: here)
    precondition(ui.followingID == nil)
    precondition(ui.activity(active: true, now: ProcessInfo.processInfo.systemUptime) == .editing)
    ui.interact()
    precondition(ui.activity(active: true, now: ProcessInfo.processInfo.systemUptime) == .viewing)
    let previousOverlay = editor.subviews.compactMap { $0 as? PeerOverlay }.first!
    try host.openDocument(other.id)
    precondition(previousOverlay.superview == nil)
    precondition(editor.presence == nil && ui.peers.isEmpty && ui.snapshot(for: host)?.documentID == other.id)
    precondition(visibleButtons() == solo)
    try checkPeerCarets(in: host)
    try checkSplitPresence(in: host)
    ui.configure(email: nil, role: nil)
    host.window?.contentView?.layoutSubtreeIfNeeded()
    precondition(ui.memberColors().isEmpty)
    precondition(ui.avatars.participantMenu() == nil)
    precondition(ui.snapshot(for: host) == nil && ui.share.isHidden && ui.avatars.isHidden)
    print("협업자 표시, 한글 조합·행 선택, 다른 창, 따라가기와 문서 전환 검사 통과")
}

private func checkPresenceEncoding(_ peer: PresencePeer) throws {
    let payload = try JSONEncoder().encode(peer.location)
    var object = try JSONSerialization.jsonObject(with: payload) as! [String: Any]
    precondition(object["email"] == nil && object["userID"] == nil && object["text"] == nil)
    object["email"] = peer.email
    object["userID"] = peer.userID
    object["role"] = peer.role
    func decode() throws -> PresencePeer {
        try JSONDecoder().decode(PresencePeer.self, from: JSONSerialization.data(withJSONObject: object))
    }
    let result = try decode()
    precondition(result == peer)
    object["pointerOffset"] = nil
    precondition((try? decode()) == nil)
    object["pointerRowID"] = nil
    object["offset"] = -1
    precondition((try? decode()) == nil)
    object["offset"] = 0
    object["role"] = "unknown"
    precondition((try? decode()) == nil)
}
