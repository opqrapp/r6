import Foundation

/// Both offline clients paste in the same gap before either one contacts the server.
@MainActor
func checkConcurrentInsertions(_ id: String, sender: WorkspaceSync, receiver: WorkspaceSync) async throws {
    let a = sender.store, b = receiver.store
    let original = try a.load(id)

    func paste(_ store: WorkspaceStore, _ label: String) throws -> [WorkspaceRow] {
        let snapshot = try store.load(id)
        var rows = snapshot.rows
        let run = (1...3).map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: "\(label)\($0)")]) }
        rows.insert(contentsOf: run, at: 1)
        let splice = WorkspaceSplice(from: snapshot.rows, to: rows)!
        _ = try store.save(id, revision: snapshot.revision, splice: splice)
        let edit = try SyncOperation.decode(store.pendingSync()!).changes[0]
        precondition(edit.rows.map(\.id) == run.map(\.id) && edit.removed.isEmpty)
        return run
    }
    let left = try paste(a, "A")
    var right = try paste(b, "B")
    // This later pending operation refers to the local insert and must follow its new base.
    right[0].content[0].text = "B 수정"
    let current = try b.load(id)
    _ = try b.saveContent(id, revision: current.revision, rows: [right[0]])
    try await sender.synchronize()
    try await receiver.synchronize()
    try await sender.synchronize()
    let merged = try a.load(id)
    let other = try b.load(id)
    let group = Array(merged.rows[1...6])
    guard merged.rows == other.rows, group == left + right || group == right + left,
          merged.rows.first == original.rows.first, merged.rows.dropFirst(7) == original.rows.dropFirst(),
          try b.pendingSync() == nil else { throw SyncFailure.invalid }

    // There must still be an open interval between the two concurrent runs.
    var between = merged.rows
    between.insert(WorkspaceRow(depth: 0, content: [.init(type: .text, text: "사이")]), at: 4)
    _ = try a.save(id, revision: merged.revision, splice: WorkspaceSplice(from: merged.rows, to: between)!)
    try await sender.synchronize()
    try await receiver.synchronize()
    guard try b.load(id).rows == between, try a.syncCursor() == b.syncCursor() else { throw SyncFailure.invalid }
    print("같은 위치의 오프라인 붙여넣기, 후속 본문 수정, 두 묶음 사이 삽입 통과")
}
