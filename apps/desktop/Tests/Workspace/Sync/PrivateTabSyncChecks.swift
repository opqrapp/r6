import Foundation

private func requirePrivateTab(_ condition: Bool, line: UInt = #line) throws {
    guard condition else { throw WorkspaceIssue("개인 탭 동기화 검사 실패 · \(line)행") }
}

@MainActor
func checkPrivateTabSync() async throws {
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    try checkDraftStorage(fixture.store("개인 공간"))
    let first = try fixture.store("원본")
    _ = try SyncServerFixture.seed(directory: fixture.directory.appending(component: "server"),
                                   token: fixture.token, workspace: first.id)
    try fixture.start()
    let endpoint = try fixture.endpoint(first.id)
    _ = try first.create(.document, name: "일반 문서", parent: nil)
    try first.enableSync(server: endpoint.binding.server, workspace: first.id, publish: true)
    try await WorkspaceSync(store: first, endpoint: endpoint).synchronize()
    let second = try fixture.store("다른 기기")
    try second.enableSync(server: endpoint.binding.server, workspace: first.id, publish: false)
    try await WorkspaceSync(store: second, endpoint: endpoint).synchronize()

    let a = PaneWorkspace(store: first)
    let b = PaneWorkspace(store: second)
    let sender = try PrivateTabTransfer(space: a, endpoint: endpoint) { true }
    let receiver = try PrivateTabTransfer(space: b, endpoint: endpoint) { true }
    let tab = try first.newPrivateTab()
    let file = fixture.directory.appending(component: "계획.txt")
    let bytes = Data("공유하지 않은 첨부".utf8)
    try bytes.write(to: file)
    let asset = try sender.store.importAsset(file)
    let rows = [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "여름 여행")]),
                WorkspaceRow(depth: 1, content: [.init(type: .file, assetID: asset, name: "계획.txt")])]
    let local = try sender.store.save(tab.id, revision: tab.revision, rows: rows)
    try await sender.reconcile(tab.id, head: nil)
    let list = try await endpoint.privateTabIndex(clientID: receiver.client, open: [])
    try requirePrivateTab(list.count == 1 && list.first?.otherOpen == true)
    try await b.privateSync.fetch(tab.id, endpoint: endpoint)
    let downloaded = try receiver.store.load(tab.id)
    try requirePrivateTab(downloaded.rows[0] == rows[0])
    guard let copy = downloaded.rows[1].content[0].assetID else { throw SyncFailure.invalid }
    try requirePrivateTab(try copy != asset && Data(contentsOf: receiver.store.assetURL(copy)) == bytes)
    try requirePrivateTab(try first.pendingSync() == nil && second.entries().count == 1)
    try requirePrivateTab(try await endpoint.previewEntries().count == 1)
    do {
        try await receiver.close(tab.id, force: false)
        throw SyncFailure.invalid
    } catch PrivateTabSyncError.confirmationRequired {}

    do {
        try await sender.promote(tab.id) { throw WorkspaceStoreError.invalidEntry }
        throw SyncFailure.invalid
    } catch WorkspaceStoreError.invalidEntry {}
    let afterFailure = try await endpoint.privateTabIndex(clientID: sender.client, open: [tab.id])
    try requirePrivateTab(afterFailure.first?.sealed == false)
    try await sender.promote(tab.id) {
        _ = try first.promotePrivateTab(tab.id, revision: local, name: "여름 여행", tracking: [])
    }
    try requirePrivateTab(try sender.store.entries().isEmpty && first.load(tab.id).rows[0] == rows[0])
    try requirePrivateTab(try await endpoint.privateTabIndex(clientID: sender.client, open: []).isEmpty)
    try await receiver.reconcile(tab.id, head: nil)
    try requirePrivateTab(try receiver.store.entries().isEmpty)
    try await WorkspaceSync(store: first, endpoint: endpoint).synchronize()
    try await WorkspaceSync(store: second, endpoint: endpoint).synchronize()
    let promoted = try second.entries().filter { $0.id == tab.id }
    try requirePrivateTab(promoted.count == 1 && promoted.first?.parent == nil)
    try await checkPrivateTabRetry(sender)
    try await checkPrivateTabConflicts(sender, receiver)
    try await checkPrivateDraftSync(sender, receiver)
    try await checkPrivateDocumentTitles(sender, receiver)
    try await checkPrivateTabOffline(fixture, sender, receiver)
    try await checkOutgoingDrafts(sender)
    try await checkSavedPrivateDocuments(sender, receiver)
    print("개인 탭과 첨부 동기화, 명시적 저장·닫기, 응답 유실과 오프라인 경합 통과")
}

