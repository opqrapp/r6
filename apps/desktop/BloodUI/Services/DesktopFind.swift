import Foundation

struct DesktopFindQuery: Decodable {
    let term: String
    let flags, kind, limit: Int

    func search(_ document: FindDocumentID?) throws -> FindSearch {
        guard (0...15).contains(flags), (0...3).contains(kind),
              term.utf8.count <= 8192 else { throw WorkspaceStoreError.invalidEntry }
        let options = FindOptions(matchCase: flags & 2 != 0, wholeWord: flags & 4 != 0, regex: flags & 8 != 0)
        let scope: FindSearch.Scope = flags & 1 == 0 ? .all : .current(document)
        return FindSearch(query: term, options: options, scope: scope, targetType: FindTarget.allCases[kind],
                          limit: min(FindSearch.pageSize, max(100, limit)))
    }
}

struct DesktopFindRow: Encodable {
    struct Excerpt: Encodable {
        let kind: Int
        let compact: String
        let ordinal: String
        let matches: [Int]
    }
    let title: String
    let detail: String
    let op: UInt64 = 510
    let a: UInt64
    let b: UInt64
    let excerpt: Excerpt
}

struct DesktopFindPage: Encodable {
    let rows: [DesktopFindRow]
    let more: Bool
    let notice: String
    var identities: [String] = []
    var invalid = false
}

@MainActor
final class DesktopFind {
    final class Session {
        let ticket: UInt64
        let revision: UInt64
        var task: Task<Void, Never>?
        var hits = [FindHit]()
        var previewTask: Task<Void, Never>?
        var preview: Result<Data, Error>?
        var previewIndex: UInt64?
        var assets: (store: WorkspaceStore, ids: [UInt64: String])?

        func cancelPreview() {
            previewTask?.cancel()
            preview = nil
            previewIndex = nil
            assets = nil
        }
        var page: DesktopFindPage?

        init(ticket: UInt64, revision: UInt64) {
            self.ticket = ticket
            self.revision = revision
        }
    }

    private var windows = [UInt64: Session]()

    func reset() {
        for session in windows.values {
            session.task?.cancel()
            session.cancelPreview()
        }
        windows.removeAll()
    }

    func cancel(_ id: UInt64) {
        let session = windows.removeValue(forKey: id)
        session?.task?.cancel()
        session?.cancelPreview()
    }

    func begin(_ window: UInt64, ticket: UInt64, revision: UInt64) -> Session {
        cancel(window)
        if windows.count >= 16, let first = windows.min(by: { $0.value.ticket < $1.value.ticket }) {
            cancel(first.key)
        }
        let session = Session(ticket: ticket, revision: revision)
        windows[window] = session
        return session
    }

    func poll(_ window: UInt64, ticket: UInt64, revision: UInt64) throws -> Data {
        guard let session = windows[window], session.ticket == ticket, session.revision == revision
        else { throw WorkspaceIssue("검색 권한이 변경되었습니다. 다시 검색하세요.") }
        guard let page = session.page else { return Data() }
        session.page = nil
        return try JSONEncoder().encode(page)
    }

    func session(ticket: UInt64, revision: UInt64) throws -> Session {
        guard let session = windows.values.first(where: { $0.ticket == ticket }), session.revision == revision
        else { throw WorkspaceIssue("검색 권한이 변경되었습니다. 다시 검색하세요.") }
        return session
    }

    func hit(ticket: UInt64, index: String, revision: UInt64) throws -> FindHit {
        let session = try session(ticket: ticket, revision: revision)
        guard let i = Int(index), session.hits.indices.contains(i) else { throw WorkspaceStoreError.conflict }
        return session.hits[i]
    }
}

extension DesktopService {
    func desktopFind(_ op: UInt64, window: UInt64, argument: UInt64, data: Data) throws -> Data {
        if op == 52 { finding.cancel(window); return Data() }
        let store = try requireStore()
        let revision = library?.accessRevision ?? 0
        if op == 51 { return try finding.poll(window, ticket: argument, revision: revision) }
        let query = try JSONDecoder().decode(DesktopFindQuery.self, from: data)
        let current = opened?.binding.workspace ?? store.id
        let preferred = try argument == 0 ? nil : FindDocumentID(workspaceID: current, documentID: entry(argument).id)
        let state = try query.search(preferred)
        let local = try WorkspaceStore.readBinding(store.db)
        let copy = FindSource.Copy(url: store.url, localID: store.id, binding: local)
        let home = FindSource(id: current, title: store.name, documentID: local?.account?.documentID,
                              copy: copy, endpoint: nil)
        let session = finding.begin(window, ticket: issueID(), revision: revision)
        session.task = Task { [weak self, weak session] in
            do {
                try await Task.sleep(for: .milliseconds(110))
                guard let self, let session else { return }
                let sources = findSources(home, current: state.currentOnly)
                let (results, partial) = try await Self.findMatches(sources, state: state, preferred: preferred)
                try Task.checkCancellation()
                guard library?.accessRevision ?? 0 == revision, (try requireStore()) === store else {
                    throw WorkspaceStoreError.conflict
                }
                session.hits = results.hits
                session.page = Self.findPage(results, ticket: session.ticket, partial: partial)
            } catch {
                if !Task.isCancelled {
                    session?.page = DesktopFindPage(rows: [], more: false, notice: error.localizedDescription)
                }
            }
        }
        return Data(String(session.ticket).utf8)
    }

