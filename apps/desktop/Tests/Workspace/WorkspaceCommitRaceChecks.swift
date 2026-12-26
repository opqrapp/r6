import AppKit

// Stop the writer after enqueue. Bound both waits so a deadlock fails the test.
private final class CommitGate: Sendable {
    private let entered = DispatchSemaphore(value: 0)
    private let release = DispatchSemaphore(value: 0)

    func pause() {
        precondition(!Thread.isMainThread)
        entered.signal()
        precondition(release.wait(timeout: .now() + 10) == .success)
    }

    func waitForWriter() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async { [self] in
                precondition(entered.wait(timeout: .now() + 10) == .success)
                continuation.resume()
            }
        }
    }

    func resume() { release.signal() }
}

@MainActor
func checkAutosaveCommitRace(_ session: DocumentSession, in store: WorkspaceStore, document: String) async throws {
    try store.enableSync(server: AppChannel.dev.server, workspace: store.id, publish: true)
    let seed = try store.pendingSync()!
    let initial = try SyncEvent(seq: 1, payload: seed, digest: SyncEvent.hash(seed))
    try store.receiveSync(initial, files: [:])
    let reader = try WorkspaceStore(url: store.url, create: false)
    let before = try reader.load(document)
    let editor = session.editor
    let first = NSRange(location: 0, length: 0)
    editor.setSelectedRange(first)
    editor.insertNewline(nil)
    let inserted = try editor.workspaceRows()
    let prepared = try await session.beginAutosave()!.prepare()
    let gate = CommitGate()
    var notifications = 0
    store.onSyncQueued = { notifications += 1 }
    store.beforeAutosaveCommit = { gate.pause() }
    defer {
        gate.resume()
        store.beforeAutosaveCommit = nil
        store.onSyncQueued = nil
    }
    let commit = try session.submit(to: store, prepared: prepared)
    await gate.waitForWriter()
    precondition(store.hasPendingWrite && session.dirty && notifications == 0)

    // An independent connection sees neither the new rows nor their pending operation.
    let prior = try reader.load(document)
    let pending = try reader.pendingSync()
    precondition(prior.rows == before.rows && prior.revision == before.revision && pending == nil)
    let here = NSRange(location: NSNotFound, length: 0)
    editor.setSelectedRange(first)
    editor.setMarkedText("ㅁ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(editor.hasMarkedText())
    editor.insertText("메인", replacementRange: here)
    let latest = try editor.workspaceRows()
    precondition(latest != inserted && session.dirty && session.revision == prior.revision)

    // Explicit save must join the first commit before writing the later input.
    store.beforeAutosaveCommit = nil
    gate.resume()
    try session.save(to: store)
    await commit.finished()
    let repeated = try session.finish(commit, in: store)
    let final = try reader.load(document)
    precondition(!repeated && notifications == 2 && !session.dirty && !store.hasPendingWrite)
    precondition(final.rows == latest && final.revision == prior.revision + 2 && session.revision == final.revision)
    let queue = try reader.db.query("SELECT payload FROM sync_outbox ORDER BY position") { try $0.string(0) }
    precondition(queue.count == 2)
    let split = try SyncEvent(seq: 2, payload: queue[0], digest: SyncEvent.hash(queue[0]))
    let input = try SyncEvent(seq: 3, payload: queue[1], digest: SyncEvent.hash(queue[1]))
    precondition(split.operation.changes[0].base == initial.operation.operation)
    precondition(input.operation.changes[0].base == split.operation.operation)
    precondition(split.operation.changes[0].rows[0].id == inserted[0].id)
    precondition(input.operation.changes[0].rows[0].content == latest[0].content)

    // A sync receipt arriving during a partial write must follow it, even when
    // the initiating UI task has already been cancelled.
    let partial = CommitGate()
    store.beforeAutosaveCommit = { partial.pause() }
    editor.insertText(" 입력", replacementRange: here)
    let task = Task { @MainActor in try await session.autosave(to: store) }
    await partial.waitForWriter()
    precondition(store.hasPendingWrite && notifications == 2)
    task.cancel()
    DispatchQueue.global().async { partial.resume() }
    try store.receiveSync(split, files: [:])
    try await task.value
    precondition(notifications == 3 && !session.dirty && session.revision == final.revision + 1)
    try store.receiveSync(input, files: [:])
    let last = try reader.pendingSync()!
    let event = try SyncEvent(seq: 4, payload: last, digest: SyncEvent.hash(last))
    precondition(event.operation.changes[0].base == input.operation.operation)
    try store.receiveSync(event, files: [:])
    let empty = try reader.pendingSync()
    let cursor = try reader.syncCursor()
    precondition(cursor == 4 && empty == nil && notifications == 3)
    try await checkCaretDuringCommit(session, store: store)
}

@MainActor
private func checkCaretDuringCommit(_ session: DocumentSession, store: WorkspaceStore) async throws {
    let editor = session.editor
    editor.trackSharedEdits = true
    defer { editor.trackSharedEdits = false }
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    let row = editor.workspaceRowID!
    let original = try store.syncTextPositions(in: session.id, row: row)!
    precondition(editor.outline.rows[0].text.hasPrefix("메인"))
    let anchor = original.anchor(at: 0)
    let here = NSRange(location: NSNotFound, length: 0)
    let gate = CommitGate()
    defer {
        gate.resume()
        store.beforeAutosaveCommit = nil
    }
    store.beforeAutosaveCommit = { gate.pause() }
    editor.insertText("메", replacementRange: here)
    let task = Task { @MainActor in try await session.autosave(to: store) }
    await gate.waitForWriter()
    editor.insertText("인", replacementRange: here)
    let live = try editor.workspaceRows(at: IndexSet(integer: 0))[0].content
    let draft = PresenceTextPositions(saved: original, live: live, hint: session.textEditHint(at: 0))
    precondition(store.hasPendingWrite && draft.offset(for: anchor) == 2)
    store.beforeAutosaveCommit = nil
    gate.resume()
    try await task.value
    let partial = try store.syncTextPositions(in: session.id, row: row)!
    let next = PresenceTextPositions(saved: partial, live: live, hint: session.textEditHint(at: 0))
    precondition(partial.offset(for: anchor) == 1 && next.offset(for: anchor) == 2)
    try await session.autosave(to: store)
    let final = try store.syncTextPositions(in: session.id, row: row)!
    precondition(final.offset(for: anchor) == 2 && session.textEditHint(at: 0) == nil)
    for _ in 0..<2 {
        let payload = try store.pendingSync()!
        let event = try SyncEvent(seq: store.syncCursor() + 1, payload: payload, digest: SyncEvent.hash(payload))
        try store.receiveSync(event, files: [:])
    }
    print("반복어를 입력하는 도중 자동 저장이 끝나도 원래 문자의 커서 유지 통과")
}
