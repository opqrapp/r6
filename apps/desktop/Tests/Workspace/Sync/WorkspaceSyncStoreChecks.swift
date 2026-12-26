import Foundation

@MainActor
func checkWorkspaceSyncStore() throws {
    try checkCRDTSequence()
    try checkPresenceTextPositions()
    try checkCRDTStores()
    try checkLegacyServerQueue()
    try checkLocalComments()
    func check(_ condition: @autoclosure () throws -> Bool, line: UInt = #line) throws {
        let valid = try condition()
        precondition(valid, "워크스페이스 동기화 검사 실패 (\(line))")
    }
    func reject(_ action: () throws -> Void, line: UInt = #line) {
        do {
            try action()
            preconditionFailure("잘못된 동기화 허용 (\(line))")
        } catch {}
    }
    func pending(_ source: WorkspaceStore, _ seq: Int64) throws -> SyncEvent {
        guard let raw = try source.pendingSync() else { throw SyncFailure.invalid }
        return try SyncEvent(seq: seq, payload: raw, digest: SyncEvent.hash(raw))
    }
    func edit(_ store: WorkspaceStore, _ id: String, _ index: Int, _ text: String) throws {
        let snapshot = try store.load(id)
        var rows = snapshot.rows
        rows[index].content = [.init(type: .text, text: text)]
        _ = try store.save(id, revision: snapshot.revision, rows: rows)
    }

    let files = FileManager.default
    let directory = files.temporaryDirectory.appending(component: UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    let server = "https://example.org"
    let workspace = UUID().uuidString
    let a = try WorkspaceStore(url: directory.appending(component: "A.r6workspace"), create: true)
    let b = try WorkspaceStore(url: directory.appending(component: "B.r6workspace"), create: true)
    do {
        let lease = try WorkspaceLease(url: a.url)
        withExtendedLifetime(lease) {
            reject { _ = try WorkspaceLease(url: a.url) }
        }
    }
    _ = try WorkspaceLease(url: a.url)
    let original = directory.appending(component: "자료.txt")
    try Data("원본".utf8).write(to: original)
    let localA = try a.importAsset(original)
    let localB = try b.importAsset(original)
    let file = try a.create(.file, name: "자료", parent: nil, assetID: localA)
    let row = WorkspaceRow(depth: 0, content: [.init(type: .file, assetID: localA), .init(type: .link, fileID: file.id)])
    let doc = try a.create(.document, name: "회의", parent: nil,
                           rows: [row, WorkspaceStore.blankRow(), WorkspaceStore.blankRow()])
    let other = try a.create(.document, name: "후속", parent: nil)
    let folder = try a.create(.folder, name: "폴더", parent: nil)
    try a.update(doc.id, name: doc.name, parent: folder.id)
    try check(a.syncBinding() == nil && a.pendingSync() == nil)
    reject { try a.enableSync(server: server, workspace: workspace, publish: false) }
    reject { try a.enableSync(server: "http://example.org", workspace: workspace, publish: true) }
    // A seed that cannot be published must leave the old workspace format intact.
    try a.db.run("UPDATE assets SET size=134217729 WHERE id=?", [localA])
    reject { try a.enableSync(server: server, workspace: workspace, publish: true) }
    try check(a.syncBinding() == nil && a.pendingSync() == nil)
    try a.db.run("UPDATE assets SET size=? WHERE id=?", [String("원본".utf8.count), localA])
    let existingWriter = try WorkspaceStore(url: a.url, create: false)
    try a.enableSync(server: server, workspace: workspace, publish: true)
    let seed = try pending(a, 1)
    reject { try a.enableSync(server: server, workspace: UUID().uuidString, publish: true) }
    try check(SyncOperation.decode(seed.payload).assets.count == 1)
    try b.enableSync(server: server, workspace: workspace, publish: false)
    reject { try b.receiveSync(SyncEvent(seq: 1, payload: seed.payload, digest: ""), files: [:]) }
    reject { try b.receiveSync(SyncEvent(seq: 2, payload: seed.payload, digest: SyncEvent.hash(seed.payload)), files: [:]) }
    try check(b.syncCursor() == 0 && b.entries().isEmpty)
    try b.receiveSync(seed, files: [:])
    let copied = try b.load(doc.id).rows[0]
    precondition(localA != localB && copied.content[0].assetID == localB && copied.content[1].fileID == file.id)
    try check(b.pendingSync() == nil && b.syncCursor() == 1)

    // A connection made by another build cannot queue or persist this build's edits.
    try a.db.run("UPDATE sync_state SET server=?", [AppChannel.prod.server])
    let originalRows = try a.load(doc.id).rows
    reject { try edit(existingWriter, doc.id, 1, "다른 환경") }
    try check(a.load(doc.id).rows == originalRows && a.pendingSync() == seed.payload)
    try a.db.run("UPDATE sync_state SET server=?", [server])

    // A second connection must record writes even if it opened before sync was enabled.
    try edit(existingWriter, doc.id, 1, "초안")
    try a.receiveSync(seed, files: [:])
    try check(a.load(doc.id).rows[1].content[0].text == "초안")
    let before = try pending(a, 2)
    let first = try SyncOperation.decode(before.payload)
    precondition(first.changes[0].rows.count == 1 && first.assets.isEmpty)
    var signals = 0
    a.onSyncQueued = {
        precondition((try? existingWriter.load(doc.id).rows[1].content[0].text) == "두 번째")
        signals += 1
    }
    try a.db.execute("""
        CREATE TEMP TRIGGER reject_queue BEFORE INSERT ON sync_outbox
        BEGIN SELECT RAISE(ABORT,'중단'); END;
        """)
    reject { try edit(a, doc.id, 1, "저장 실패") }
    try check(a.load(doc.id).rows[1].content[0].text == "초안" && signals == 0)
    try a.db.execute("DROP TRIGGER reject_queue")
    try edit(a, doc.id, 1, "두 번째")
    try edit(a, doc.id, 1, "두 번째")
    precondition(signals == 1)
    a.onSyncQueued = nil

    // An independent peer edit rebases both pending operations. Acknowledging the
    // older of those two must not replace the newer draft in the local document.
    try edit(b, doc.id, 2, "다른 행")
    let peer = try pending(b, 2)
    try a.receiveSync(peer, files: [:])
    try b.receiveSync(peer, files: [:])
    let rebased = try pending(a, 3)
    let replacement = try SyncOperation.decode(rebased.payload)
    try check(replacement.changes[0].base == SyncOperation.decode(peer.payload).operation)
    precondition(replacement.operation != first.operation)
    try a.receiveSync(rebased, files: [:])
    try b.receiveSync(rebased, files: [:])
    let followUp = try pending(a, 4)
    try check(SyncOperation.decode(followUp.payload).changes[0].base == replacement.operation)
    try check(a.load(doc.id).rows[1].content[0].text == "두 번째")
    try b.receiveSync(followUp, files: [:])
    try a.receiveSync(followUp, files: [:])
    try check(a.load(doc.id).rows[2].content[0].text == "다른 행" && b.load(doc.id).rows[1].content[0].text == "두 번째")
    try check(a.pendingSync() == nil && b.pendingSync() == nil)

    try a.update(file.id, name: "이동", parent: folder.id)
    let rename = try pending(a, 5)
    try b.receiveSync(rename, files: [:])
    try a.receiveSync(rename, files: [:])
    try check(b.entries().contains { $0.id == file.id && $0.parent == folder.id && $0.name == "이동" })
    try Data("교체".utf8).write(to: original)
    try a.replaceFile(file.id, assetID: a.importAsset(original))
    let replace = try pending(a, 6)
    let asset = try SyncOperation.decode(replace.payload).assets[0]
    reject { try b.receiveSync(replace, files: [:]) }
    try b.db.execute("""
        CREATE TEMP TRIGGER reject_cursor BEFORE UPDATE ON sync_state
        BEGIN SELECT RAISE(ABORT,'중단'); END;
        """)
    reject { try b.receiveSync(replace, files: [asset.hash: original]) }
    try check(b.syncCursor() == 5 && b.syncAssetURL(asset) == nil)
    try check(files.contentsOfDirectory(atPath: b.url.appending(component: "assets").path).count == 1)
    try b.db.execute("DROP TRIGGER reject_cursor")
    try Data("교체".utf8).write(to: original)
    try b.receiveSync(replace, files: [asset.hash: original])
    try a.receiveSync(replace, files: [:])
    try check(b.syncAssetURL(asset) != nil && b.load(doc.id).rows[0].content[0].assetID == localB)

    let branch = try a.load(other.id)
    try a.transfer(row: branch.rows[0].id, from: other.id, revision: branch.revision,
                   to: doc.id, targetRevision: a.load(doc.id).revision, copy: false)
    let move = try pending(a, 7)
    try check(SyncOperation.decode(move.payload).changes.count == 2)
    try b.db.execute("""
        CREATE TEMP TRIGGER reject_move BEFORE INSERT ON rows WHEN NEW.document_id='\(doc.id)'
        BEGIN SELECT RAISE(ABORT,'중단'); END;
        """)
    reject { try b.receiveSync(move, files: [:]) }
    try check(b.load(other.id).rows == branch.rows && b.syncCursor() == 6)
    try b.db.execute("DROP TRIGGER reject_move")
    try b.receiveSync(move, files: [:])
    try a.receiveSync(move, files: [:])
    try check(b.load(other.id).rows == a.load(other.id).rows && b.load(doc.id).rows.last == branch.rows.first)

    // A failed CRDT replay must roll back even earlier successful outbox replacements.
    try edit(a, doc.id, 1, "하나")
    try edit(a, doc.id, 2, "둘")
    let queued = try a.pendingSync()
    try edit(b, doc.id, 2, "충돌")
    let concurrent = try pending(b, 8)
    try a.db.execute("""
        CREATE TEMP TRIGGER reject_replay BEFORE UPDATE ON sync_outbox
        WHEN OLD.position=(SELECT max(position) FROM sync_outbox)
        BEGIN SELECT RAISE(ABORT,'중단'); END;
        """)
    reject { try a.receiveSync(concurrent, files: [:]) }
    try a.db.execute("DROP TRIGGER reject_replay")
    let reopened = try WorkspaceStore(url: a.url, create: false)
    try check(reopened.pendingSync() == queued && reopened.syncCursor() == 7)
    try check(reopened.load(doc.id).rows[2].content[0].text == "둘")
    try reopened.receiveSync(concurrent, files: [:])
    try b.receiveSync(concurrent, files: [:])
    for seq: Int64 in 9...10 {
        let merged = try pending(reopened, seq)
        try b.receiveSync(merged, files: [:])
        try reopened.receiveSync(merged, files: [:])
    }
    let retained = try reopened.load(doc.id)
    try check(b.load(doc.id).rows.dropFirst() == retained.rows.dropFirst() && reopened.pendingSync() == nil)
    try check(retained.rows[1].content[0].text == "하나")
    try check(["둘충돌", "충돌둘"].contains(retained.rows[2].content[0].text ?? ""))
    try reopened.detachSync()
    try check(a.syncBinding() == nil && a.pendingSync() == nil && a.load(doc.id).rows == retained.rows)
    try reopened.enableSync(server: server, workspace: UUID().uuidString, publish: true)
    try check(reopened.syncCursor() == 0 && reopened.pendingSync() != nil)

    // Both trees are legitimate individually. Applying both moves would make a cycle.
    let x = try WorkspaceStore(url: directory.appending(component: "X.r6workspace"), create: true)
    let y = try WorkspaceStore(url: directory.appending(component: "Y.r6workspace"), create: true)
    let left = try x.create(.folder, name: "왼쪽", parent: nil)
    let right = try x.create(.folder, name: "오른쪽", parent: nil)
    try x.enableSync(server: server, workspace: x.id, publish: true)
    try y.enableSync(server: server, workspace: x.id, publish: false)
    let initial = try pending(x, 1)
    try x.receiveSync(initial, files: [:])
    try y.receiveSync(initial, files: [:])
    try x.update(left.id, name: left.name, parent: right.id)
    try y.update(right.id, name: right.name, parent: left.id)
    let localMove = try y.pendingSync()
    do {
        try y.receiveSync(pending(x, 2), files: [:])
        preconditionFailure("서로 상대 폴더 안으로 옮긴 충돌 감지 실패")
    } catch WorkspaceStoreError.conflict {}
    try check(y.syncCursor() == 1 && y.pendingSync() == localMove)
    try check(y.entries().first(where: { $0.id == right.id })?.parent == left.id)
    try check(y.entries().first(where: { $0.id == left.id })?.parent == nil)
    print("동기화 원자 저장·복구, 행별 재적용, 파일 매핑, 가지 이동, 충돌 보존 통과")
}
