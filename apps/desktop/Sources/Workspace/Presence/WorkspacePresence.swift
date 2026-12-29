import AppKit

/// A window owns one client ID. Its roster and following state belong only to the displayed document.
@MainActor
final class WorkspacePresence {
    let clientID = UUID().uuidString
    let avatars = PresenceAvatars()
    let share = WorkspaceButton()
    private(set) var account: PresencePerson?
    private(set) var peers: [PresencePeer] = []
    private(set) var badges: [PresenceBadge] = []
    private var viewers: [DocumentViewer] = []
    var visit = DocumentVisit()
    private var received: [PresencePeer] = []
    private let cursors = PresenceCursors()
    private(set) var followingID: String?
    private weak var owner: WorkspaceWindow?
    private weak var editor: OutlineEditor?
    private weak var indexedWorkspace: WorkspaceContent?
    private var workspaceID: String?
    private var documentID: String?
    private var lastEdit = -TimeInterval.infinity
    private var lastInteraction = ProcessInfo.processInfo.systemUptime
    private var lastPointer: PresencePoint?
    private var lastTarget: PresencePoint?
    private var rowIDs: [String: UInt64]?
    private var colors: [String: NSColor] = [:]

    func install(for owner: WorkspaceWindow) {
        self.owner = owner
        avatars.presence = self
        avatars.isHidden = true
        share.isHidden = true
        share.image = NSImage(systemSymbolName: "person.2", accessibilityDescription: nil)
        share.imagePosition = .imageOnly
        share.contentTintColor = .secondaryLabelColor
        share.isBordered = false
        share.target = owner
        share.action = #selector(owner.shareWorkspace(_:))
        share.toolTip = "공유하기 · 문서 및 워크스페이스 공유"
        share.setAccessibilityLabel(share.toolTip)
    }

    func configure(email: String?, role: String?, userID: String? = nil) {
        let next = email.map { PresencePerson(clientID: clientID, userID: userID ?? $0, email: $0, role: role) }
        guard account != next else { return }
        let changedAccount = account?.userID != next?.userID
        account = next
        if changedAccount { clear() }
        if role == "viewer" {
            viewers.removeAll()
            rebuildBadges()
        }
        visit.refreshList()
        share.isHidden = next == nil
        didShowDocument()
        avatars.refresh()
    }

    func didShowDocument() {
        guard let owner else { return }
        let shared = owner.current?.isPrivateTab == true ? nil : owner.currentID
        if workspaceID != owner.store.id || documentID != shared {
            clear()
            workspaceID = owner.store.id
            documentID = shared
        }
        if editor !== owner.editor {
            rowIDs = nil
            if followingID != nil { editor?.enclosingScrollView?.layer?.borderWidth = 0 }
        }
        editor?.presence = nil
        editor = account == nil || shared == nil ? nil : owner.editor
        editor?.presence = self
        if avatars.isHidden != (editor == nil) {
            avatars.isHidden = editor == nil
            avatars.superview?.needsLayout = true
        }
        lastTarget = nil
        committed()
        refreshFollowBorder()
    }

    private func clear() {
        visit = DocumentVisit()
        viewers.removeAll()
        badges.removeAll()
        received.removeAll()
        cursors.reset()
        peers.removeAll()
        colors = account.map { [clientID: $0.color] } ?? [:]
        rowIDs = nil
        lastPointer = nil
        interact()
        avatars.refresh()
        editor?.invalidatePeerOverlays()
    }

    private func rebuildBadges() {
        guard let account else { return }
        let windows = peers.map { ($0.person, $0.location.activity == .idle) }
        badges = PresenceBadge.merge(windows: windows, viewers: viewers, excluding: account.userID)
    }

    func update(peers values: [PresencePeer], viewers list: [DocumentViewer]? = nil, in owner: WorkspaceWindow) {
        guard self.owner === owner, let account, let editor, let documentID,
              owner.currentID == documentID, owner.editor === editor else { return }
        var refreshBadges = false
        if let list, account.role == "editor" || account.role == "owner" {
            viewers = list
            refreshBadges = true
        }
        var seen = Set([clientID])
        let incoming = values.prefix(128).filter {
            $0.location.documentID == documentID && seen.insert($0.clientID).inserted
        }.sorted { $0.clientID < $1.clientID }
        if incoming != received {
            received = incoming
            let next = incoming.map { cursors.projected($0, in: owner) }
            let changedPeople = !peers.elementsEqual(next, by: { $0.person == $1.person })
            refreshBadges = refreshBadges || changedPeople || !peers.elementsEqual(next, by: {
                $0.location.activity == $1.location.activity
            })
            if changedPeople {
                colors = PresencePerson.colors(for: [account] + next.map(\.person))
                if list == nil { visit.refreshList() }
            }
            peers = next
            if peers.isEmpty {
                rowIDs = nil
                cursors.reset()
            }
            if let followingID, !seen.contains(followingID) { stopFollowing() }
            if followingID != nil && changedPeople { refreshFollowBorder() }
            editor.invalidatePeerOverlays()
        }
        if refreshBadges {
            rebuildBadges()
            avatars.refresh()
        }
        if let peer = peers.first(where: { $0.clientID == followingID }) { follow(peer) }
        assert(followingID == nil || peers.contains { $0.clientID == followingID })
    }

