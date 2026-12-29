import AppKit

extension WorkspaceWindow {
    func startFinding(_ update: @escaping ([FindItem], String?) -> Void) {
        finding.start(in: self, update: update)
    }

    func stopFinding() {
        previewFindHit(nil)
        finding.stop()
    }

    func findContentChanged(in source: PaneWorkspace? = nil) {
        let windows = finding.application?.windows ?? paneWindows
        for window in windows where window.finding.active {
            window.finding.refreshLocal(source ?? space)
        }
    }

    func privateTabsChanged(in space: PaneWorkspace) {
        let windows = finding.application?.windows ?? paneWindows
        for window in windows where window.finding.active {
            window.finding.reloadPrivateTabs(in: space, owner: window)
        }
    }
}

extension FindSource {
    @MainActor
    init(choice: WorkspaceChoice, library: WorkspaceLibrary) throws {
        guard let group = library.profile.organizationsByID[choice.organizationID] else {
            throw AccountError.notFound
        }
        id = choice.id
        documentID = choice.remote?.documentID ?? choice.copy?.access?.documentID
        title = documentID == nil ? library.profile.organizationTitle(group) + " › " + choice.name : "공유받은 문서"
        let account = WorkspaceAccount(userID: library.api.userID, organizationID: group.id,
                                       localOnly: WorktreeProfile.current?.isSync == false, documentID: documentID)
        let binding = SyncBinding(server: library.api.server, workspace: id, account: account)
        var paused = false
        if let local = choice.copy {
            try library.checkLocation(local)
            copy = Copy(url: local.url, localID: local.localID, binding: local.remoteID == nil ? nil : binding)
            let location = SyncLocation(url: local.url, localID: local.localID, binding: binding)
            paused = UserDefaults.standard.bool(forKey: location.pauseKey)
        } else { copy = nil }
        if !account.localOnly, !library.offline, !paused, choice.remote?.published == true {
            endpoint = try SyncEndpoint(api: library.api, binding: binding)
        } else { endpoint = nil }
    }

    @MainActor
    init(owner: WorkspaceWindow) throws {
        try self.init(space: owner.space)
    }

    @MainActor
    init(space: PaneWorkspace) throws {
        let binding = try WorkspaceStore.readBinding(space.store.db)
        id = space.remoteID ?? space.store.id
        title = space.name
        documentID = binding?.account?.documentID
        copy = Copy(url: space.store.url, localID: space.store.id, binding: binding)
        endpoint = nil
    }
}

/// All in-memory text is scoped to an open find panel. A catalog change cancels
/// the old reads before publishing any results from a different grant.
@MainActor
final class FindSession {
    weak var application: WorkspaceApplication?
    private var update: (([FindItem], String?) -> Void)?
    private var sources: [FindSource] = []
    private var local = [String: FindSnapshot]()
    private var received = [String: FindSnapshot]()
    private var items = [String: [FindItem]]()
    private var loading: Task<Void, Never>?
    private var refreshing = [String: Task<Void, Never>]()
    private var reads = [String: UUID]()
    private var partial = false
    private var offline = false
    var active: Bool { update != nil }
    var isLoading: Bool { loading != nil }
    var preview: FindPreview?
    var invalidatedPreview: FindHit.ID?
    var tabs: FindTabPreview?
    var opening: UUID?

    func stop() {
        loading?.cancel()
        loading = nil
        for task in refreshing.values { task.cancel() }
        refreshing.removeAll()
        reads.removeAll()
        sources = []
        local.removeAll()
        received.removeAll()
        items.removeAll()
        update = nil
        opening = nil
    }

    func start(in owner: WorkspaceWindow, update: @escaping ([FindItem], String?) -> Void) {
        self.update = update
        catalogChanged(in: owner, force: true)
        if let app = application, let library = app.current, app.operation == nil,
           ProcessInfo.processInfo.systemUptime - library.lastCatalogCheck >= 15 {
            app.refreshExplorer(library, background: true)
        }
    }

    func catalogChanged(in owner: WorkspaceWindow, force: Bool = false) {
        guard let update else { return }
        let library = owner.panel.explorerLibrary
        var next: [FindSource] = []
        var failed = false
        if let library {
            for choice in library.choices {
                do { next.append(try FindSource(choice: choice, library: library)) }
                catch { failed = true }
            }
        } else if application == nil {
            for space in owner.openSpaces {
                do { next.append(try FindSource(space: space)) }
                catch { failed = true }
            }
        }
        let disconnected = library?.offline == true
        guard force || offline != disconnected || !sources.elementsEqual(next, by: { a, b in
            a.id == b.id && a.copy == b.copy && a.title == b.title &&
                a.documentID == b.documentID && a.endpoint?.binding == b.endpoint?.binding
        }) else { return }
        let ids = Set(next.map(\.id))
        let removed = sources.contains { !ids.contains($0.id) }
        let pending = opening
        stop()
        opening = pending
        self.update = update
        sources = next
        partial = failed
        offline = disconnected
        if removed || force {
            owner.previewFindHit(nil)
            update([], "검색 중…")
        }
        let first = owner.panel.find.list.selected?.item.id.workspaceID ?? owner.remoteID ?? owner.store.id
        loading = Task { [weak self, weak owner] in
            guard let self, let owner else { return }
            var copies = next.filter { $0.copy != nil }
            if let index = copies.firstIndex(where: { $0.id == first }), index != copies.startIndex {
                copies.swapAt(copies.startIndex, index)
            }
            for source in copies {
                guard !Task.isCancelled else { return }
                let space = (application?.openSpaces ?? owner.openSpaces).first { $0.store.url.path == source.copy?.url.path }
                await read(source, space: space)
                if !Task.isCancelled, source.id == copies.first?.id, copies.count > 1, force || removed { publish() }
            }
            guard !Task.isCancelled else { return }
            publish()
            await loadRemote(next.filter { $0.endpoint != nil }, library: library)
            guard !Task.isCancelled else { return }
            loading = nil
            publish()
        }
    }

