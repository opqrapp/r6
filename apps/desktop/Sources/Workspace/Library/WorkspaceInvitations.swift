import AppKit

enum InvitationFocus: Equatable {
    case badge, firstLogin, link
    case joined(String)
}

// The only destination is the signed-in account's inbox on a known server.
struct InvitationLink: Equatable {
    let server: SyncServer?

    var string: String {
        switch server {
        case .prod: "r6://invitations"
        case .beta: "r6://beta/invitations"
        case nil: DocumentLink.scheme + "://invitations"
        }
    }

    init(server: SyncServer? = SyncServer.current) {
        self.server = server
    }

    init?(_ url: URL, channel: AppChannel = .current) {
        switch (channel, url.host) {
        case (.prod, "invitations"): server = .prod
        case (.prod, "beta"): server = .beta
        case (.dev, "invitations"): server = nil
        default: return nil
        }
        guard url.absoluteString == string else { return nil }
    }
}

extension WorkspaceApplication {
    func refreshInvitations(_ library: WorkspaceLibrary, background: Bool) async throws {
        try requireCurrent(library)
        guard !library.offline else { return }
        let incoming = try await library.api.incomingInvitations()
        try requireCurrent(library)
        library.invitations = incoming
        for owner in windows where owner.window?.isExcludedFromWindowsMenu == false {
            owner.rail.refresh()
            let sidebar = owner.panel.organizations
            sidebar.configure()
            if background { sidebar.refreshPending(in: library) }
        }
        guard let owner = windows.first(where: { $0.window?.isKeyWindow == true }) ?? windows.first,
              owner.window?.isExcludedFromWindowsMenu == false else { return }
        let focus = library.invitationFocus
        library.invitationFocus = .badge
        switch focus {
        case .badge: return
        case .joined(let id):
            if library.profile.organizationsByID[id]?.role == "member" {
                revealJoinedOrganization(id, in: owner)
            }
        case .firstLogin, .link:
            if focus == .firstLogin && (incoming.isEmpty || background || owner.panel.mode != .pins) { return }
            owner.window?.makeKeyAndOrderFront(nil)
            if owner.visiblePanel != .organizations { owner.selectPanel(.organizations) }
            owner.panel.organizations.revealInvitations()
            if incoming.isEmpty {
                throw WorkspaceIssue("받은 초대가 없습니다. 초대받은 Google 계정으로 로그인했는지 확인하세요.")
            }
        }
    }

    func acceptOrganizationInvitation(_ invitation: OrganizationInvitation, from owner: WorkspaceWindow,
                                      library: WorkspaceLibrary) async throws {
        try requireCurrent(library)
        guard library.invitations.contains(invitation) else { throw AccountError.notFound }
        let id = invitation.organizationID
        if invitation.replacesShares { try await flushSharedDocuments(id, library: library) }
        try requireCurrent(library)
        guard windows.contains(where: { $0 === owner }) else { throw CancellationError() }
        let documents = library.available.filter { $0.organizationID == id && $0.documentID != nil }
        let targets = try await endingAccess(to: documents, in: library, progress: "조직에 참여하는 중…") {
            try await library.api.acceptInvitation(invitation)
        }
        library.invitations.removeAll { $0.id == invitation.id }
        library.invitationFocus = .joined(id)
        // Closing the last document-only window reopens the personal space.
        // Its first catalog refresh will reveal the new organization.
        for target in targets where windows.contains(where: { $0 === target }) { revoke(target) }
        try requireCurrent(library)
        try await library.refreshForAccessCheck()
        try requireCurrent(library)
        if let window = windows.first(where: { $0 === owner }) ?? windows.first,
           library.profile.organizationsByID[id]?.role == "member" {
            library.invitationFocus = .badge
            revealJoinedOrganization(id, in: window)
        }
    }

    private func revealJoinedOrganization(_ id: String, in owner: WorkspaceWindow) {
        if owner.visiblePanel != .pins { owner.selectPanel(.pins) }
        owner.sidebar.revealOrganization(id)
    }

    private func flushSharedDocuments(_ id: String, library: WorkspaceLibrary) async throws {
        let targets = windows.filter {
            $0.syncUI.binding?.account?.organizationID == id && $0.collaboration.access?.documentID != nil
        }
        for target in targets {
            guard !target.importing, target.window?.attachedSheet == nil else { throw SyncFailure.busy }
            try target.saveAll()
            target.syncUI.requestChanges()
        }
        // Let an active upload finish, without waiting indefinitely for an offline editor.
        for _ in 0..<30 {
            let pending = try targets.contains { target in
                try target.store.pendingSync() != nil || CommentStore(target.store).pending() != nil
            }
            if !pending { return }
            try await Task.sleep(for: .milliseconds(100))
            try requireCurrent(library)
        }
        throw WorkspaceIssue("공유 문서에 미전송 변경이 있습니다. 동기화한 뒤 다시 참여하세요.")
    }
}