@MainActor
private func checkPrivateTabRetry(_ sender: PrivateTabTransfer) async throws {
    for committed in [false, true] {
        let tab = try sender.space.store.newPrivateTab()
        let payload = try await PrivateTabContent.encoded(url: sender.store.url, id: tab.id, revision: tab.revision)
        let pending = PrivateTabVersion(sentRevision: tab.revision, sentDigest: payload.digest)
        try sender.store.recordPrivateTab(tab.id, pending)
        if committed {
            try await sender.endpoint.updatePrivateTab(tab.id, clientID: sender.client, base: 0,
                                                       action: .write, data: payload.data)
        }
        // Save again before the worker has resolved the missing receipt.
        let rows = [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "추가 편집")])]
        let next = try sender.store.save(tab.id, revision: tab.revision, rows: rows)
        let saved = try await sender.push(tab.id, local: next)
        try requirePrivateTab(saved == PrivateTabVersion(local: next, remote: committed ? 2 : 1))
        try requirePrivateTab(try await sender.endpoint.privateTabContent(tab.id).rows == rows)
        try await sender.close(tab.id, force: true)
    }
}

@MainActor
private func checkPrivateTabConflicts(_ a: PrivateTabTransfer, _ b: PrivateTabTransfer) async throws {
    let tab = try a.space.store.newPrivateTab()
    let payload = try await PrivateTabContent.encoded(url: a.store.url, id: tab.id, revision: tab.revision)
    // Simulate a commit whose response was lost before the local version could advance.
    try a.store.recordPrivateTab(tab.id, PrivateTabVersion(sentRevision: tab.revision, sentDigest: payload.digest))
    try await a.endpoint.updatePrivateTab(tab.id, clientID: a.client, base: 0, action: .write, data: payload.data)
    try await a.pull(tab.id)
    try await b.pull(tab.id)
    try requirePrivateTab(try a.store.entries().count == 1 && a.store.privateTabVersion(tab.id).remote == 1)
    let local = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "기기 A")])
    let other = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "기기 B")])
    let revision = try a.store.save(tab.id, revision: tab.revision, rows: [local])
    _ = try b.store.save(tab.id, revision: 1, rows: [other])
    let comments = WorkspaceComments()
    comments.open(b.store)
    let segment = CommentSegment(rowID: other.id, start: 0, quote: "기기", prefix: "", suffix: " B")
    let thread = try comments.add(documentID: tab.id, anchor: CommentAnchor(segments: [segment]), body: "충돌 메모")
    try comments.reply(to: thread, body: "답글")
    _ = try await a.push(tab.id, local: revision)
    do {
        try await b.close(tab.id, force: true)
        throw SyncFailure.invalid
    } catch PrivateTabSyncError.changed {}
    try await b.pull(tab.id)
    let copies = try b.store.entries().filter { $0.id != tab.id }
    guard copies.count == 1, let copy = copies.first else { throw SyncFailure.invalid }
    let saved = try b.store.load(copy.id).rows[0]
    try requirePrivateTab(saved.content == other.content && saved.id != other.id)
    let copied = try comments.threads(documentID: copy.id).first
    try requirePrivateTab(copied?.anchor.segments.first?.rowID == saved.id && copied?.id != thread)
    try requirePrivateTab(copied?.messages.map(\.body) == ["충돌 메모", "답글"])
    try requirePrivateTab(try b.store.load(tab.id).rows == [local])
    try await a.close(tab.id, force: true)
    try await b.reconcile(tab.id, head: nil)
    try requirePrivateTab(try b.store.entries().count == 1)
    try await b.close(copy.id, force: true)
}

