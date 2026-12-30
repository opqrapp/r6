import Foundation

extension DesktopService {
    // Never resolve by the current list position alone. A search ticket belongs
    // to one unchanged catalog and the hit carries its original row and text.
    func openLocalFind(_ request: DesktopRequest) throws -> PanelResult? {
        guard request.command == 510 else { throw WorkspaceStoreError.invalidEntry }
        let store = try requireStore()
        let hit = try finding.hit(ticket: request.target, index: request.text, revision: library?.accessRevision ?? 0)
        guard hit.item.id.workspaceID == (opened?.binding.workspace ?? store.id) else { return nil }
        return try resolveFindResult(hit, store: store)
    }

    func openFindResult(_ request: DesktopRequest, library: WorkspaceLibrary,
                        space: OpenWorkspace) async throws -> PanelResult {
        guard request.command == 510 else { throw WorkspaceStoreError.invalidEntry }
        let hit = try finding.hit(ticket: request.target, index: request.text, revision: library.accessRevision)
        let session = try finding.session(ticket: request.target, revision: library.accessRevision)
        session.cancelPreview()
        await session.previewTask?.value
        try Task.checkCancellation()
        let destination = try await findDestination(hit, session: session, library: library, origin: space)
        return try resolveFindResult(hit, store: destination.store, destination: destination)
    }

    private func resolveFindResult(_ hit: FindHit, store: WorkspaceStore,
                                   destination: OpenWorkspace? = nil) throws -> PanelResult {
        let switched = destination != nil
        let id = hit.item.id
        guard let item = try store.explorerEntries().first(where: { $0.id == id.documentID }),
              item.kind == .document, item.isPrivateEntry == hit.item.isPrivateTab else {
            throw WorkspaceIssue("문서를 찾을 수 없습니다. 다시 검색하세요.")
        }
        let source = try item.isPrivateEntry ? store.privateTabStore() : store
        let snapshot = try source.load(item.id)
        let existing = switched ? background[store.id]?.tabs.documents[item.id] : documents[item.id]
        let document = try existing ?? DesktopDocument(snapshot)
        guard document.revision == snapshot.revision else { throw WorkspaceStoreError.conflict }
        let spot = try resolveFindHit(hit, document: document, snapshot: snapshot, source: source)
        if let destination {
            guard let library else { throw AccountError.authentication }
            try activate(destination, in: library)
        }
        documents[item.id] = document
        return PanelResult(rows: [], switched: switched, jump: number(item.id), line: spot.line,
                           start: spot.start, length: spot.length, thread: spot.thread.map(number) ?? 0)
    }

    struct Location {
        var line: UInt64 = 0
        var start: UInt64 = 0
        var length: UInt64 = 0
        var thread: String?
    }

    func resolveFindHit(_ hit: FindHit, document: DesktopDocument, snapshot: WorkspaceSnapshot,
                                source: WorkspaceStore) throws -> Location {
        let id = hit.item.id
        let target: String
        var spot = Location()
        switch id.target {
        case .title:
            let name = try source.db.one("SELECT name FROM entries WHERE id=?", [id.documentID]) { try $0.string(0) }
            guard sameUTF8(name, hit.item.text) else { throw WorkspaceStoreError.conflict }
            return spot
        case .row(let row, let offset):
            target = row
            guard let first = hit.ranges.first, let last = hit.ranges.last else { throw WorkspaceStoreError.conflict }
            spot.start = UInt64(offset + first.location)
            spot.length = UInt64(last.upperBound - first.location)
        case .attachment(let row, let offset, _):
            target = row
            spot.start = UInt64(offset)
            spot.length = 1
        case .comment(let thread, let message):
            let log = try CommentStore(source)
            guard let current = try log.threads(documentID: id.documentID, threadID: thread).first,
                  !current.deleted, current.messages.contains(where: {
                      $0.id == message && !$0.deleted && !$0.detachedEdit && sameUTF8($0.body, hit.item.text)
                  }) else { throw WorkspaceStoreError.conflict }
            spot.thread = thread
            guard let anchor = current.anchor.displayAnchor.segments.first else { return spot }
            target = anchor.rowID
            spot.start = UInt64(anchor.start)
            spot.length = UInt64(anchor.quote.utf16.count)
        }

        guard let row = snapshot.rows.first(where: { $0.id == target }),
              let line = try Outline(data: document.bytes).rows.first(where: { document.content.ids[$0.id] == target })
        else {
            if spot.thread != nil { return Location(thread: spot.thread) }
            throw WorkspaceStoreError.conflict
        }
        if spot.thread == nil {
            var actual = FindSnapshot()
            actual.append(row, in: id.workspaceID, document: id.documentID, path: "")
            guard actual.items.contains(where: { $0.id == id && sameUTF8($0.text, hit.item.text) })
            else { throw WorkspaceIssue("검색한 내용이 달라졌습니다. 다시 검색하세요.") }
        }
        spot.line = line.id
        return spot
    }
}
