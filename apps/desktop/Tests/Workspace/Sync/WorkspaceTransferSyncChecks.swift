import Foundation

/// Use the real HTTP fixture without starting a window or the background polling tasks.
@MainActor
func checkWorkspaceTransferSync() async throws {
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    let root = fixture.directory.appending(component: "server")
    let source = try fixture.store("출발")
    let destination = try fixture.store("도착")
    for store in [source, destination] {
        _ = try SyncServerFixture.seed(directory: root, token: fixture.token, workspace: store.id)
    }
    try fixture.start()
    let from = try fixture.endpoint(source.id)
    let to = try fixture.endpoint(destination.id)
    let file = fixture.directory.appending(component: "이동.txt")
    let original = Data("첨부 당시 파일".utf8)
    let latest = Data("바뀐 파일".utf8)
    try original.write(to: file)
    let pinned = try source.importAsset(file)
    try latest.write(to: file)
    let current = try source.importAsset(file)
    let folder = try source.create(.folder, name: "자료", parent: nil)
    let attachment = try source.create(.file, name: "이동.txt", parent: folder.id, assetID: current)
    let other = try source.create(.document, name: "다른 문서", parent: nil)
    let row = WorkspaceRow(depth: 0, content: [
        .init(type: .file, assetID: pinned, name: "첨부.txt"),
        .init(type: .link, fileID: attachment.id),
        .init(type: .link, fileID: other.id, name: "새 페이지")
    ])
    let doc = try source.create(.document, name: "정리", parent: folder.id, rows: [row])
    let sender = WorkspaceSync(store: source, endpoint: from)
    let receiver = WorkspaceSync(store: destination, endpoint: to)
    try source.enableSync(server: from.binding.server, workspace: source.id, publish: true)
    try destination.enableSync(server: to.binding.server, workspace: destination.id, publish: true)
    try await sender.synchronize()
    try await receiver.synchronize()
    let peer = try fixture.store("오프라인")
    try peer.enableSync(server: from.binding.server, workspace: source.id, publish: false)
    let offline = WorkspaceSync(store: peer, endpoint: from)
    try await offline.synchronize()
    let edited = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "전송 대기")])
    _ = try peer.save(doc.id, revision: doc.revision, rows: [edited])

    try source.prepareDraftFolder()
    let space = PaneWorkspace(store: source)
    let personal = try source.createDraft(name: "저장한 개인 문서", parent: nil, rows: [edited], saved: true)
    let revision = try await space.privateSync.transferVersion(personal, endpoint: from)
    var request = try WorkspaceTransferRequest(destination: destination.id, parent: nil,
                                               entries: [folder.id, personal.id], move: true,
                                               sourceSeq: source.syncCursor(), destinationSeq: destination.syncCursor(),
                                               private: [personal.id: revision])
    func post(_ request: WorkspaceTransferRequest) async throws -> WorkspaceTransferResult {
        var http = try from.request("POST", "transfers")
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        http.httpBody = try JSONEncoder().encode(request)
        let url = try await from.download(http, maximum: 1 << 20)
        defer { try? FileManager.default.removeItem(at: url) }
        return try JSONDecoder().decode(WorkspaceTransferResult.self, from: Data(contentsOf: url))
    }
    let preview = try await post(request)
    request.preview = false
    request.token = preview.token
    let result = try await post(request)
    guard !result.sourceRetained, result.externalLinks == 1, result.ids == preview.ids,
          let newDoc = result.ids[doc.id], let newFile = result.ids[attachment.id],
          let newPersonal = result.ids[personal.id] else { throw SyncFailure.invalid }

    // A composition or another edit can defer the incoming removal without consuming it.
    sender.canApply = { !$0.contains(doc.id) }
    do {
        try await sender.synchronize()
        throw SyncFailure.invalid
    } catch SyncFailure.busy {}
    guard try source.syncCursor() == request.sourceSeq, try source.load(doc.id).rows == [row] else {
        throw SyncFailure.invalid
    }
    sender.canApply = nil
    try await sender.synchronize()
    try await space.privateSync.retireTransferred(personal.id, endpoint: from)
    try await space.privateSync.retireTransferred(personal.id, endpoint: from)
    try await receiver.synchronize()
    let rows = try destination.load(newDoc).rows
    let transferred = try destination.entries()
    guard try source.explorerEntries().allSatisfy({ $0.id == other.id || $0.isDraft }),
          let copy = rows.first, copy.id != row.id, copy.content.count == 3,
          copy.content[1].fileID == newFile, copy.content[2].text == other.name,
          let saved = copy.content[0].assetID,
          let live = transferred.first(where: { $0.id == newFile })?.assetID,
          try Data(contentsOf: destination.assetURL(saved)) == original,
          try Data(contentsOf: destination.assetURL(live)) == latest,
          try destination.load(newPersonal).rows.first?.content == edited.content else {
        throw SyncFailure.invalid
    }
    do {
        try await offline.synchronize()
        throw SyncFailure.invalid
    } catch WorkspaceStoreError.conflict {}
    guard try peer.syncCursor() == request.sourceSeq, try peer.pendingSync() != nil,
          try peer.load(doc.id).rows == [edited] else { throw SyncFailure.invalid }

    // Applying the removal closed the last tab. No second worker should reopen its package.
    space.publish(try source.entries())
    let group = AccountOrganization(id: UUID().uuidString, name: "출발 팀", role: "admin")
    let choice = WorkspaceChoice(id: source.id, name: source.name, organizationID: group.id,
                                 remote: nil, copy: nil, isDefault: false)
    let side = TransferWorkspace(choice: choice, space: space, group: group, endpoint: from)
    precondition(space.windows.isEmpty && space.lease == nil && !space.sync.running)
    fixture.stop()
    try await side.synchronize { result.ids.keys.allSatisfy { space.byID[$0] == nil } }
    do {
        try await side.synchronize { space.byID[other.id] == nil }
        throw SyncFailure.invalid
    } catch SyncFailure.busy {}
    do {
        try await side.synchronize()
        throw SyncFailure.invalid
    } catch SyncFailure.busy {}
}