@MainActor
private func checkPrivateTabOffline(_ fixture: SyncServerFixture, _ a: PrivateTabTransfer,
                                    _ b: PrivateTabTransfer) async throws {
    let id = try a.space.store.newPrivateTab().id
    try await a.reconcile(id, head: nil)
    try await b.pull(id)
    fixture.stop()
    do {
        try await a.close(id, force: false)
        throw SyncFailure.invalid
    } catch PrivateTabSyncError.confirmationRequired {}
    try await a.close(id, force: true)
    try requirePrivateTab(try a.store.entries().isEmpty && a.store.privateTabVersion(id).pendingClose)
    try fixture.start()
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "새 판")])
    let next = try b.store.save(id, revision: 1, rows: [row])
    _ = try await b.push(id, local: next)
    let reopened = PaneWorkspace(store: try fixture.store("원본", create: false))
    let retry = try PrivateTabTransfer(space: reopened, endpoint: a.endpoint) { true }
    try requirePrivateTab(retry.client == a.client)
    try await retry.reconcile(id, head: nil)
    try requirePrivateTab(try retry.store.load(id).rows == [row])
    try await retry.close(id, force: true)
    try await b.reconcile(id, head: nil)
    try requirePrivateTab(try b.store.entries().isEmpty)
}

@MainActor
private func checkDraftStorage(_ workspace: WorkspaceStore) throws {
    let existing = try workspace.create(.folder, name: "초안", parent: nil)
    let ordinary = try workspace.entries()
    try requirePrivateTab(try !workspace.isDraftWorkspace && workspace.draftEntries(among: ordinary).isEmpty)
    try workspace.prepareDraftFolder()
    let personal = try workspace.privateTabStore()
    guard let folder = try workspace.draftEntries(among: ordinary).first else { throw SyncFailure.invalid }
    try requirePrivateTab(folder.kind == .folder && folder.isDraft && folder.name == "초안 2")
    try workspace.prepareDraftFolder()
    let draft = try workspace.newPrivateTab()
    try requirePrivateTab(draft.isDraft && draft.parent == folder.id)
    try requirePrivateTab(try personal.entries().map(\.id) == [draft.id] && workspace.entries() == ordinary)
    do {
        try personal.db.transaction { try personal.markDraftFolderDeleted(folder.id) }
        throw SyncFailure.invalid
    } catch WorkspaceStoreError.conflict {}
    try workspace.updateDraft(folder.id, name: "여행 준비", parent: existing.id)
    let moved = try workspace.updateDraft(draft.id, name: "일정", parent: nil)
    try requirePrivateTab(moved == 2)
    let reopened = try WorkspaceStore(url: workspace.url, create: false)
    try reopened.prepareDraftFolder()
    let placed = try reopened.draftEntries(among: ordinary)
    try requirePrivateTab(placed.count == 2 && placed[0].parent == existing.id && placed[0].name == "여행 준비")
    try requirePrivateTab(placed[1].parent == nil && placed[1].name == "일정" && placed[1].id == draft.id)
    try personal.db.transaction { try personal.markDraftFolderDeleted(folder.id) }
    try reopened.prepareDraftFolder()
    try requirePrivateTab(try reopened.isDraftWorkspace && reopened.draftEntries(among: ordinary) == [placed[1]])
    let next = try reopened.newPrivateTab()
    let recreated = try reopened.draftEntries(among: ordinary)
    try requirePrivateTab(recreated.count == 3 && recreated[0].name == "초안 2" && recreated[0].id != folder.id)
    try requirePrivateTab(next.parent == recreated[0].id && recreated[1] == placed[1] && recreated[2] == next)
    try requirePrivateTab(try reopened.entries() == ordinary)
}

