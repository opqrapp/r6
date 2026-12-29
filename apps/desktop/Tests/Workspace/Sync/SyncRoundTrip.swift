import Foundation

private func requireSync(_ value: Bool, line: UInt = #line) throws {
    if !value { throw WorkspaceIssue("동기화 결과가 다릅니다. 검사 줄 \(line)") }
}

@MainActor
private func edit(_ store: WorkspaceStore, _ id: String, row: Int, text: String) throws {
    let snapshot = try store.load(id)
    var rows = snapshot.rows
    rows[row].content = [.init(type: .text, text: text)]
    _ = try store.save(id, revision: snapshot.revision, rows: rows)
}

@MainActor
private func eventually(_ predicate: () throws -> Bool) async throws {
    for _ in 0..<240 {
        if try predicate() { return }
        try await Task.sleep(for: .milliseconds(50))
    }
    throw WorkspaceIssue("동기화 변경을 기다리다 시간이 초과됐습니다.")
}

@MainActor
func checkSyncRoundTrip() async throws {
    try await checkWorkspaceTransferSync()
    try await checkPublicationRoundTrip()
    try await checkPrivateTabSync()
    try await checkPrivateWorker()
    try await checkCRDTProjection()
    try await checkCommentRoundTrip()
    try await checkFindSync()
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    let first = try fixture.store("A")
    _ = try SyncServerFixture.seed(directory: fixture.directory.appending(component: "server"),
                                   token: fixture.token, workspace: first.id)
    try fixture.start()
    let endpoint = try fixture.endpoint(first.id)
    let server = endpoint.binding.server
    try requireSync(try await !endpoint.exists())
    do {
        _ = try await fixture.endpoint(first.id, password: "invalid").exists()
        throw SyncFailure.invalid
    } catch SyncFailure.authentication {}

    let rows = ["첫째", "둘째"].map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: $0)]) }
    let doc = try first.create(.document, name: "회의록", parent: nil, rows: rows)
    try first.enableSync(server: server, workspace: first.id, publish: true)
    guard let seed = try first.pendingSync() else { throw SyncFailure.invalid }
    // Simulate a commit whose response never reached the local outbox.
    try requireSync(try await endpoint.submit(seed) == 1)
    fixture.stop()
    try edit(first, doc.id, row: 0, text: "오프라인 1")
    try edit(first, doc.id, row: 0, text: "오프라인 2")
    let a = try fixture.store("A", create: false)
    let sender = WorkspaceSync(store: a, endpoint: endpoint)
    do {
        try await sender.synchronize()
        throw SyncFailure.invalid
    } catch is URLError {}
    try requireSync(try a.syncCursor() == 0 && a.pendingSync() == seed)
    try fixture.start()
    try requireSync(try await endpoint.submit(seed) == 1)
    try await sender.synchronize()
    try requireSync(try a.syncCursor() == 3 && a.pendingSync() == nil)
    let b = try fixture.store("B")
    try b.enableSync(server: server, workspace: first.id, publish: false)
    let receiver = WorkspaceSync(store: b, endpoint: endpoint)
    try await receiver.synchronize()
    try requireSync(try b.load(doc.id).rows == a.load(doc.id).rows)
    try requireSync(try b.load(doc.id).rows[0].content[0].text == "오프라인 2")
    print("서버 중단과 재시작, 응답 유실 후 중복 전송, 로컬 재열기 통과")

    try edit(a, doc.id, row: 0, text: "기기 A")
    try edit(b, doc.id, row: 1, text: "연속 입력")
    try edit(b, doc.id, row: 1, text: "기기 B")
    try await sender.synchronize()
    try await receiver.synchronize()
    try await sender.synchronize()
    try requireSync(try a.load(doc.id).rows.map { $0.content[0].text } == ["기기 A", "기기 B"])
    try requireSync(try b.load(doc.id).rows == a.load(doc.id).rows)
    try requireSync(try a.syncCursor() == 6 && b.syncCursor() == 6)
    print("두 기기의 서로 다른 행 편집과 후속 입력 자동 병합 통과")

    try await checkSimultaneousEdits(doc.id, sender: sender, receiver: receiver)
    try await checkRetry(fixture, doc.id, sender: sender, receiver: receiver)
    try await checkReceiptOrdering(fixture, sender: sender, receiver: receiver)
    try await checkCancelledDownload(fixture, endpoint, existing: first.url)
    try await checkFilesAndMove(fixture, sender: sender, receiver: receiver)
    try await checkPageSync(sender: sender, receiver: receiver)
    try await checkLive(doc.id, sender: sender, receiver: receiver)
    try await checkSiblingSync(sender: sender, receiver: receiver)
    try await checkSessionWindow(fixture, endpoint: endpoint, sender: sender, document: doc.id)
    try await receiver.synchronize()
    try edit(a, doc.id, row: 0, text: "가나다")
    try await sender.synchronize()
    try await receiver.synchronize()
    try edit(a, doc.id, row: 0, text: "가서버나다")
    try edit(b, doc.id, row: 0, text: "가나초안다")
    try await sender.synchronize()
    try await receiver.synchronize()
    try await sender.synchronize()
    let joined = "가서버나초안다"
    try requireSync(try b.pendingSync() == nil && b.syncCursor() == a.syncCursor())
    try requireSync(try b.load(doc.id).rows[0].content[0].text == joined)
    try requireSync(try a.load(doc.id).rows == b.load(doc.id).rows)
    let separate = fixture.directory.appending(component: "서버판.r6workspace")
    let downloadID = try await SyncDownload.populate(separate, from: endpoint)
    let c = try fixture.store("서버판", create: false)
    try requireSync(try c.id == downloadID && c.id != first.id && c.syncBinding() == endpoint.binding)
    try requireSync(try c.syncCursor() == a.syncCursor() && c.pendingSync() == nil)
    try requireSync(try c.load(doc.id).rows[0].content[0].text == joined)
    try b.detachSync()
    try requireSync(try b.syncBinding() == nil && b.load(doc.id).rows[0].content[0].text == joined)
    print("같은 행 CRDT 병합, 서버 이력으로 새 사본 복원과 동기화 해제 통과")
}

