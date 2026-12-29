import AppKit

extension WorkspaceWindow {
    func startWorkspaceTransfer(from: SidebarSpace, entries: [WorkspaceEntry], to: SidebarSpace,
                                destination: WorkspaceEntry?, move: Bool, completion: @escaping (Bool) -> Void) {
        guard let app = finding.application, let first = from.choice, let last = to.choice,
              sidebar.canTransfer(from: from, to: to) else { completion(false); return }
        var finished = false
        app.runOperation(completion: { error in
            if !finished { completion(false) }
            if let error, !(error is CancellationError) { app.report(error) }
        }) { [self] library in
            defer { if !finished { completion(false); finished = true } }
            try app.requireOpen(self, library: library)
            let source = try await TransferWorkspace.open(first, app: app, library: library)
            let target = try await TransferWorkspace.open(last, app: app, library: library)
            guard (source.endpoint == nil) == (target.endpoint == nil), source.store.id != target.store.id else {
                throw WorkspaceIssue("두 워크스페이스의 동기화 설정을 확인하세요.")
            }
            let initial = try await source.prepare(entries, remotePreview: first.copy == nil)
            try await target.synchronize()
            let transfer = WorkspaceTransfer(owner: self, app: app, library: library, source: source,
                                             target: target, folder: destination, move: move)
            try await transfer.run(initial) {
                finished = true
                completion(true)
            }
        }
    }
}

@MainActor
private struct WorkspaceTransfer {
    let owner: WorkspaceWindow
    let app: WorkspaceApplication
    let library: WorkspaceLibrary
    let source: TransferWorkspace
    let target: TransferWorkspace
    let folder: WorkspaceEntry?
    let move: Bool

    func run(_ initial: [WorkspaceEntry], committed: () -> Void) async throws {
        var included = [WorkspaceEntry]()
        while true {
            try checkAccess()
            guard let window = owner.window else { return }
            var review = try proposal(initial, included: included)
            if let endpoint = source.endpoint {
                do { try await preview(&review, endpoint: endpoint) }
                catch AccountError.transfer("transfer-guest") {
                    try checkAccess()
                    _ = try await review.present(on: window, blocked: true)
                    return
                }
            }
            try check(review)
            if review.result?.approval == "pending", let id = review.result?.approvalID {
                try await review.pending(id, from: source, on: window, api: library.api)
                return
            }
            switch try await review.present(on: window) {
            case .cancel: return
            case .include(let item):
                guard !review.items.contains(where: { $0.id == item.id }) else { throw AccountError.invalid }
                included.append(item)
            case .exclude(let id):
                included.removeAll { $0.id == id }
            case .confirm:
                await source.store.waitForPendingWrite()
                await target.store.waitForPendingWrite()
                try check(review)
                try await commit(review, on: window, committed: committed)
                return
            }
        }
    }

    private func checkAccess() throws {
        try app.requireOpen(owner, library: library)
        try source.check(library)
        try target.check(library)
    }

    private func proposal(_ initial: [WorkspaceEntry], included: [WorkspaceEntry]) throws -> TransferReview {
        let roots = initial + included
        let items = try source.store.transferSelection(roots)
        try source.checkEditors(Set(items.map(\.id)), save: false)
        if move { try source.store.checkTransferRemoval(items) }
        let title = try target.title(folder, profile: library.profile)
        let detail = TransferReview.scope(from: source.group.id, to: target.group.id,
                                          personal: library.profile.personalOrganizationID, move: move)
        let names = try TransferReview.localNames(roots, parent: folder?.id, entries: target.store.explorerEntries())
        return try TransferReview(roots: roots, items: items, links: source.store.transferLinks(items),
                                  added: Set(included.map(\.id)), title: title, detail: detail, move: move, names: names)
    }

    private func preview(_ review: inout TransferReview, endpoint: SyncEndpoint) async throws {
        var versions = [String: Int64]()
        for item in review.items where item.isPrivateEntry {
            guard source.group.id == library.profile.personalOrganizationID else { throw AccountError.notFound }
            versions[item.id] = try await source.space.privateSync.transferVersion(item, endpoint: endpoint)
        }
        var request = try WorkspaceTransferRequest(destination: target.id, parent: folder?.id,
                                                   entries: review.roots.map(\.id).sorted(), move: move,
                                                   sourceSeq: source.store.syncCursor(),
                                                   destinationSeq: target.store.syncCursor(), private: versions)
        let result = try await request.send(from: source.id, api: library.api)
        guard Set(result.ids.keys) == Set(review.items.map(\.id)), !result.sourceRetained,
              (result.externalLinks > 0) == !review.links.isEmpty,
              [nil, "required", "pending", "approved"].contains(result.approval),
              result.approval != "pending" || result.approvalID != nil else {
            throw AccountError.transfer("changed")
        }
        request.token = result.token
        request.preview = false
        if result.approval == "required" { request.approval = "request" }
        if result.sourceShared == true {
            review.detail = TransferReview.scope(from: source.group.id, to: target.group.id,
                                                 personal: library.profile.personalOrganizationID,
                                                 move: move, sourceShared: true)
        }
        review.names = result.names
        review.request = request
        review.result = result
    }