    private func read(_ source: FindSource, space: PaneWorkspace?) async {
        let request = UUID()
        reads[source.id] = request
        var editing = [String: FindSource.Editing]()
        if let space, space.store.url.path == source.copy?.url.path, space.store.id == source.copy?.localID {
            for session in space.sessions where session.dirty {
                guard session.isPrivateTab || source.documentID == nil || source.documentID == session.id,
                      let content = session.editor.workspace?.export else { continue }
                editing[session.id] = .init(content: content, rows: session.editor.outline.rows,
                                             isPrivateTab: session.isPrivateTab)
            }
        }
        do {
            let snapshot = try await source.local(editing: editing)
            try Task.checkCancellation()
            guard reads[source.id] == request else { return }
            local[source.id] = snapshot
            items[source.id] = snapshot.merging(received[source.id])
        } catch {
            if !Task.isCancelled { partial = true }
        }
    }

    fileprivate func reloadPrivateTabs(in space: PaneWorkspace, owner: WorkspaceWindow) {
        let workspace = space.remoteID ?? space.store.id
        guard let source = sources.first(where: { $0.id == workspace }) else { return }
        // A read started before a close must not resurrect it while the next read is pending.
        reads[workspace] = UUID()
        let active = Set(space.privateEntries.map(\.id))
        if let known = local[workspace]?.privateTabs, !known.isEmpty {
            let removed = Set(known.keys).subtracting(active)
            if !removed.isEmpty {
                for id in removed { local[workspace]?.privateTabs[id] = nil }
                items[workspace] = local[workspace]?.merging(received[workspace])
                owner.panel.find.removePrivateHits(in: workspace, documents: removed)
                publish()
            }
        }
        if source.copy == nil { catalogChanged(in: owner) }
        refreshLocal(space)
    }

    func refreshLocal(_ space: PaneWorkspace) {
        guard let source = sources.first(where: { $0.copy?.url.path == space.store.url.path }) else { return }
        refreshing[source.id]?.cancel()
        refreshing[source.id] = Task { [weak self, weak space] in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard let self else { return }
            await read(source, space: space)
            guard !Task.isCancelled else { return }
            refreshing[source.id] = nil
            publish()
        }
    }

    private func publish() {
        let status: String?
        if loading != nil { status = "검색 중…" }
        else if offline { status = "오프라인 · 이 Mac에 저장된 내용만 표시합니다." }
        else if partial { status = "일부 내용을 불러오지 못했습니다. 확인된 결과만 표시합니다." }
        else { status = nil }
        update?(sources.flatMap { items[$0.id] ?? [] }, status)
    }

    private func loadRemote(_ requests: [FindSource], library: WorkspaceLibrary?) async {
        guard let library else { return }
        await withTaskGroup(of: Void.self) { group in
            for (index, source) in requests.enumerated() {
                if index >= 3 { await group.next() }
                guard !Task.isCancelled else { return }
                group.addTask { [weak self] in
                    await self?.fetch(source, library: library)
                }
            }
        }
    }

    private func fetch(_ source: FindSource, library: WorkspaceLibrary) async {
        let check = library.workspaceChecks.begin(source.id)
        defer { library.workspaceChecks.finish(check) }
        do {
            let result = try await source.remote(ifChangedSince: local[source.id]?.version)
            guard !Task.isCancelled,
                  library.available.contains(where: { $0.id == source.id && $0.documentID == source.documentID })
            else { return }
            if let result {
                received[source.id] = result
                items[source.id] = (local[source.id] ?? FindSnapshot()).merging(result)
                publish()
            }
            guard application?.openSpaces.contains(where: { $0.remoteID == source.id }) != true else { return }
            let request = reads[source.id]
            var snapshot = local[source.id] ?? FindSnapshot()
            snapshot.privateTabs = try await source.remotePrivateTabs(known: snapshot.privateTabs)
            guard !Task.isCancelled, request == reads[source.id],
                  library.available.contains(where: { $0.id == source.id && $0.documentID == source.documentID }),
                  application?.openSpaces.contains(where: { $0.remoteID == source.id }) != true else { return }
            local[source.id] = snapshot
            items[source.id] = snapshot.merging(received[source.id])
            publish()
        } catch {
            guard !Task.isCancelled else { return }
            partial = true
            switch error {
            case SyncFailure.authentication:
                library.api.onUnauthorized?(library.api)
            case SyncFailure.rejected(403), SyncFailure.rejected(404):
                // An older server without the text endpoint also returns 404.
                guard library.workspaceChecks.isCurrent(check) else { return }
                do { _ = try await library.verifiedWorkspace(source.id, restoreAccess: false) }
                catch AccountError.notFound {
                    guard !Task.isCancelled else { return }
                    if let open = application?.openSpaces.first(where: { $0.remoteID == source.id }) {
                        application?.revoke(open)
                    } else { application?.updateExplorers(library) }
                } catch { return }
            default: break
            }
        }
    }
}