@MainActor
private func checkPageSync(sender: WorkspaceSync, receiver: WorkspaceSync) async throws {
    let a = sender.store
    let b = receiver.store
    let source = try a.create(.document, name: "페이지 원문", parent: nil,
                              rows: [WorkspaceStore.blankRow(), WorkspaceStore.blankRow()])
    try await sender.synchronize()
    try await receiver.synchronize()
    let page = WorkspaceEntry(id: UUID().uuidString, parent: nil, name: "새 페이지", kind: .document, revision: 1)
    var row = try a.load(source.id).rows[0]
    row.content = [.init(type: .link, fileID: page.id, name: "새 페이지")]
    let request = WorkspaceSaveRequest(id: source.id, revision: source.revision, changes: .content([row]))
    _ = try a.save(request, creating: page)
    try edit(a, page.id, row: 0, text: "설계 문서")
    try edit(b, source.id, row: 1, text: "동시 편집")
    try await receiver.synchronize()
    try await sender.synchronize()
    try await receiver.synchronize()
    try requireSync(try a.load(source.id).rows == b.load(source.id).rows)
    try requireSync(try b.load(source.id).rows[0] == row && b.load(source.id).rows[1].content[0].text == "동시 편집")
    try requireSync(try b.entries().contains { $0.id == page.id && $0.name == "설계 문서" })
    try edit(b, page.id, row: 0, text: "새로운 설계")
    try await receiver.synchronize()
    try await sender.synchronize()
    try requireSync(try a.entries().contains { $0.id == page.id && $0.name == "새로운 설계" })
    print("페이지 링크와 원문 동시 편집 병합, 다른 기기의 첫 행 제목 반영 통과")
}

