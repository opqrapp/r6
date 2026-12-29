import Foundation

@MainActor
func checkDraftFolderTransfers(_ directory: URL) throws {
    let owner = try WorkspaceStore(url: directory.appending(component: "개인 배치.r6workspace"), create: true)
    let peer = try WorkspaceStore(url: directory.appending(component: "공유 배치.r6workspace"), create: true)
    let anchor = try owner.create(.folder, name: "초안", parent: nil)
    let document = try owner.create(.document, name: "공동 회의록", parent: nil)
    try owner.enableSync(server: AppChannel.dev.server, workspace: owner.id, publish: true)
    try peer.enableSync(server: AppChannel.dev.server, workspace: owner.id, publish: false)
    _ = try relayDraftChange(from: owner, to: peer, sequence: 1)

    try owner.prepareDraftFolder()
    let personal = try owner.privateTabStore()
    guard let folder = try personal.draftFolder() else { throw SyncFailure.invalid }
    try owner.updateDraft(folder.id, name: "개인 구상", parent: anchor.id)
    let url = directory.appending(component: "비공개 첨부.txt")
    try Data("혼자만 보는 자료".utf8).write(to: url)
    let asset = try personal.importAsset(url)
    let row = WorkspaceRow(depth: 0, content: [.init(type: .file, assetID: asset, name: url.lastPathComponent)])
    let draft = try owner.createDraft(name: "미공개 계획", parent: folder.id, rows: [row])

    // Both the new ordinary folder and its outbox entry must roll back with a failed first child.
    do {
        _ = try owner.create(.file, name: "원본 없음", parent: folder.id)
        preconditionFailure("원본이 없는 파일을 생성했습니다.")
    } catch WorkspaceStoreError.invalidEntry {}
    do {
        try owner.update(anchor.id, name: anchor.name, parent: folder.id)
        preconditionFailure("초안 폴더의 상위 폴더를 그 안으로 옮겼습니다.")
    } catch WorkspaceStoreError.invalidEntry {}
    guard try owner.pendingSync() == nil, try owner.entries() == [anchor, document] else { throw SyncFailure.invalid }

    try owner.update(document.id, name: document.name, parent: folder.id)
    let visible = try owner.explorerEntries()
    precondition(visible.filter { $0.id == folder.id }.count == 1)
    precondition(visible.contains { $0.id == folder.id && $0.isDraft && $0.parent == anchor.id && $0.name == "개인 구상" })
    precondition(visible.contains(draft))
    do {
        try owner.updateDraft(folder.id, name: "개인 구상", parent: folder.id)
        preconditionFailure("초안 폴더를 자기 자신 안에 넣었습니다.")
    } catch WorkspaceStoreError.invalidEntry {}

    // A peer edits the body before the move reaches the server. Both changes must survive replay.
    var rows = try peer.load(document.id).rows
    rows[0].content = [.init(type: .text, text: "동료의 변경")]
    _ = try peer.save(document.id, revision: document.revision, rows: rows)
    _ = try relayDraftChange(from: peer, to: owner, sequence: 2)
    let created = try relayDraftChange(from: owner, to: peer, sequence: 3)
    let moved = try relayDraftChange(from: owner, to: peer, sequence: 4)
    precondition(created.changes.map(\.id) == [folder.id] && created.changes[0].parent == nil)
    precondition(created.changes[0].name == "초안 2" && created.assets.isEmpty)
    precondition(moved.changes.map(\.id) == [document.id] && moved.changes[0].parent == folder.id)
    precondition(moved.changes[0].rows.isEmpty && moved.assets.isEmpty)
    guard try owner.load(document.id).rows == rows, try personal.load(draft.id).rows == [row],
          try peer.entries().allSatisfy({ $0.id != draft.id }), try owner.pendingSync() == nil else {
        throw SyncFailure.invalid
    }

    // Another user's valid move must not cause a cycle in the author's private view.
    try peer.update(anchor.id, name: anchor.name, parent: folder.id)
    _ = try relayDraftChange(from: peer, to: owner, sequence: 5)
    let repaired = try owner.explorerEntries()
    try WorkspaceStore.validateTree(repaired)
    precondition(repaired.contains { $0.id == folder.id && $0.isDraft && $0.parent == nil })
    let child = try owner.create(.folder, name: "일반 하위 폴더", parent: folder.id)
    do {
        try owner.updateDraft(folder.id, name: "개인 구상", parent: child.id)
        preconditionFailure("일반 하위 폴더 안에 초안 폴더를 넣었습니다.")
    } catch WorkspaceStoreError.invalidEntry {}
    try owner.update(document.id, name: document.name, parent: nil)
    try checkFirstDraftChildren(directory)
    try checkConcurrentDraftParents(directory)
    try checkRecreatedDraftParent(directory)
    print("초안 폴더 내 일반 항목, 개인 정보 분리, 순환 방지와 이동 중 동시 편집 통과")
}

@MainActor
private func relayDraftChange(from sender: WorkspaceStore, to peer: WorkspaceStore, sequence: Int64) throws -> SyncOperation {
    guard let payload = try sender.pendingSync() else { throw SyncFailure.invalid }
    let event = try SyncEvent(seq: sequence, payload: payload, digest: SyncEvent.hash(payload))
    try peer.receiveSync(event, files: [:])
    try sender.receiveSync(event, files: [:])
    return event.operation
}

