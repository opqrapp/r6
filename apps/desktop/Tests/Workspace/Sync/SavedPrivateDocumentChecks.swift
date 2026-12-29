import Foundation

@MainActor
func checkPrivateDocumentTitles(_ sender: PrivateTabTransfer, _ receiver: PrivateTabTransfer) async throws {
    let workspace = sender.space.store
    let planning = try workspace.create(.folder, name: "기획", parent: nil)
    let archive = try workspace.create(.folder, name: "보관", parent: nil)
    try await WorkspaceSync(store: workspace, endpoint: sender.endpoint).synchronize()
    try await WorkspaceSync(store: receiver.space.store, endpoint: receiver.endpoint).synchronize()

    let first = try workspace.createDraft(name: "개인 회의록", parent: planning.id)
    let second = try workspace.createDraft(name: first.name, parent: archive.id)
    for item in [first, second] {
        _ = try await sender.push(item.id, local: item.revision)
        try await receiver.pull(item.id)
    }

    // A receiver-side rename would also overwrite the original title on the next upload.
    let received = try receiver.store.load(second.id)
    var row = received.rows[0]
    row.content = [.init(type: .text, text: "두 번째 기기의 수정")]
    let revision = try receiver.store.saveContent(second.id, revision: received.revision, rows: [row])
    _ = try await receiver.push(second.id, local: revision)
    try await sender.pull(second.id)
    guard try sender.store.load(second.id).rows == [row] else { throw SyncFailure.invalid }
    for device in [sender, receiver] {
        let visible = try device.space.store.explorerEntries()
        let stored = try device.store.entries()
        for item in [first, second] {
            guard let entry = visible.first(where: { $0.id == item.id }),
                  entry.isDraft, entry.parent == item.parent, entry.name == item.name,
                  stored.contains(where: { $0.id == item.id && $0.name == item.name }) else {
                throw WorkspaceIssue("다른 폴더에 있는 동명 개인 문서의 이름이나 위치가 동기화 중 바뀌었습니다.")
            }
        }
    }
    for item in [first, second] {
        try await sender.close(item.id, force: true)
        try await receiver.reconcile(item.id, head: nil)
    }
}

@MainActor
func checkSavedPrivateDocuments(_ a: PrivateTabTransfer, _ b: PrivateTabTransfer) async throws {
    let owner = a.space.store
    let before = try owner.entries()
    let item = try owner.createDraft(name: "바깥으로 옮긴 초안", parent: nil)
    var row = try a.store.load(item.id).rows[0]
    row.content = [.init(type: .text, text: "보관할 본문")]
    let edit = WorkspaceSaveRequest(id: item.id, revision: item.revision, changes: .content([row]))
    let edited = try a.store.submit(request: edit).wait().saved.revision
    let old = try await PrivateTabContent.encoded(url: a.store.url, id: item.id, revision: edited)
    do {
        try owner.saveDraft(item.id, revision: item.revision)
        throw SyncFailure.invalid
    } catch WorkspaceStoreError.conflict {}
    guard try a.store.savedDocumentIDs().isEmpty else { throw SyncFailure.invalid }

    let saved = try owner.saveDraft(item.id, revision: edited)
    guard saved == edited + 1, try owner.saveDraft(item.id, revision: saved) == saved else {
        throw SyncFailure.invalid
    }
    do {
        try await a.space.privateSync.close(item.id, force: true, expecting: saved)
        throw SyncFailure.invalid
    } catch PrivateTabSyncError.changed {}
    let reopened = try WorkspaceStore(url: owner.url, create: false, readOnly: true)
    guard let entry = try reopened.draftEntries(among: before).first(where: { $0.id == item.id }),
          entry.visibility == .personal, entry.parent == item.parent, entry.name == item.name,
          entry.revision == saved, try reopened.existingPrivateTabStore()?.load(item.id).rows == [row],
          try reopened.entries() == before, try reopened.pendingSync() == nil else {
        throw WorkspaceIssue("저장한 비공개 문서의 재열기 또는 이름·위치 유지 실패")
    }

    let version = try await a.push(item.id, local: saved)
    try await b.pull(item.id)
    let peer = b.space.store
    guard let remote = try peer.draftEntries(among: peer.entries()).first(where: { $0.id == item.id }),
          remote.visibility == .personal, remote.parent == entry.parent, remote.name == entry.name,
          try b.store.load(item.id).rows == [row], try peer.pendingSync() == nil else {
        throw WorkspaceIssue("다른 기기에서 저장된 비공개 문서를 찾지 못했습니다.")
    }

    // Race a local edit with an archive written by a client that predates explicit save.
    row.content = [.init(type: .text, text: "두 번째 기기에서 수정")]
    _ = try b.store.saveContent(item.id, revision: remote.revision, rows: [row])
    try await a.endpoint.updatePrivateTab(item.id, clientID: a.client, base: version.remote,
                                          action: .write, data: old.data)
    try await b.pull(item.id)
    let kept = try peer.draftEntries(among: peer.entries()).filter { $0.kind == .document }
    guard kept.count == 2, kept.allSatisfy({ $0.visibility == .personal && $0.parent == nil }),
          let copy = kept.first(where: { $0.id != item.id }),
          try b.store.load(copy.id).rows.first?.content == row.content,
          let repaired = try b.store.pendingSavedDocuments().first(where: { $0.id == item.id }) else {
        throw WorkspaceIssue("이전 형식과 충돌 후 저장 상태가 사라졌습니다.")
    }
    _ = try await b.push(item.id, local: repaired.revision)
    guard try await a.endpoint.privateTabContent(item.id).isSaved else { throw SyncFailure.invalid }
    print("비공개 문서 저장, 재열기, 두 기기의 저장 상태와 충돌 사본 보존 통과")
}