@MainActor
private func checkPrivateDraftSync(_ sender: PrivateTabTransfer, _ receiver: PrivateTabTransfer) async throws {
    let workspace = sender.space.store
    let other = receiver.space.store
    try workspace.prepareDraftFolder()
    try other.prepareDraftFolder()
    func exchange(_ peer: PrivateTabTransfer) async throws -> DraftFolder {
        guard let state = try peer.store.draftFolder() else { throw SyncFailure.invalid }
        let index = try await peer.endpoint.privateTabListing(clientID: peer.client, open: [],
                                                             folder: state.pending ? state : nil)
        guard let remote = index.folder else { throw SyncFailure.invalid }
        if remote.revision > state.revision {
            try requirePrivateTab(try peer.space.store.acceptDraftFolder(remote, replacing: state))
        }
        guard let result = try peer.store.draftFolder() else { throw SyncFailure.invalid }
        return result
    }
    let original = try await exchange(sender)
    try requirePrivateTab(try await exchange(receiver) == original)
    try workspace.updateDraft(original.id, name: "비공개 구상", parent: nil)
    let renamed = try await exchange(sender)
    try requirePrivateTab(try await exchange(receiver) == renamed)
    try requirePrivateTab(renamed.name == "비공개 구상" && renamed.id == original.id)
    let draft = try workspace.newPrivateTab()
    try await sender.reconcile(draft.id, head: nil)
    try await receiver.pull(draft.id)
    try await checkDraftComments(draft, sender, receiver)
    try workspace.updateDraft(draft.id, name: "개인 계획", parent: nil)
    let local = try sender.store.load(draft.id)
    _ = try await sender.push(draft.id, local: local.revision)
    try await receiver.pull(draft.id)
    let item = try other.draftEntries(among: other.entries()).first { $0.id == draft.id }
    try requirePrivateTab(item?.isDraft == true && item?.parent == nil && item?.name == "개인 계획")
    try requirePrivateTab(try other.entries().allSatisfy { $0.id != draft.id } && other.pendingSync() == nil)
    try await sender.close(draft.id, force: true)
    try await receiver.reconcile(draft.id, head: nil)
    try requirePrivateTab(try receiver.store.draftLocation(draft.id) == nil)
    try requirePrivateTab(try CommentStore(sender.store).threads(documentID: draft.id).isEmpty)
    try requirePrivateTab(try CommentStore(receiver.store).threads(documentID: draft.id).isEmpty)
    // A new draft on a disconnected peer must get a fresh folder after the original was removed.
    try workspace.deleteDraftFolder(workspace.draftFolderContents(original.id))
    let deleted = try await exchange(sender)
    try requirePrivateTab(deleted.deleted)
    let offline = try other.newPrivateTab()
    let recreated = try await exchange(receiver)
    try requirePrivateTab(recreated.pending && !recreated.deleted && recreated.id != original.id)
    let published = try await exchange(receiver)
    try requirePrivateTab(try await exchange(sender) == published)
    try requirePrivateTab(try other.draftFolderContents(published.id).ids == [offline.id])
    try await receiver.close(offline.id, force: true)
}

@MainActor
private func checkDraftComments(_ draft: WorkspaceEntry, _ sender: PrivateTabTransfer,
                                _ receiver: PrivateTabTransfer) async throws {
    let workspace = sender.space.store
    guard let folder = draft.parent, let row = try sender.store.load(draft.id).rows.first else {
        throw SyncFailure.invalid
    }
    let confirmed = try workspace.draftFolderContents(folder)
    let comments = WorkspaceComments()
    comments.open(sender.store)
    let thread = try comments.add(documentID: draft.id, anchor: .blank(rowID: row.id), body: "메모 확인")
    do {
        try workspace.deleteDraftFolder(confirmed)
        throw SyncFailure.invalid
    } catch WorkspaceStoreError.conflict {}
    let revision = try sender.store.load(draft.id).revision
    try requirePrivateTab(revision == draft.revision + 1)
    _ = try await sender.push(draft.id, local: revision)
    try await receiver.pull(draft.id)
    let other = WorkspaceComments()
    other.open(receiver.store)
    let message = try other.threads(threadID: thread).first?.messages.first
    try requirePrivateTab(message?.body == "메모 확인" && message?.authorID == other.userID)
    try requirePrivateTab(try CommentStore(workspace).threads().isEmpty)
    try requirePrivateTab(try CommentStore(receiver.space.store).threads().isEmpty)
    let copy = try FindSource.Copy(url: workspace.url, localID: workspace.id, binding: workspace.syncBinding())
    let find = FindSource(id: workspace.id, title: "개인", documentID: nil, copy: copy, endpoint: sender.endpoint)
    let remote = try await find.remotePrivateTabs(known: [:])
    try requirePrivateTab(remote[draft.id]?.items.contains {
        $0.isPrivateTab && $0.path.contains("비공개 구상") && $0.text == "메모 확인"
    } == true)
    let local = try await find.local(editing: nil)
    try requirePrivateTab(local.privateTabs[draft.id]?.items.contains {
        $0.isPrivateTab && $0.path.contains("비공개 구상") && $0.text == "메모 확인"
    } == true)
}
