import Foundation

struct OpenWorkspace {
    let store: WorkspaceStore
    let lease: WorkspaceLease
    let binding: SyncBinding
}

extension WorkspaceLibrary {
    var personalDefault: WorkspaceChoice? {
        choices.first {
            $0.isDefault && $0.organizationID == profile.personalOrganizationID &&
                $0.copy?.isRecovery != true && ($0.remote != nil || $0.copy?.remoteID != nil)
        }
    }

    func installDefaultCopy(_ remote: AccountWorkspace) async throws -> OpenWorkspace {
        let target = try binding(for: remote)
        let url = try destination(remote.name)
        if target.account?.localOnly == true {
            let store = try WorkspaceStore(url: url, create: true)
            try store.createWelcomeDocument()
            try store.enableSync(server: api.server, workspace: remote.id, publish: true, account: target.account)
        } else {
            guard remote.published else { throw AccountError.invalid }
            try await SyncDownload.save(SyncEndpoint(api: api, binding: target), to: url)
        }
        return try await open(url, asDefault: remote, confirm: { _ in true })
    }

    nonisolated static func isValidName(_ name: String) -> Bool {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // A combining mark can join a separator into a single Swift Character.
        let scalars = title.unicodeScalars
        return !title.isEmpty && title.utf8.count <= 180 && scalars.first != "." &&
            !scalars.contains { $0 == "/" || $0 == "\\" || $0 == ":" } &&
            title.rangeOfCharacter(from: .controlCharacters) == nil
    }

    func create(name: String, organizationID: String, source: URL? = nil) async throws -> OpenWorkspace {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidName(title), profile.managedOrganization(organizationID) != nil else {
            throw WorkspaceStoreError.invalidEntry
        }
        // Opening a file or a shared link can bypass the usual first-login window.
        if !profile.personalOrganizationID.isEmpty, personalDefault == nil {
            let primary = try await openDefault()
            try Task.checkCancellation()
            guard profile.managedOrganization(organizationID) != nil else { throw AccountError.notFound }
            if organizationID == profile.personalOrganizationID, personalDefault?.name.workspaceNameKey == title.workspaceNameKey {
                guard source == nil else { throw WorkspaceStoreError.conflict }
                return primary
            }
        }
        let url = try destination(title)
        let store: WorkspaceStore
        if let source {
            let lease = try WorkspaceLease(url: source)
            try withExtendedLifetime(lease) {
                guard try WorkspaceStore.connection(at: source) == nil else { throw WorkspaceStoreError.conflict }
                try FileManager.default.copyItem(at: source, to: url)
            }
            let duplicate = try WorkspaceStore(url: url, create: false)
            guard try WorkspaceStore.readBinding(duplicate.db) == nil else { throw WorkspaceStoreError.conflict }
            try duplicate.db.run("UPDATE workspace SET id=?,name=?", [UUID().uuidString, title])
            store = try WorkspaceStore(url: url, create: false)
        } else {
            store = try WorkspaceStore(url: url, create: true)
        }
        if WorktreeProfile.current?.isSync != false { try store.checkSeedSize() }
        let item = WorkspaceCopy(name: title, path: store.url.path, localID: store.id, organizationID: organizationID,
                                 requestID: UUID().uuidString, remoteID: nil, isRecovery: false)
        // Persist before POST. A lost reply must not create a second remote workspace.
        try remember(item)
        return try await resume(item)
    }

    func resume(_ item: WorkspaceCopy) async throws -> OpenWorkspace {
        try checkLocation(item)
        guard item.remoteID == nil else { return try await open(item.url, confirm: { _ in false }) }
        guard profile.managedOrganization(item.organizationID) != nil else { throw AccountError.notFound }
        let lease = try WorkspaceLease(url: item.url)
        // A rejected retry must not leave an invisible registration blocking organization deletion.
        if let existing = try WorkspaceStore.connection(at: item.url, matching: item.localID) {
            let account = WorkspaceAccount(userID: api.userID, organizationID: item.organizationID,
                                           localOnly: WorktreeProfile.current?.isSync == false)
            guard existing.server == api.server, existing.account == account else { throw WorkspaceStoreError.conflict }
        }
        let registered = try await api.register(organizationID: item.organizationID,
                                                name: item.name, requestID: item.requestID)
        try Task.checkCancellation()
        let target = try binding(for: registered)
        let previous = try WorkspaceStore.connection(at: item.url)
        guard previous == target || (previous == nil && !registered.published) else {
            throw WorkspaceStoreError.conflict
        }
        let store = try WorkspaceStore(url: item.url, create: false)
        guard store.id == item.localID else { throw WorkspaceStoreError.conflict }
        try store.enableSync(server: target.server, workspace: registered.id, publish: true, account: target.account)
        var finished = item
        finished.remoteID = registered.id
        finished.name = registered.name
        finished.access = registered.access
        try remember(finished)
        return OpenWorkspace(store: store, lease: lease, binding: target)
    }

