import Foundation

/// Exercise two real account tokens and a document projection on the local
/// HTTP fixture. Its random port is deliberately outside AccountHTTP's app origin.
@MainActor
func checkCRDTProjection() async throws {
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    let root = fixture.directory.appending(component: "server")
    let owner = try fixture.store("소유자")
    let guest = try fixture.store("게스트")
    let guestToken = UUID().uuidString
    let first = try SyncServerFixture.seed(directory: root, token: fixture.token, workspace: owner.id)
    let second = try SyncServerFixture.seed(directory: root, token: guestToken, account: "B")
    try fixture.start()
    let ownerEndpoint = try fixture.endpoint(owner.id)
    let server = ownerEndpoint.binding.server
    let sender = WorkspaceSync(store: owner, endpoint: ownerEndpoint)

    func row(_ text: String, depth: Int = 0) -> WorkspaceRow {
        WorkspaceRow(depth: depth, content: [.init(type: .text, text: text)])
    }
    let hidden = try owner.create(.folder, name: "비공개 폴더", parent: nil)
    let branch = row("공개 전 기록")
    let child = row("기존 자식", depth: 1)
    let shared = try owner.create(.document, name: "함께 쓰기", parent: hidden.id,
                                  rows: [branch, child, row("기준")]).id
    let personal = try owner.create(.document, name: "비공개 문서", parent: nil, rows: [row("소유자 메모")]).id
    try owner.enableSync(server: server, workspace: owner.id, publish: true)
    try await sender.synchronize()
    func edit(_ store: WorkspaceStore, _ document: String, _ change: (inout [WorkspaceRow]) -> Void) throws {
        let snapshot = try store.load(document)
        var rows = snapshot.rows
        change(&rows)
        _ = try store.save(document, revision: snapshot.revision, rows: rows)
    }
    try edit(owner, shared) { $0[0].content[0].text = "가나" }
    try await sender.synchronize()

    var invitation = try ownerEndpoint.request("PUT", "documents/\(shared)/collaborators")
    invitation.setValue("application/json", forHTTPHeaderField: "Content-Type")
    invitation.httpBody = try JSONEncoder().encode(["email": second.email, "role": "editor"])
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let (_, response) = try await session.data(for: invitation)
    guard (response as? HTTPURLResponse)?.statusCode == 200,
          let url = URL(string: server + "/v1/workspaces"), url.host == "127.0.0.1" else {
        throw SyncFailure.invalid
    }
    var request = URLRequest(url: url)
    request.setValue("Bearer " + guestToken, forHTTPHeaderField: "Authorization")
    let (data, listing) = try await session.data(for: request)
    struct List: Decodable {
        struct Item: Decodable { let id: String; let documentID: String? }
        let workspaces: [Item]
    }
    let workspaces = try JSONDecoder().decode(List.self, from: data).workspaces
    guard (listing as? HTTPURLResponse)?.statusCode == 200, workspaces.count == 1,
          let projection = workspaces.first, projection.documentID == shared, projection.id != owner.id else {
        throw SyncFailure.invalid
    }
    let account = WorkspaceAccount(userID: second.userID, organizationID: first.personalOrganizationID,
                                   localOnly: false, documentID: shared)
    let guestEndpoint = try SyncEndpoint(server: server, workspace: projection.id, token: guestToken, account: account)
    try guest.enableSync(server: server, workspace: projection.id, publish: false, account: account)
    let receiver = WorkspaceSync(store: guest, endpoint: guestEndpoint)
    try await receiver.synchronize()
    let initial = try guest.entries()
    guard initial.map(\.id) == [shared], initial.first?.parent == nil,
          try guest.syncTextPositions(in: shared, row: branch.id)?.row == owner.syncTextPositions(in: shared, row: branch.id)?.row
    else { throw SyncFailure.invalid }

    // Same visible text, two independent insertions. Retrying one receipt must
    // not produce a third insertion, even across the projection boundary.
    try edit(owner, shared) { $0[0].content[0].text = "가같은나" }
    try edit(guest, shared) { $0[0].content[0].text = "가같은나" }
    guard let submitted = try guest.pendingSync() else { throw SyncFailure.invalid }
    let receipt = try await guestEndpoint.submit(submitted)
    guard try await guestEndpoint.submit(submitted) == receipt else { throw SyncFailure.invalid }
    try await sender.synchronize()
    try await receiver.synchronize()
    guard try guest.load(shared).rows == owner.load(shared).rows,
          try guest.load(shared).rows[0].content[0].text == "가같은같은나" else { throw SyncFailure.invalid }

    // A merge is distinguishable from a move to a hidden document. A pending
    // edit on the removed suffix must follow its keys into the surviving row.
    try edit(owner, shared) {
        $0[2].content[0].text = "기"
        $0.append(row("준"))
    }
    try edit(guest, shared) { $0[2].content[0].text = "기준!" }
    try await sender.synchronize()
    try await receiver.synchronize()
    try await sender.synchronize()
    guard try guest.load(shared).rows[3].content[0].text == "준!" else { throw SyncFailure.invalid }
    try edit(owner, shared) {
        $0[2].content[0].text = "기준!"
        $0.removeLast()
    }
    try edit(guest, shared) { $0[3].content[0].text = "준" }
    try await sender.synchronize()
    try await receiver.synchronize()
    try await sender.synchronize()
    let recombined = try guest.load(shared).rows
    guard recombined.count == 3, recombined[2].content[0].text == "기준",
          try owner.load(shared).rows == recombined else { throw SyncFailure.invalid }

    try edit(guest, shared) {
        $0[0].content[0].text = "게스트 변경"
        $0[1].content[0].text = "자식 변경"
    }
    try edit(guest, shared) {
        $0[0].content[0].text = "게스트 후속 변경"
        $0.insert(row("새 자식", depth: 1), at: 2)
    }
    try owner.transfer(row: branch.id, from: shared, revision: owner.load(shared).revision,
                       to: personal, targetRevision: owner.load(personal).revision, copy: false)
    try edit(owner, personal) { $0[1].content[0].text = "이동 뒤 비공개 수정" }
    try await sender.synchronize()
    try await receiver.synchronize()
    try await sender.synchronize()

    let saved = try guest.load(shared).rows
    let privateRows = try owner.load(personal).rows
    guard try owner.load(shared).rows == saved, try guest.pendingSync() == nil, saved.count == 4,
          saved[0].id != branch.id, saved[1].id != child.id, saved.map(\.depth) == [0, 1, 1, 0],
          saved.map({ $0.content.first?.text }) == ["게스트 후속 변경", "자식 변경", "새 자식", "기준"],
          privateRows[1].id == branch.id, privateRows[1].content[0].text == "이동 뒤 비공개 수정",
          privateRows[2].id == child.id, privateRows[2].content[0].text == "기존 자식" else {
        throw SyncFailure.invalid
    }
    // A link preserves its public label without granting its target. A guest
    // can independently attach a new file while the owner edits the same row.
    let file = fixture.directory.appending(component: "첨부.txt")
    try Data("비공개 파일 본문".utf8).write(to: file)
    let hiddenAsset = try owner.importAsset(file)
    let linked = try owner.create(.file, name: "비공개 파일", parent: nil, assetID: hiddenAsset)
    let link = WorkspacePart(type: .link, fileID: linked.id, name: "참조")
    try edit(owner, shared) { $0[3].content.append(link) }
    try await sender.synchronize()
    try await receiver.synchronize()
    guard try guest.load(shared).rows[3].content.last == link, try guest.entries().count == 1 else {
        throw SyncFailure.invalid
    }
    let contents = Data("공동 검토용".utf8)
    try contents.write(to: file)
    let localAsset = try guest.importAsset(file)
    let attachment = WorkspacePart(type: .file, assetID: localAsset, name: "첨부.txt")
    try edit(guest, shared) { $0[3].content.append(attachment) }
    try edit(owner, shared) { $0[3].content[0].text = "수정한 기준" }
    try await receiver.synchronize()
    try await sender.synchronize()
    try await receiver.synchronize()
    let ownerParts = try owner.load(shared).rows[3].content
    let guestParts = try guest.load(shared).rows[3].content
    guard ownerParts.count == 3, guestParts.count == 3, guestParts[0].text == "수정한 기준",
          ownerParts[0] == guestParts[0], ownerParts[1] == link, guestParts[1] == link,
          guestParts.last == attachment, let downloaded = ownerParts.last?.assetID, downloaded != localAsset,
          try Data(contentsOf: owner.assetURL(downloaded)) == contents else { throw SyncFailure.invalid }

    // An offline writer may still hold the link and file after another user
    // moved the line. Only references already present in this invitation survive.
    let movedID = try guest.load(shared).rows[3].id
    try edit(guest, shared) { $0[3].content[0].text = "링크 오프라인" }
    try owner.transfer(row: movedID, from: shared, revision: owner.load(shared).revision,
                       to: personal, targetRevision: owner.load(personal).revision, copy: false)
    try await sender.synchronize()
    try await receiver.synchronize()
    try await sender.synchronize()
    let restored = try guest.load(shared).rows[3]
    let privateLine = try owner.load(personal).rows.last
    let publicLine = try owner.load(shared).rows[3]
    guard restored.id != movedID, restored.content == [.init(type: .text, text: "링크 오프라인"), link, attachment],
          privateLine?.id == movedID, privateLine?.content == ownerParts,
          publicLine.id == restored.id, publicLine.content[0] == restored.content[0],
          publicLine.content.dropFirst() == ownerParts.dropFirst(), try guest.pendingSync() == nil else {
        throw SyncFailure.invalid
    }

    let page = try await guestEndpoint.changes(after: 0)
    let confidential = [owner.id, hidden.id, personal, "공개 전 기록", "비공개", "소유자 메모", SyncEvent.hash("비공개 파일 본문")]
    guard !page.hasMore, page.events.allSatisfy({ event in
        !confidential.contains { event.payload.contains($0) }
    }) else { throw SyncFailure.invalid }
    print("두 계정의 동일 입력·중복 영수증, 비공개 이동 후 편집 분리, 링크와 첨부 동시 수정 통과")
}