    func committed() {
        cursors.reset()
        refreshPositions()
    }

    // Reapply the original anchors even when the other window hasn't moved.
    private func refreshPositions(row id: String? = nil) {
        guard !received.isEmpty, let owner, let editor else { return }
        assert(peers.count == received.count)
        for index in received.indices {
            let source = received[index].location
            if let id, source.rowID != id, source.endRowID != id, source.pointerRowID != id { continue }
            peers[index] = cursors.projected(received[index], in: owner)
        }
        editor.invalidatePeerOverlays()
        if let peer = peers.first(where: { $0.clientID == followingID }) { follow(peer) }
    }

    func color(for client: String) -> NSColor {
        colors[client] ?? NSColor(srgbRed: 0.33, green: 0.37, blue: 0.43, alpha: 1)
    }

    func snapshot(for owner: WorkspaceWindow, anchored: Bool = false) -> PresenceLocation? {
        guard self.owner === owner, let editor, owner.editor === editor, let documentID,
              owner.currentID == documentID, !editor.restoringTree, editor.composition.depth == 0,
              !anchored || !owner.store.hasPendingWrite else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        let active = owner.windowIsActive
        let pointer = active ? editor.presencePointer() : nil
        if pointer != lastPointer {
            lastPointer = pointer
            if pointer != nil { lastInteraction = now }
        }
        let state = activity(active: active, now: now)
        guard let point = editor.location(clientID: clientID, documentID: documentID,
                                          activity: state, pointer: pointer) else { return nil }
        return anchored ? cursors.anchored(point, in: owner) : point
    }

    func activity(active: Bool, now: TimeInterval) -> PresenceActivity {
        guard active, now - lastInteraction < 60 else { return .idle }
        return now - lastEdit < 2 || editor?.composition.pending != nil ? .editing : .viewing
    }

    func edited(_ change: WorkspaceChange) {
        guard let editor else { return }
        interact()
        lastEdit = lastInteraction
        var id: String?
        if case .content(let index, _) = change { id = editor.workspace?.ids[editor.outline.rows[index].id] }
        cursors.edited(row: id)
        defer { refreshPositions(row: id) }
        guard rowIDs != nil else { return }
        switch change {
        case .content, .contentRows:
            break
        case .all:
            rowIDs = nil
        case let .replace(start, removed, inserted):
            for item in removed { rowIDs?[item.id] = nil }
            for row in editor.outline.rows[start...].prefix(inserted) {
                if let id = editor.workspace?.ids[row.id] { rowIDs?[id] = row.id }
            }
        }
    }

    // Cache the reverse lookup only while there are other clients. Row moves keep the outline IDs.
    func rowIndex(_ id: String) -> Int? {
        guard let editor, let workspace = editor.workspace else { return nil }
        // Remote text-only updates replace WorkspaceContent but keep the ID at the same index.
        if let known = rowIDs?[id], workspace.ids[known] == id {
            return editor.outline.rows.index(ofID: known)
        }
        if rowIDs == nil || indexedWorkspace !== workspace {
            var ids = [String: UInt64](minimumCapacity: editor.outline.rows.count)
            for row in editor.outline.rows {
                if let key = workspace.ids[row.id] { ids[key] = row.id }
            }
            rowIDs = ids
            indexedWorkspace = workspace
        }
        guard let localID = rowIDs?[id], workspace.ids[localID] == id else { return nil }
        return editor.outline.rows.index(ofID: localID)
    }

    @discardableResult
    func interact() -> Bool {
        lastInteraction = ProcessInfo.processInfo.systemUptime
        lastEdit = -.infinity
        guard followingID != nil else { return false }
        stopFollowing()
        return true
    }

    func toggleFollowing(_ client: String) {
        guard let peer = peers.first(where: { $0.clientID == client }), let editor else { return }
        if followingID == client { stopFollowing(); return }
        guard editor.canFollow, owner?.commentUI.isComposing != true else {
            editor.warn("입력 중인 글자를 확정한 뒤 다시 시도하세요.")
            return
        }
        followingID = client
        lastTarget = nil
        refreshFollowBorder()
        avatars.refresh()
        follow(peer)
    }

    private func follow(_ peer: PresencePeer) {
        let location = peer.location
        let target = PresencePoint(rowID: peer.displayRowID,
                                   offset: location.viewport == nil ? location.endOffset : 0)
        guard target != lastTarget, let editor, editor.canFollow, owner?.commentUI.isComposing != true,
              let row = rowIndex(target.rowID) else { return }
        editor.revealPeer(at: row, offset: target.offset, center: lastTarget == nil || location.viewport != nil)
        lastTarget = target
    }

    private func stopFollowing() {
        followingID = nil
        lastTarget = nil
        refreshFollowBorder()
        avatars.refresh()
    }

    private func refreshFollowBorder() {
        guard let scroll = editor?.enclosingScrollView else { return }
        let peer = peers.first { $0.clientID == followingID }
        if peer != nil { scroll.wantsLayer = true }
        scroll.layer?.borderColor = peer.map { color(for: $0.clientID).cgColor }
        scroll.layer?.borderWidth = peer == nil ? 0 : 2
    }
}