    func open(_ location: URL, asDefault remoteDefault: AccountWorkspace? = nil,
              downloadedAsRecovery: Bool? = nil, confirm: (String) -> Bool) async throws -> OpenWorkspace {
        try Task.checkCancellation()
        let url = try WorkspaceStore.packageRoot(at: location)
        let lease = try WorkspaceLease(url: url)
        guard let existing = try WorkspaceStore.connection(at: url), existing.server == api.server else {
            throw WorkspaceIssue("현재 계정의 서버에 연결된 워크스페이스가 아닙니다.")
        }
        if let account = existing.account {
            guard account.userID == api.userID, account.localOnly == (WorktreeProfile.current?.isSync == false),
                  profile.organizations.contains(where: { $0.id == account.organizationID }) else {
                throw AccountError.notFound
            }
        }
        let known = copies.first { $0.path == url.path && $0.remoteID == existing.workspace }
        var title = remoteDefault?.name ?? known?.name
        var access = remoteDefault?.access ?? known?.access
        var isDefault = remoteDefault != nil || known?.isDefault == true
        // A download can finish after reconnecting, before the catalog notices.
        let downloaded = downloadedAsRecovery != nil
        let target: SyncBinding
        if let remoteDefault {
            target = try binding(for: remoteDefault)
            guard existing == target else { throw WorkspaceStoreError.conflict }
        } else if offline && !downloaded {
            guard let known, known.organizationID == existing.account?.organizationID else {
                throw WorkspaceIssue("처음 여는 사본은 인터넷 연결 후 확인해야 합니다.")
            }
            target = existing
        } else {
            let remote = try await verifiedWorkspace(existing.workspace)
            try Task.checkCancellation()
            target = try binding(for: remote)
            title = remote.name
            access = remote.access
            isDefault = remote.isDefault ?? isDefault
            if existing.account == nil {
                guard remote.published, remote.canMigrateLocalV2 else {
                    throw WorkspaceIssue("이 사본의 이전 계정을 확인할 수 없습니다. 미전송 편집은 보존됩니다.")
                }
                guard confirm("이전 사본을 백업하고 이 계정으로 연결합니다. 미전송 편집도 이 조직에 전송됩니다.")
                else { throw CancellationError() }
                try Task.checkCancellation()
                let backup = try destination("이전 사본 백업")
                try FileManager.default.copyItem(at: url, to: backup)
                let old = try WorkspaceStore(url: url, create: false)
                try old.migrateAccount(api: api, workspace: remote)
            } else if existing != target {
                throw AccountError.notFound
            }
        }
        try Task.checkCancellation()
        guard try WorkspaceStore.connection(at: url) == target, let account = target.account else {
            throw WorkspaceStoreError.conflict
        }
        let store = try WorkspaceStore(url: url, create: false)
        if existing.account != nil, known?.localID != store.id {
            guard !offline || downloaded, remoteDefault == nil || known == nil else { throw WorkspaceStoreError.conflict }
            guard confirm("이 위치의 사본을 연결하면 미전송 편집도 이 조직에 전송됩니다.") else {
                throw CancellationError()
            }
        }
        let recovery = downloadedAsRecovery ?? known?.isRecovery ?? copies.contains {
            $0.remoteID == existing.workspace && $0.path != url.path && $0.isRecovery != true
        }
        isDefault = isDefault && !recovery && account.organizationID == profile.personalOrganizationID
        if isDefault {
            guard account.documentID == nil, access == nil || access?.role == .owner else { throw AccountError.notFound }
        }
        if !recovery && account.documentID == nil { try store.keepLegacyPersonalDocuments() }
        try remember(WorkspaceCopy(name: title ?? store.name, path: store.url.path, localID: store.id,
                                   organizationID: account.organizationID, requestID: known?.requestID ?? UUID().uuidString,
                                   remoteID: existing.workspace, isDefault: isDefault ? true : nil,
                                   isRecovery: recovery, access: access))
        return OpenWorkspace(store: store, lease: lease, binding: target)
    }
}

extension WorkspaceLibrary {
    func binding(for workspace: AccountWorkspace) throws -> SyncBinding {
        guard let group = profile.organizations.first(where: { $0.id == workspace.organizationID }),
              group.allowsWorkspace(workspace.access) else {
            throw AccountError.notFound
        }
        let account = WorkspaceAccount(userID: api.userID, organizationID: workspace.organizationID,
                                       localOnly: WorktreeProfile.current?.isSync == false, documentID: workspace.documentID)
        return SyncBinding(server: api.server, workspace: workspace.id, account: account)
    }

    func download(_ workspace: AccountWorkspace, to url: URL, asRecovery: Bool = true) async throws -> OpenWorkspace {
        let endpoint = try SyncEndpoint(api: api, binding: binding(for: workspace))
        try await SyncDownload.save(endpoint, to: url)
        try Task.checkCancellation()
        return try await open(url, downloadedAsRecovery: asRecovery, confirm: { _ in true })
    }
}

extension WorkspaceStore {
    func createWelcomeDocument() throws {
        let lines: [(Int, String)] = [
            (0, "파도파도에 오신 것을 환영합니다."),
            (1, "떠오른 생각을 한 줄씩 적어 보세요. Return을 누르면 다음 항목이 생깁니다."),
            (1, "Tab으로 세부 내용을 넣고 Shift + Tab으로 한 단계 위로 옮길 수 있어요."),
            (0, "이번 주에 해 보고 싶은 일"),
            (1, "아침에 동네 한 바퀴 걷기"),
            (1, "읽고 싶은 책 한 권 고르기"),
            (0, "이 문서를 자유롭게 고쳐 보세요. 변경 내용은 자동으로 저장됩니다.")
        ]
        let rows = lines.map { WorkspaceRow(depth: $0.0, content: [.init(type: .text, text: $0.1)]) }
        _ = try create(.document, name: "파도파도 소개", parent: nil, rows: rows)
    }
}
