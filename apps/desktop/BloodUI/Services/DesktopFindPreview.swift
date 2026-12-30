import Foundation

private struct PreviewPage: Encodable {
    let title: String
    let detail: String
    let document: UInt64
    let body: String
    let line: UInt64
    let start: UInt64
    let length: UInt64
    let tokens: [DesktopService.Token]
    let marks: [FindMark]
}

extension DesktopService {
    // A remote read returns no bytes until the matching window polls. In
    // particular, do not block AppKit input or return partial document text.
    func previewFind(_ index: UInt64, ticket: UInt64, titleTicket: UInt64? = nil) throws -> Data {
        let store = try requireStore()
        if ticket == 0 {
            let session = try titleTicket.map { try finding.session(ticket: $0, revision: library?.accessRevision ?? 0) }
            session?.cancelPreview()
            if let other = try backgroundSpace(for: index) {
                return try previewDocument(entry: other.entry(index), store: other.workspace.store, session: session)
            }
            return try previewDocument(entry: entry(index), store: store, session: session)
        }
        let revision = library?.accessRevision ?? 0
        let hit = try finding.hit(ticket: ticket, index: String(index), revision: revision)
        let session = try finding.session(ticket: ticket, revision: revision)
        session.cancelPreview()
        if hit.item.id.workspaceID == (opened?.binding.workspace ?? store.id) {
            return try previewDocument(entry: entry(number(hit.item.id.documentID)), store: store,
                                       hit: hit, session: session)
        }
        guard let library, let opened else { throw AccountError.authentication }
        let prior = session.previewTask
        session.previewIndex = index
        session.previewTask = Task { [weak self, weak session] in
            // An earlier read may still own the package lease while unwinding.
            await prior?.value
            guard !Task.isCancelled, let self, let session else { return }
            do {
                try await Task.sleep(for: .milliseconds(75))
                let destination = try await findDestination(hit, session: session, library: library, origin: opened)
                try Task.checkCancellation()
                guard session.previewIndex == index,
                      let entry = try destination.store.explorerEntries().first(where: { $0.id == hit.item.id.documentID })
                else { throw WorkspaceStoreError.conflict }
                let page = try previewDocument(entry: entry, store: destination.store, hit: hit, session: session)
                session.preview = .success(page)
            } catch {
                if !Task.isCancelled, session.previewIndex == index { session.preview = .failure(error) }
            }
            session.notify()
        }
        return Data()
    }

    func findPreviewControl(_ op: UInt64, index: UInt64, ticket: UInt64) throws -> Data {
        _ = try requireStore()
        let session = try finding.session(ticket: ticket, revision: library?.accessRevision ?? 0)
        if op == 641 { session.cancelPreview(); return Data() }
        if op == 642 { return Data() }
        guard session.previewIndex == index else { throw WorkspaceStoreError.conflict }
        guard let result = session.preview else { return Data() }
        session.previewIndex = nil
        session.preview = nil
        return try result.get()
    }

    func previewDocument(entry: WorkspaceEntry, store: WorkspaceStore,
                         hit: FindHit? = nil, session: DesktopFind.Session? = nil) throws -> Data {
        guard entry.kind == .document else { throw WorkspaceStoreError.invalidEntry }
        if let hit {
            guard entry.id == hit.item.id.documentID, entry.isPrivateEntry == hit.item.isPrivateTab else {
                throw WorkspaceStoreError.conflict
            }
        }
        let source = try entry.isPrivateEntry ? store.privateTabStore() : store
        let snapshot = try source.load(entry.id)
        let state = store === (try requireStore()) ? tabs : background[store.id]?.tabs
        guard state?.editing.contains(entry.id) != true else { throw SyncFailure.busy }
        if let current = state?.documents[entry.id], snapshot.revision != current.revision {
            throw WorkspaceStoreError.conflict
        }
        // A preview gets its own token table. It must not overwrite an open
        // document's picture handles or register links in the active workspace.
        let document = try DesktopDocument(snapshot)
        let spot = try hit.map { try resolveFindHit($0, document: document, snapshot: snapshot, source: source) }
        let labels = try tokenLabels(in: document, id: session?.ticket ?? 0, store: source, workspace: store, readOnly: true)
        var assets = [UInt64: String]()
        for label in labels {
            guard let image = label.image, let scalar = Unicode.Scalar(label.scalar),
                  let asset = document.content.parts(in: String(scalar)).first?.assetID else { continue }
            assets[image.key] = asset
        }
        if !assets.isEmpty { session?.assets = (source, assets) }
        var detail = hit?.item.fullPath ?? entry.name
        if let hit, case .comment = hit.item.id.target {
            let text = hit.item.text as NSString
            let offset = max(0, (hit.ranges.first?.location ?? 0) - 8)
            let range = text.rangeOfComposedCharacterSequences(for: .init(location: offset, length: min(text.length - offset, 180)))
            detail = (spot?.line == 0 ? "원문 위치가 없는 댓글 · " : "댓글 · ") + text.substring(with: range)
        }
        let marks = try hit.map { try FindMark.ranges(in: snapshot, hits: session?.hits ?? [], selected: $0) } ?? []
        let handle = state?.identifiers[entry.id] ?? 0
        let page = try PreviewPage(title: entry.name, detail: String(detail.prefix(220)),
                                   document: handle, body: decoded(document.bytes),
                                   line: spot?.line ?? 0, start: spot?.start ?? 0, length: spot?.length ?? 0,
                                   tokens: labels, marks: marks)
        return try JSONEncoder().encode(page)
    }
}
