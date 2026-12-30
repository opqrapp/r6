#if R6_BLOOD_TESTS
import Foundation

@MainActor
@_cdecl("test_saved_autosave")
func testSavedAutosave(_ id: UInt64) -> Bool {
    let service = DesktopService.shared
    guard let store = service.fixture, let item = try? service.entry(id),
          let saved = try? store.load(item.id) else { return false }
    return saved.rows.first?.content.first?.text == "본문" && saved.revision == 3 && !service.editing.contains(item.id)
}

extension ServiceChecks {
    func checkDesktopAutosave() throws {
        guard let store = service.fixture else { throw WorkspaceStoreError.corrupt }
        let rows = ["첫 행", "다음 행"].map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: $0)]) }
        let item = try store.create(.document, name: "행 저장 확인", parent: nil, rows: rows)
        let id = service.number(item.id)
        let original = try call(2, id)
        guard let document = service.documents[item.id] else { throw WorkspaceStoreError.invalidEntry }

        let update = #"{"index":1,"text":"다음 행 값"}"#
        try call(652, id, parent: 1, text: update, success: false)
        try call(652, id, parent: 2, text: #"{"index":1,"text":"\ue000"}"#, success: false)
        try call(652, id, parent: 2, text: #"{"index":1,"text":"두\n줄"}"#, success: false)
        try check(call(2, id) == original)

        // A suspended worker cannot change the cache, acknowledge the save or
        // hold the main actor when the UI polls for completion.
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        store.beforeAutosaveCommit = {
            entered.signal()
            guard release.wait(timeout: .now() + 5) == .success else { throw WorkspaceStoreError.corrupt }
        }
        defer {
            release.signal()
            store.beforeAutosaveCommit = nil
        }
        try call(653, id, parent: 2, text: update)
        try check(entered.wait(timeout: .now() + 5) == .success)
        guard let write = service.autosave, case .content(let changed, _) = write.staged.request.changes else {
            throw WorkspaceStoreError.invalidRows
        }
        try check(changed.count == 1 && changed[0].id == rows[1].id)
        try check(document.bytes == original && document.revision == item.revision)
        try check(call(654, id) == Data("pending".utf8))
        try call(654, .max, parent: 1, success: false)
        try call(653, id, parent: 2, text: update, success: false)
        release.signal()
        try call(654, id, parent: 1)
        try check(service.autosave == nil)
        let committed = try store.load(item.id)
        try check(committed.rows[0] == rows[0] && committed.rows[1].id == rows[1].id)
        try check(committed.rows[1].content.first?.text == "다음 행 값")
        let file = try call(2, id)
        try check(Outline(data: file).rows[1].text == "다음 행 값")

        // The full fallback also stages its row identities until commit.
        let replacement = #"{"version":2,"rows":[{"id":3,"parent":0,"style":1,"text":"제목"}]}"#
        store.beforeAutosaveCommit = { throw WorkspaceStoreError.conflict }
        try call(655, id, text: replacement)
        try call(654, id, parent: 1, success: false)
        try check(document.content.ids[2] == rows[1].id && document.content.ids[3] == nil)
        try check(call(2, id) == file && store.load(item.id).revision == committed.revision)
        store.beforeAutosaveCommit = nil
        try call(655, id, text: replacement)
        try call(654, id, parent: 1)
        try check(call(2, id) == Data(replacement.utf8))
        try check(document.content.ids[2] == nil && document.content.ids[3] != nil)
        try call(652, id, parent: 3, text: #"{"index":0,"text":"제목 변경"}"#, success: false)
        let other = try store.load(item.id)
        _ = try store.save(item.id, revision: other.revision, rows: rows)
        try call(655, id, text: replacement, success: false)
        try check(store.load(item.id).rows == rows)
        try checkAutosaveOutbox(in: store.url.deletingLastPathComponent())
    }

    // Use the real local outbox, with no transport or account. Acknowledge
    // the initial snapshot before checking the isolated one-row operation.
    private func checkAutosaveOutbox(in directory: URL) throws {
        let store = try WorkspaceStore(url: directory.appending(component: "대기열.r6workspace"), create: true)
        let rows = ["유지", "수정"].map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: $0)]) }
        let item = try store.create(.document, name: "동기화", parent: nil, rows: rows)
        try store.enableSync(server: AppChannel.dev.server, workspace: store.id, publish: true)
        guard let seed = try store.pendingSync() else { throw SyncFailure.invalid }
        try store.receiveSync(SyncEvent(seq: 1, payload: seed, digest: SyncEvent.hash(seed)), files: [:])
        try check(store.pendingSync() == nil)
        let local = DesktopService()
        local.fixture = store
        let id = local.number(item.id)
        _ = try local.openDocument(id, reload: false)
        var notifications = 0
        store.onSyncQueued = { notifications += 1 }
        let data = Data(#"{"index":1,"text":"수정 완료"}"#.utf8)
        try local.writeDocument(id, data: data, row: 2, background: true)
        _ = try local.collectAutosave(id, wait: true)
        try check(notifications == 1)
        guard let payload = try store.pendingSync() else { throw SyncFailure.invalid }
        let changes = try SyncOperation.decode(payload).changes
        try check(changes.count == 1 && changes[0].rows.count == 1)
        try check(changes[0].rows[0].id == rows[1].id && changes[0].rows[0].content.first?.text == "수정 완료")
        try store.receiveSync(SyncEvent(seq: 2, payload: payload, digest: SyncEvent.hash(payload)), files: [:])
        try check(store.pendingSync() == nil && store.load(item.id).rows[0] == rows[0])
    }
}
#endif