@MainActor
private func checkFilesAndMove(_ fixture: SyncServerFixture, sender: WorkspaceSync,
                               receiver: WorkspaceSync) async throws {
    let a = sender.store
    let b = receiver.store
    let pdf = fixture.directory.appending(component: "견적서.pdf")
    let contents = Data(repeating: 65, count: (1 << 20) + 33)
    try contents.write(to: pdf)
    let shared = try a.importAsset(pdf)
    let local = try b.importAsset(pdf)
    try requireSync(shared != local)
    let folder = try a.create(.folder, name: "회의", parent: nil)
    let file = try a.create(.file, name: "자료", parent: folder.id, assetID: shared)
    let branch = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .heading2),
                                                 .init(type: .file, assetID: shared),
                                                 .init(type: .link, fileID: file.id)])
    let code = WorkspaceRow(depth: 1, content: [.init(type: .style, style: .code, language: "swift"),
                                               .init(type: .text, text: "시작\n\n\t본문\n")])
    let from = try a.create(.document, name: "출발", parent: folder.id, rows: [branch, code])
    let to = try a.create(.document, name: "도착", parent: nil)
    try a.update(folder.id, name: "12월", parent: nil)
    try a.update(file.id, name: "최종", parent: nil)
    try a.transfer(row: branch.id, from: from.id, revision: 1, to: to.id, targetRevision: 1, copy: false)
    try edit(a, from.id, row: 0, text: "이동 후 바로 입력")
    try Data("교체".utf8).write(to: pdf)
    try a.replaceFile(file.id, assetID: a.importAsset(pdf))
    try await sender.synchronize()
    try await receiver.synchronize()
    try requireSync(try a.load(from.id).rows == b.load(from.id).rows)
    let target = try b.load(to.id).rows
    try requireSync(target.count == 3 && target[1].id == branch.id && target[2] == code)
    try requireSync(target[1].content[0].style == .heading2)
    try requireSync(target[1].content[1].assetID == local && target[1].content[2].fileID == file.id)
    let list = try b.entries()
    try requireSync(list.contains { $0.id == folder.id && $0.name == "12월" })
    guard let changed = list.first(where: { $0.id == file.id && $0.parent == nil && $0.name == "최종" }),
          let latest = changed.assetID else { throw SyncFailure.invalid }
    try requireSync(try Data(contentsOf: b.assetURL(local)) == contents)
    try requireSync(try Data(contentsOf: b.assetURL(latest)) == Data("교체".utf8))
    try requireSync(try b.pendingSync() == nil && a.syncCursor() == b.syncCursor())
    print("폴더 변경, 원본 중복 제거와 교체, 고정 첨부와 최신 링크, 이동 후 빈 행 입력 통과")
}

@MainActor
private func checkLive(_ id: String, sender: WorkspaceSync, receiver: WorkspaceSync) async throws {
    var editing = true
    var applied = 0
    var statuses: [SyncStatus] = []
    receiver.canApply = { ids in !editing || !ids.contains(id) }
    receiver.onApplied = { _, _ in applied += 1 }
    receiver.onStatus = { statuses.append($0) }
    sender.start()
    receiver.start()
    defer { sender.stop(); receiver.stop() }
    try await eventually { statuses.last == .synced }
    let cursor = try receiver.store.syncCursor()
    try edit(sender.store, id, row: 1, text: "다른 기기에서")
    try await eventually { statuses.last == .pending }
    try requireSync(try applied == 0 && receiver.store.syncCursor() == cursor)
    editing = false
    try await eventually { applied == 1 && statuses.last == .synced }
    try requireSync(try sender.store.load(id).rows == receiver.store.load(id).rows)
    try edit(receiver.store, id, row: 1, text: "반대쪽으로")
    try await eventually {
        try receiver.store.pendingSync() == nil && sender.store.load(id).rows[1].content[0].text == "반대쪽으로"
    }
    try requireSync(applied == 1)
    print("양방향 실시간 반영, 입력 중 적용 보류, 자기 작업 재적용 방지 통과")
}

@MainActor
private func checkSimultaneousEdits(_ id: String, sender: WorkspaceSync, receiver: WorkspaceSync) async throws {
    let before = try sender.store.syncCursor()
    try edit(sender.store, id, row: 0, text: "A에서 동시에")
    try edit(receiver.store, id, row: 1, text: "B에서 동시에")
    async let left: Void = sender.synchronize()
    async let right: Void = receiver.synchronize()
    _ = try await (left, right)
    try await sender.synchronize()
    try await receiver.synchronize()
    try requireSync(try sender.store.syncCursor() == before + 2 && receiver.store.syncCursor() == before + 2)
    let rows = try sender.store.load(id).rows
    try requireSync(try receiver.store.load(id).rows == rows)
    try requireSync(rows.map { $0.content[0].text } == ["A에서 동시에", "B에서 동시에"])
    print("동시 전송 후 두 공간의 내용과 수신 순번 일치 확인")
}