    private func check(_ review: TransferReview) throws {
        try checkAccess()
        try source.checkEditors(Set(review.items.map(\.id)), save: false)
        guard try source.store.transferSelection(review.roots) == review.items,
              try source.store.transferLinks(review.items) == review.links,
              try target.title(folder, profile: library.profile) == review.title else {
            throw AccountError.transfer("changed")
        }
        if move {
            try source.space.checkTransferDrafts(Set(review.items.map(\.id)))
            try source.store.checkTransferRemoval(review.items)
        }
        if let request = review.request {
            guard try source.store.syncCursor() == request.sourceSeq, try target.store.syncCursor() == request.destinationSeq,
                  try source.store.pendingSync() == nil, try target.store.pendingSync() == nil else {
                throw AccountError.transfer("changed")
            }
            for (id, version) in request.private {
                let ledger = try source.store.privateTabStore().privateTabVersion(id)
                guard !ledger.pendingClose, ledger.remote == version else { throw PrivateTabSyncError.changed }
            }
        } else {
            let names = try TransferReview.localNames(review.roots, parent: folder?.id, entries: target.store.explorerEntries())
            guard names == review.names else { throw AccountError.transfer("changed") }
        }
    }

    private func commit(_ review: TransferReview, on window: NSWindow, committed: () -> Void) async throws {
        // Sync may close the last tab before the server receipt arrives. Keep both packages locked through refresh.
        let leases = (source.space.lease, target.space.lease)
        defer { withExtendedLifetime(leases) {} }
        let ids: [String: String]
        var retained = false
        if let request = review.request, let preview = review.result {
            let receipt = try await request.send(from: source.id, api: library.api)
            guard preview.ids == receipt.ids, preview.names == receipt.names else { throw AccountError.invalid }
            if request.approval == "request" {
                guard let id = receipt.approvalID else { throw AccountError.invalid }
                try app.requireOpen(owner, library: library)
                try await review.pending(id, from: source, on: window, api: library.api)
                return
            }
            ids = receipt.ids
            retained = receipt.sourceRetained
        } else {
            guard source.endpoint == nil, target.endpoint == nil else { throw AccountError.invalid }
            ids = try source.store.transferEntries(review.items, to: target.store, parent: folder?.id,
                                                   names: review.names, move: move)
        }
        // A failed refresh must not make a successful move repeatable.
        committed()
        do {
            try app.requireCurrent(library)
            try await refresh(ids, privateIDs: review.request?.private.keys.map { $0 } ?? [], removed: move && !retained)
            try app.requireOpen(owner, library: library)
            let rows = review.roots.compactMap { ids[$0.id] }
            owner.sidebar.selectTransferredEntries(rows, in: target.id, entries: target.space.explorerEntries)
        } catch {
            if retained { throw WorkspaceIssue("대상에 복사됐지만 원본을 지우지 못했어요.") }
            throw WorkspaceIssue("파일 목록을 새로 고치지 못했어요. 다시 시도하기 전에 대상 폴더를 확인하세요.")
        }
        if retained { throw WorkspaceIssue("대상에 복사됐지만 원본을 지우지 못했어요.") }
    }

    private func refresh(_ ids: [String: String], privateIDs: [String], removed: Bool) async throws {
        target.space.sync.requestChanges()
        if removed {
            if let endpoint = source.endpoint {
                // Retiring a private tab can also stop the worker that applies ordinary file removals.
                try await source.synchronize { ids.keys.allSatisfy { source.space.byID[$0] == nil } }
                for id in privateIDs { try await source.space.privateSync.retireTransferred(id, endpoint: endpoint) }
            }
            source.space.refreshTransferredEntries(Set(ids.keys))
            source.refresh(in: app)
        }
        try await target.synchronize { ids.values.allSatisfy { target.space.byID[$0] != nil } }
        target.space.privateTabUpdates()
        target.refresh(in: app)
    }
}