@MainActor
private func checkFirstDraftChildren(_ directory: URL) throws {
    let source = directory.appending(component: "일반 첨부.txt")
    try Data("공유 자료".utf8).write(to: source)
    for kind in [WorkspaceEntry.Kind.folder, .file, .document] {
        let owner = try WorkspaceStore(url: directory.appending(component: "원본-\(kind).r6workspace"), create: true)
        let peer = try WorkspaceStore(url: directory.appending(component: "동료-\(kind).r6workspace"), create: true)
        let folder = try owner.create(.folder, name: "자료", parent: nil)
        try owner.enableSync(server: AppChannel.dev.server, workspace: owner.id, publish: true)
        try peer.enableSync(server: AppChannel.dev.server, workspace: owner.id, publish: false)
        _ = try relayDraftChange(from: owner, to: peer, sequence: 1)
        try owner.prepareDraftFolder()
        guard let draft = try owner.privateTabStore().draftFolder() else { throw SyncFailure.invalid }
        let id: String
        if kind == .folder {
            try owner.update(folder.id, name: folder.name, parent: draft.id)
            id = folder.id
        } else {
            let asset = kind == .file ? try owner.importAsset(source) : nil
            if kind == .file { _ = try peer.importAsset(source) }
            id = try owner.create(kind, name: "일반 항목", parent: draft.id, assetID: asset).id
        }
        let parent = try relayDraftChange(from: owner, to: peer, sequence: 2)
        let operation = try relayDraftChange(from: owner, to: peer, sequence: 3)
        precondition(parent.changes.map(\.id) == [draft.id] && operation.changes.map(\.id) == [id])
        precondition(operation.assets.count == (kind == .file ? 1 : 0))
        guard try peer.entries().contains(where: { $0.id == id && $0.parent == draft.id }),
              try owner.pendingSync() == nil else { throw SyncFailure.invalid }
        try owner.deleteDraftFolder(owner.draftFolderContents(draft.id))
        let visible = try owner.explorerEntries()
        precondition(visible.contains { $0.id == draft.id && !$0.isPrivateEntry })
        precondition(visible.contains { $0.id == id && $0.parent == draft.id })
    }
}

@MainActor
private func checkConcurrentDraftParents(_ directory: URL) throws {
    let a = try WorkspaceStore(url: directory.appending(component: "기기1.r6workspace"), create: true)
    let b = try WorkspaceStore(url: directory.appending(component: "기기2.r6workspace"), create: true)
    _ = try a.create(.folder, name: "공유 자료", parent: nil)
    try a.enableSync(server: AppChannel.dev.server, workspace: a.id, publish: true)
    try b.enableSync(server: AppChannel.dev.server, workspace: a.id, publish: false)
    _ = try relayDraftChange(from: a, to: b, sequence: 1)
    try a.prepareDraftFolder()
    guard let folder = try a.privateTabStore().draftFolder() else { throw SyncFailure.invalid }
    try b.privateTabStore().writeDraftFolder(folder)

    // Both devices have the same private folder, and both add its first ordinary child offline.
    let first = try a.create(.document, name: "첫 번째", parent: folder.id)
    let second = try b.create(.folder, name: "두 번째", parent: folder.id)
    _ = try relayDraftChange(from: a, to: b, sequence: 2)
    _ = try relayDraftChange(from: a, to: b, sequence: 3)
    _ = try relayDraftChange(from: b, to: a, sequence: 4)
    for store in [a, b] {
        let visible = try store.explorerEntries()
        guard visible.filter({ $0.id == folder.id && $0.isDraft }).count == 1,
              visible.contains(first), visible.contains(second), try store.pendingSync() == nil,
              try store.syncVersion(folder.id) == a.syncVersion(folder.id) else { throw SyncFailure.invalid }
    }
    print("두 기기에서 초안 폴더에 동시에 추가한 첫 일반 항목 보존 통과")
}

@MainActor
private func checkRecreatedDraftParent(_ directory: URL) throws {
    let store = try WorkspaceStore(url: directory.appending(component: "다시 만들기.r6workspace"), create: true)
    try store.prepareDraftFolder()
    guard let folder = try store.privateTabStore().draftFolder() else { throw SyncFailure.invalid }
    let ordinary = try store.create(.document, name: "제목 없음 1", parent: folder.id)
    let tab = try store.newPrivateTab()
    precondition(tab.name == "제목 없음 2" && tab.parent == folder.id)
    try store.updateDraft(tab.id, name: tab.name, parent: nil)
    try store.deleteDraftFolder(store.draftFolderContents(folder.id))

    // Pasting beside the remaining ordinary document must not recreate the deleted folder.
    guard let source = try store.explorerEntries().first(where: { $0.id == tab.id }) else { throw SyncFailure.invalid }
    let transfer = try WorkspaceFileTransfer.captureDocument(source, move: false, in: store)
    let id = try transfer.apply(in: store, to: ordinary)
    let next = try store.newPrivateTab()
    let visible = try store.explorerEntries()
    precondition(next.parent != nil && next.parent != folder.id)
    precondition(visible.contains { $0.id == id && $0.parent == folder.id && $0.isPrivateEntry })
    precondition(visible.contains(ordinary))
    print("초안과 일반 항목의 이름 충돌, 삭제 후 일반 폴더에 붙여넣기와 새 탭 생성 통과")
}