@MainActor
private func checkRetry(_ fixture: SyncServerFixture, _ id: String, sender: WorkspaceSync,
                        receiver: WorkspaceSync) async throws {
    var state: SyncStatus?
    sender.onStatus = { state = $0 }
    defer { sender.stop(); sender.onStatus = nil }
    fixture.stop()
    try edit(sender.store, id, row: 0, text: "자동 재개")
    sender.start()
    try await eventually { state == .offline }
    try requireSync(try sender.store.pendingSync() != nil)
    try fixture.start()
    try await eventually { state == .synced }
    sender.stop()
    try edit(sender.store, id, row: 0, text: "정지 중 수정")
    try await receiver.synchronize()
    try requireSync(try receiver.store.load(id).rows[0].content[0].text == "자동 재개")
    sender.start()
    try await eventually { try state == .synced && sender.store.pendingSync() == nil }
    try await receiver.synchronize()
    try requireSync(try receiver.store.load(id).rows[0].content[0].text == "정지 중 수정")
    print("네트워크 복구 후 자동 전송과 일시 정지 중 저장·재개 통과")
}

@MainActor
private func checkCancelledDownload(_ fixture: SyncServerFixture, _ endpoint: SyncEndpoint, existing: URL) async throws {
    do {
        try await SyncDownload.save(endpoint, to: existing)
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
    let destination = fixture.directory.appending(component: "취소.r6workspace")
    let task = Task { @MainActor in try await SyncDownload.save(endpoint, to: destination) }
    task.cancel()
    do {
        try await task.value
        throw SyncFailure.invalid
    } catch is CancellationError {}
    try requireSync(!FileManager.default.fileExists(atPath: destination.path))
    print("가져오기 취소와 기존 워크스페이스 덮어쓰기 방지 통과")
}

@MainActor
private func checkReceiptOrdering(_ fixture: SyncServerFixture, sender: WorkspaceSync,
                                  receiver: WorkspaceSync) async throws {
    let a = sender.store
    let b = receiver.store
    let cursor = try a.syncCursor()
    let endpoint = sender.endpoint
    let peer = try b.create(.folder, name: "다른 기기에서 먼저", parent: nil)
    let local = try a.create(.document, name: "응답이 먼저 도착", parent: nil)
    guard let first = try b.pendingSync(), let second = try a.pendingSync() else { throw SyncFailure.invalid }
    try requireSync(try await endpoint.submit(first) == cursor + 1)
    try requireSync(try await endpoint.submit(second) == cursor + 2)
    try edit(a, local.id, row: 0, text: "응답 후에도 계속 편집")

    let invalid = try fixture.endpoint(endpoint.binding.workspace, password: "expired")
    do {
        try await WorkspaceSync(store: a, endpoint: invalid).synchronize()
        throw SyncFailure.invalid
    } catch SyncFailure.authentication {}
    try requireSync(try a.syncCursor() == cursor && a.pendingSync() == second)
    try await sender.synchronize()
    try requireSync(try a.entries().contains { $0.id == peer.id })
    try requireSync(try a.syncCursor() == cursor + 3 && a.pendingSync() == nil)
    try await receiver.synchronize()
    try requireSync(try b.load(local.id).rows[0].content[0].text == "응답 후에도 계속 편집")
    print("뒤 순번의 전송 응답과 인증 오류 후에도 앞선 변경과 후속 편집 보존 통과")

    let before = try b.syncCursor()
    for index in 1...65 {
        try edit(a, local.id, row: 0, text: "일괄 수신 \(index)")
    }
    try await sender.synchronize()
    let page = try await endpoint.changes(after: before)
    try requireSync(page.hasMore && page.events.count == 64)
    try await receiver.synchronize()
    try requireSync(try b.syncCursor() == before + 65 && b.load(local.id).rows[0].content[0].text == "일괄 수신 65")
    print("오프라인 작업 65건 순차 전송과 다중 페이지 수신 통과")
}