    private func findSources(_ home: FindSource, current: Bool) -> [FindSource] {
        var sources = [home]
        guard !current, let library else { return sources }
        for choice in library.choices where choice.id != home.id && choice.copy?.localID != home.copy?.localID {
            guard let group = library.profile.organizationsByID[choice.organizationID] else { continue }
            let document = choice.remote?.documentID ?? choice.copy?.access?.documentID
            let account = WorkspaceAccount(userID: library.api.userID, organizationID: group.id,
                                           localOnly: WorktreeProfile.current?.isSync == false, documentID: document)
            let binding = SyncBinding(server: library.api.server, workspace: choice.id, account: account)
            var copy: FindSource.Copy?
            var paused = false
            if let local = choice.copy {
                do { try library.checkLocation(local) } catch { continue }
                copy = FindSource.Copy(url: local.url, localID: local.localID, binding: local.remoteID == nil ? nil : binding)
                paused = UserDefaults.standard.bool(forKey: SyncLocation(url: local.url, localID: local.localID,
                                                                        binding: binding).pauseKey)
            }
            let online = !account.localOnly && !library.offline && !paused && choice.remote?.published == true
            let endpoint = online ? try? SyncEndpoint(api: library.api, binding: binding,
                                                       accessChecks: library.workspaceChecks) : nil
            let title = document == nil ? library.profile.organizationTitle(group) + " › " + choice.name : "공유받은 문서"
            sources.append(FindSource(id: choice.id, title: title, documentID: document, copy: copy, endpoint: endpoint))
        }
        return sources
    }

    private nonisolated static func findMatches(_ sources: [FindSource], state: FindSearch,
                                               preferred: FindDocumentID?) async throws -> (FindResults, Bool) {
        var items = [FindItem]()
        var partial = false
        for source in sources {
            try Task.checkCancellation()
            var snapshot = FindSnapshot()
            var remote: FindSnapshot?
            do {
                snapshot = try await source.local(editing: nil)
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
                                         limit: state.limit, preferred: preferred, documentOrder: true)
        return (results, partial)
    }

    static func findPage(_ result: FindResults, ticket: UInt64, partial: Bool) -> DesktopFindPage {
        let labels = FindResultLabels(result.hits)
        let rows = result.hits.enumerated().map { index, hit in
            let label = labels.label(for: hit, at: index)
            let kind = switch hit.item.id.target {
            case .row: 1
            case .comment: 2
            case .attachment: 3
            }
            let source = hit.item.text as NSString
            let start = max(0, (hit.ranges.first?.location ?? 0) - 24)
            let span = source.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: min(180, source.length - start)))
            let prefix = span.location > 0 ? "…" : ""
            let line = prefix + source.substring(with: span).components(separatedBy: .newlines).joined(separator: "↵")
            var matches: [Int] = []
            for range in hit.ranges {
                let local = NSIntersectionRange(range, span)
                guard local.length > 0 else { continue }
                matches.append(local.location - span.location + prefix.utf16.count)
                matches.append(local.length)
            }
            let excerpt = DesktopFindRow.Excerpt(kind: kind, compact: label.compact,
                                                 ordinal: label.ordinal ?? "", matches: matches)
            return DesktopFindRow(title: line, detail: label.path, a: UInt64(index), b: ticket, excerpt: excerpt)
        }
        let notice = result.error ?? (partial ? "일부 공간의 검색 결과를 읽지 못했습니다." : "")
        let identities = result.hits.map { hit in
            let id = hit.item.id
            let key = switch id.target {
            case .row(let row, let offset): "r/\(row)/\(offset)"
            case .attachment(let row, let offset, let caption): "a/\(row)/\(offset)/\(caption)"
            case .comment(let thread, let message): "c/\(thread)/\(message)"
            }
            return "\(id.workspaceID)/\(id.documentID)/\(key)/\(hit.occurrence)"
        }
        return DesktopFindPage(rows: rows, more: result.more, notice: notice, identities: identities,
                               invalid: result.error == FindMatcher.invalidPattern)
    }
}
