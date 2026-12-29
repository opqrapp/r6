import AppKit

/// A button belongs to one pane. Never retarget an in-flight action to the
/// window's next active tab, even if both documents have the same title.
@MainActor
struct PublicationTarget {
    let name: String
    let workspaceName: String
    let isPersonal: Bool
    let key: String
    private weak var owner: WorkspaceWindow?
    private weak var space: PaneWorkspace?
    private weak var session: DocumentSession?
    private let binding: SyncBinding
    private let path: String

    init?(owner: WorkspaceWindow, content: PaneContent) {
        let space = content.space
        let id = content.session.id
        guard let binding = space.sync.binding, let account = binding.account, !account.localOnly,
              account.documentID == nil, let library = owner.finding.application?.current,
              binding.server == library.api.server, library.api.userID == account.userID,
              UUID(uuidString: id)?.uuidString == id,
              let organization = library.profile.managedOrganization(account.organizationID),
              organization.allowsWorkspace(space.access),
              let name = space.names[id] else { return nil }
        switch content.visibility {
        case .draft: return nil
        case .personal:
            guard account.organizationID == library.profile.personalOrganizationID else { return nil }
            isPersonal = true
        case .workspace:
            guard space.byID[id]?.kind == .document else { return nil }
            isPersonal = false
        }
        self.owner = owner
        self.session = content.session
        self.space = space
        self.binding = binding
        self.name = name
        workspaceName = library.profile.organizationTitle(organization) + " › " + space.name
        path = (isPersonal ? "private-publications/" : "publications/") + id
        key = [binding.server, account.userID, account.organizationID, binding.workspace, path].joined(separator: "\n")
    }

    private func endpoint() throws -> SyncEndpoint {
        guard let owner, let space, let session, let library = owner.finding.application?.current,
              let content = owner.panes.contents.values.first(where: { $0.session === session && $0.space === space }),
              PublicationTarget(owner: owner, content: content)?.key == key else {
            throw PublicationFailure.conflict
        }
        return try SyncEndpoint(api: library.api, binding: binding)
    }

    // Check only this document. A failed upload in another document must not
    // prevent withdrawing an existing edition or changing its access policy.
    private func synchronizedRevision() throws -> String {
        guard let space, let session, !session.dirty, !session.privateActionPending,
              session.editors.allSatisfy({ $0.canFollow && !$0.isPreparingImagePaste }) else {
            throw PublicationFailure.pending
        }
        if space.sync.paused { throw WorkspaceIssue("동기화를 재개한 뒤 다시 확인하세요.") }
        guard space.sync.running else { throw PublicationFailure.pending }
        let store = session.privateStore ?? space.store
        let id = session.id
        guard !store.hasPendingWrite, try store.privateRevision(id) == session.revision else {
            throw PublicationFailure.pending
        }
        if isPersonal {
            let version = try store.privateTabVersion(id)
            guard version.remote > 0, version.pending == nil, version.local == session.revision else {
                space.privateSync.wake()
                throw PublicationFailure.pending
            }
            return String(version.remote)
        }
        guard let version = try store.syncVersion(id),
              try store.db.one("SELECT EXISTS(SELECT 1 FROM sync_pending WHERE entry=?)", [id],
                               { try $0.number(0) }) == 0 else {
            space.sync.requestChanges()
            throw PublicationFailure.pending
        }
        return version
    }

    func load(preview: Bool = false) async throws -> PublicationState {
        let remote = try endpoint()
        let revision = preview ? try synchronizedRevision() : nil
        let state = try await remote.publication(path, preview: preview)
        try Task.checkCancellation()
        _ = try endpoint()
        if let revision {
            guard state.current?.revision == revision, try synchronizedRevision() == revision else {
                if isPersonal { space?.privateSync.wake() }
                else { space?.sync.requestChanges() }
                throw PublicationFailure.conflict
            }
        }
        return state
    }

    func submit(_ request: PublicationRequest) async throws -> PublicationState {
        let remote = try endpoint()
        if request.changesContent {
            _ = try synchronizedRevision()
            guard let source = request.source, PublicationSnapshot.isDigest(source) else {
                throw PublicationFailure.conflict
            }
        }
        return try await remote.publication(path, mutation: request)
    }
}

extension SyncEndpoint {
    func publication(_ path: String, preview: Bool = false,
                     mutation: PublicationRequest? = nil) async throws -> PublicationState {
        let query = preview ? [URLQueryItem(name: "preview", value: "1")] : []
        var message = try request(mutation == nil ? "GET" : "PUT", path, query: query)
        if let mutation {
            message.setValue("application/json", forHTTPHeaderField: "Content-Type")
            message.httpBody = try JSONEncoder().encode(mutation)
        }
        do {
            // At most two complete editions plus their file metadata. Preview
            // responses never contain the files themselves.
            let file = try await download(message, maximum: preview ? 160 << 20 : 4096)
            defer { try? FileManager.default.removeItem(at: file) }
            let data = try Data(contentsOf: file, options: .mappedIfSafe)
            return try PublicationState.decode(data, server: binding.server, preview: preview)
        } catch WorkspaceStoreError.conflict {
            throw PublicationFailure.conflict
        } catch SyncFailure.rejected(404) {
            throw WorkspaceIssue("문서의 첫 동기화와 서버의 웹 게시 지원 여부를 확인하세요.")
        } catch SyncFailure.rejected(403) {
            throw WorkspaceIssue("이 문서를 게시하거나 관리할 권한이 없습니다.")
        } catch SyncFailure.size {
            throw WorkspaceIssue("문서가 웹에 게시할 수 있는 크기를 넘었습니다.")
        } catch SyncFailure.storage {
            throw AccountError.storageLimit
        } catch SyncFailure.authentication {
            throw AccountError.authentication
        } catch SyncFailure.rejected(let code) {
            throw AccountError.rejected(code)
        } catch {
            if mutation != nil { throw PublicationFailure.uncertain }
            throw error
        }
    }
}
