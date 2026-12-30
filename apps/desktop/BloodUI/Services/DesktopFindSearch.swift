import Foundation

extension DesktopService {
    // A workspace that needs a server check belongs exclusively to the second
    // batch. Never publish its cached copy while authorization is still pending.
    func searchPages(local: [FindSource], online: [FindSource], state: FindSearch, grouped: Bool = false,
                     preferred: FindDocumentID?, session: DesktopFind.Session, store: WorkspaceStore) async throws {
        func validate() throws {
            try Task.checkCancellation()
            guard library?.accessRevision ?? 0 == session.revision, try requireStore() === store,
                  try finding.session(ticket: session.ticket, revision: session.revision) === session else {
                throw WorkspaceStoreError.conflict
            }
        }
        let earliestNetwork = ContinuousClock.now + .milliseconds(110)
        let catalog = finding.catalog
        let (first, partial, samples) = try await Self.findMatches(
            local, state: state, preferred: preferred, grouped: grouped, catalog: catalog)
        try validate()
        session.hits = first.hits
        session.page = Self.findPage(first, ticket: session.ticket, partial: partial,
                                     samples: samples, global: !state.currentOnly)
        guard !online.isEmpty, !first.more, first.error == nil else { return }
        if !first.hits.isEmpty {
            session.page?.pending = true
            session.notify()
        } else {
            session.page = nil
        }

        // The local prefix stays in place, including the hit indices handed
        // to an open preview. Only debounce requests that use the network.
        try await Task.sleep(until: earliestNetwork, clock: .continuous)
        try validate()
        var remaining = state
        remaining.limit = max(1, state.limit - first.hits.count)
        let (next, incomplete, onlineSamples) = try await Self.findMatches(
            online, state: remaining, preferred: nil, grouped: grouped, catalog: catalog)
        try validate()
        let results = Self.combinedSearch(first, next, limit: state.limit)
        session.hits = results.hits
        let combined = samples.merging(onlineSamples) { local, _ in local }
        session.page = Self.findPage(results, ticket: session.ticket, partial: partial || incomplete,
                                     samples: combined, global: !state.currentOnly)
    }

    static func combinedSearch(_ first: FindResults, _ next: FindResults, limit: Int) -> FindResults {
        let room = max(0, limit - first.hits.count)
        return FindResults(hits: first.hits + next.hits.prefix(room),
                           more: first.more || next.more || next.hits.count > room, error: next.error)
    }

    private nonisolated static func findMatches(_ sources: [FindSource], state: FindSearch,
                                               preferred: FindDocumentID?, grouped: Bool, catalog: DesktopFindCatalog)
        async throws -> (FindResults, Bool, [FindDocumentID: String]) {
        var items = [FindItem]()
        var partial = false
        for source in sources {
            try Task.checkCancellation()
            var snapshot = FindSnapshot()
            var remote: FindSnapshot?
            do {
                snapshot = try await catalog.local(source)
                if source.endpoint != nil {
                    remote = try await source.remote(ifChangedSince: snapshot.version)
                    snapshot.privateTabs = try await source.remotePrivateTabs(known: snapshot.privateTabs)
                } else if source.copy == nil { partial = true }
            } catch SyncFailure.authentication {
                throw AccountError.authentication
            } catch SyncFailure.rejected(403), SyncFailure.rejected(404), AccountError.notFound {
                partial = true
                continue
            } catch {
                try Task.checkCancellation()
                partial = true
            }
            items.append(contentsOf: snapshot.merging(remote))
        }
        let results = FindMatcher.search(state.items(in: items), query: state.query, options: state.options,
                                         limit: state.limit, preferred: preferred, documentOrder: true,
                                         firstPerDocument: grouped)
        // Take samples only from this batch of authorized search sources.
        let samples = state.currentOnly ? [:] : try findSamples(results, in: items)
        return (results, partial, samples)
    }
}
