import Foundation

@MainActor
struct TransferContext {
    let owner: WorkspaceStore
    let origin: WorkspaceChoice?
    let source: OpenWorkspace
    let target: OpenWorkspace
    let destination: WorkspaceChoice
    let library: WorkspaceLibrary

    func check(_ service: DesktopService, plan: TransferPlan? = nil) throws -> String {
        try Task.checkCancellation()
        guard service.opened?.store === owner, service.library === library, !library.offline else {
            throw AccountError.authentication
        }
        _ = try service.requireStore(organize: owner === source.store || owner === target.store)
        return try checkPackages(service, plan: plan)
    }

    func checkPackages(_ service: DesktopService, plan: TransferPlan? = nil) throws -> String {
        guard (origin == nil) == (source.store === owner),
              source.store.id != target.store.id, source.binding.workspace != destination.id,
              target.binding.workspace == destination.id, target.binding.account?.organizationID == destination.organizationID,
              source.binding.account?.localOnly == target.binding.account?.localOnly,
              let group = library.profile.organizationsByID[destination.organizationID] else {
            throw WorkspaceIssue("두 워크스페이스의 동기화 상태를 확인하세요.")
        }
        if let origin {
            guard origin.copy?.matches(source) == true, origin.id == source.binding.workspace,
                  try library.currentChoice(origin).name == origin.name else { throw AccountError.transfer("changed") }
        }
        let choices = library.choices
        for space in [source, target] {
            let access = library.access(for: space.binding, at: space.store.url)
            guard let account = space.binding.account, account.userID == library.api.userID,
                  account.documentID == nil, space.binding.server == library.api.server,
                  let membership = library.profile.organizationsByID[account.organizationID],
                  membership.role != "guest", membership.allowsWorkspace(access), access?.canOrganize != false,
                  let choice = choices.first(where: { $0.id == space.binding.workspace }),
                  choice.copy?.localID == space.store.id, choice.copy?.isRecovery != true,
                  choice.organizationID == membership.id, try WorkspaceStore.readBinding(space.store.db) == space.binding
            else { throw AccountError.rejected(403) }
            if space.store === owner {
                guard !service.paused, (service.sync == nil) == account.localOnly else { throw SyncFailure.busy }
            } else if let cached = service.background[space.store.id] {
                guard cached.workspace.store === space.store else { throw WorkspaceStoreError.conflict }
            }
            let location = SyncLocation(store: space.store, binding: space.binding)
            if !account.localOnly, UserDefaults.standard.bool(forKey: location.pauseKey) { throw SyncFailure.busy }
        }
        let current = try library.currentChoice(destination)
        guard current.name == destination.name,
              destination.copy == nil || destination.copy?.localID == target.store.id else {
            throw AccountError.transfer("changed")
        }
        if let plan {
            try plan.check(source.store, target.store)
            try sourceTabs(service)?.checkTransferEditors(plan.items)
        }
        let personal = group.id == library.profile.personalOrganizationID
        let organization = personal ? "개인" : library.profile.organizationTitle(group)
        return organization + "  ›  " + current.name
    }

    func sourceTabs(_ service: DesktopService) -> TabStore? {
        if source.store === owner { return service.tabs }
        return service.background[source.store.id]?.tabs
    }

    func sourceDrafts(_ service: DesktopService) throws -> DesktopPrivateTabs {
        guard source.binding.account?.organizationID == library.profile.personalOrganizationID else {
            throw AccountError.notFound
        }
        if source.store === owner {
            guard let current = service.privateSpace else { throw SyncFailure.busy }
            return current
        }
        let cached = service.background[source.store.id]
        if let drafts = cached?.drafts { return drafts }
        return DesktopPrivateTabs(store: source.store, service: service, tabs: cached?.tabs ?? TabStore())
    }

    func endpoint(for space: OpenWorkspace) throws -> SyncEndpoint? {
        guard let binding = try space.store.syncBinding() else { return nil }
        guard binding == space.binding else { throw AccountError.transfer("changed") }
        return try SyncEndpoint(api: library.api, binding: binding, accessChecks: library.workspaceChecks)
    }

    private func synchronize(_ space: OpenWorkspace, service: DesktopService) async throws {
        _ = try check(service)
        if space.store === owner {
            guard let worker = service.sync else { throw SyncFailure.busy }
            worker.wake()
        } else if let cached = service.background[space.store.id] {
            guard let worker = cached.worker else { throw SyncFailure.busy }
            worker.wake()
        } else {
            guard let endpoint = try endpoint(for: space) else { throw SyncFailure.busy }
            try await WorkspaceSync(store: space.store, endpoint: endpoint).synchronize()
        }
    }

    func synchronize(_ service: DesktopService) async throws {
        await source.store.waitForPendingWrite()
        await target.store.waitForPendingWrite()
        _ = try check(service)
        guard source.binding.account?.localOnly != true else { return }
        try await synchronize(source, service: service)
        try await synchronize(target, service: service)
        try await waitForSync(service) {
            try source.store.pendingSync() == nil && target.store.pendingSync() == nil
        }
    }

    // An already open package owns a sync worker. Wait for that worker to
    // apply changes instead of racing its cursor with a second download.
    private func waitForSync(_ service: DesktopService, ready: () throws -> Bool) async throws {
        for attempt in 0...80 {
            try Task.checkCancellation()
            guard service.opened?.store === owner, service.library === library, !library.offline else { throw SyncFailure.busy }
            if try ready() {
                _ = try check(service)
                return
            }
            if attempt < 80 { try await Task.sleep(for: .milliseconds(100)) }
        }
        throw WorkspaceIssue("동기화를 마친 뒤 다시 시도하세요.")
    }

    func propose(_ plan: TransferPlan, endpoint: SyncEndpoint,
                 service: DesktopService) async throws -> WorkspaceTransferRequest {
        var versions = [String: Int64]()
        for item in plan.items where item.isPrivateEntry {
            let space = try sourceDrafts(service)
            defer { withExtendedLifetime(space) {} }
            versions[item.id] = try await space.privateSync.transferVersion(item, endpoint: endpoint)
            _ = try check(service)
        }
        return try WorkspaceTransferRequest(destination: destination.id, parent: plan.folder?.id,
                                            entries: plan.roots.map(\.id).sorted(),
                                            move: plan.move, sourceSeq: source.store.syncCursor(),
                                            destinationSeq: target.store.syncCursor(), private: versions)
    }

    func commit(_ plan: TransferPlan, service: DesktopService, title: String) async throws -> PanelResult {
        _ = try check(service, plan: plan)
        let ids: [String: String]
        var removed = plan.move
        var message = "‘\(plan.root.name)’ \(plan.verb) 완료"
        if let request = plan.request, let preview = plan.preview {
            guard let endpoint = try endpoint(for: source) else { throw SyncFailure.busy }
            let receipt = try await request.send(from: source.binding.workspace, api: library.api)
            guard receipt.ids == preview.ids, receipt.names == preview.names else { throw AccountError.invalid }
            if request.approval == "request" {
                guard receipt.approvalID != nil else { throw AccountError.invalid }
                return PanelResult(rows: [DesktopRow("관리자에게 \(plan.verb) 승인을 요청했습니다.", title)])
            }
            ids = receipt.ids
            service.changed = true
            removed = plan.move && !receipt.sourceRetained
            guard service.opened?.store === owner else { throw AccountError.authentication }
            do {
                try await refresh(request, receipt: receipt, endpoint: endpoint, service: service)
            } catch {
                message = "전송 완료 · 대상 공간을 열어 결과를 확인하세요."
            }
            if receipt.sourceRetained { message = "대상에 복사했지만 원본은 유지됩니다." }
        } else {
            ids = try plan.commitLocal(source.store, target.store)
        }
        guard service.library === library, service.opened?.store === owner else {
            throw AccountError.authentication
        }
        service.changed = true
        if removed { service.background[source.store.id]?.invalidated = true }
        service.background[target.store.id]?.invalidated = true
        let space = service.spaceNumber(destination.id)
        let from = removed && owner !== source.store ? service.spaceNumber(source.binding.workspace) : 0
        let transferred = plan.roots.compactMap { ids[$0.id] }.map { targetHandle($0, service: service) }
        var rows = [DesktopRow(message, title)]
        if owner !== target.store { rows.append(DesktopRow("대상 워크스페이스 열기", title, op: 162, a: space)) }
        return PanelResult(rows: rows, transferredFrom: from, transferredSpace: space, transferred: transferred)
    }

    func targetHandle(_ id: String, service: DesktopService) -> UInt64 {
        if owner === target.store { return service.number(id) }
        return service.sidebarSpaces.number(id, space: service.spaceNumber(destination.id), service: service)
    }

    private func refresh(_ request: WorkspaceTransferRequest, receipt: WorkspaceTransferResult,
                         endpoint: SyncEndpoint, service: DesktopService) async throws {
        let removed = request.move && !receipt.sourceRetained
        if removed {
            for id in request.private.keys {
                let space = try sourceDrafts(service)
                defer { withExtendedLifetime(space) {} }
                try await space.privateSync.retireTransferred(id, endpoint: endpoint)
            }
            try await synchronize(source, service: service)
        }
        try await synchronize(target, service: service)
        let inserted = Set(receipt.ids.values)
        let deleted = removed ? Set(receipt.ids.keys).subtracting(request.private.keys) : []
        try await waitForSync(service) {
            guard try target.store.syncCursor() > request.destinationSeq,
                  try inserted.isSubset(of: target.store.entries().map(\.id)) else { return false }
            if deleted.isEmpty { return true }
            return try source.store.syncCursor() > request.sourceSeq && deleted.isDisjoint(with: source.store.entries().map(\.id))
        }
    }
}
