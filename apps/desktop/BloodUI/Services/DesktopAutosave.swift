import Foundation

extension DesktopDocument {
    private struct TextSave: Decodable {
        let index: Int
        let text: String

        @MainActor func apply(to tree: Outline, row: UInt64) throws {
            guard tree.rows.indices.contains(index) else { throw WorkspaceStoreError.invalidRows }
            let prior = tree.rows[index]
            let reserved: (Unicode.Scalar) -> Bool = { (0xe000...0xf8ff).contains($0.value) }
            guard prior.id == row, prior.style == .normal, prior.runs.isEmpty,
                  !prior.text.unicodeScalars.contains(where: reserved),
                  !text.unicodeScalars.contains(where: reserved) else { throw WorkspaceStoreError.invalidRows }
            try tree.setText(text, at: index)
        }
    }

    struct Staged {
        let request: WorkspaceSaveRequest
        let tree: Outline
        let ids: WorkspaceIDs
        let bytes: Data?
    }

    func prepareSave(_ data: Data, id: String, row: UInt64?) throws -> Staged {
        if let row {
            let edit = try JSONDecoder().decode(TextSave.self, from: data)
            let next = try tree.copying()
            try edit.apply(to: next, row: row)
            let updated = try content.export.row(next.rows[edit.index])
            let request = WorkspaceSaveRequest(id: id, revision: revision, changes: .content([updated]))
            return Staged(request: request, tree: next, ids: content.ids, bytes: nil)
        }
        let next = try Outline(data: data)
        let old = content.ids
        defer { content.ids = old }
        content.updateIDs(next.rows)
        let rows = try content.rows(next.rows)
        let request = WorkspaceSaveRequest(id: id, revision: revision, changes: .full(rows))
        return Staged(request: request, tree: next, ids: content.ids, bytes: data)
    }

    // Do not change the committed tree, UUIDs or file cache on a failed write.
    func publish(_ staged: Staged, revision: Int64) {
        content.ids = staged.ids
        install(staged.tree, bytes: staged.bytes, revision: revision)
    }
}

@MainActor
struct DesktopAutosave {
    let id: UInt64
    let document: DesktopDocument
    let staged: DesktopDocument.Staged
    let store: WorkspaceStore
    let isPrivate: Bool
    let commit: WorkspaceCommit
}

extension DesktopService {
    func writeDocument(_ id: UInt64, data: Data, row: UInt64?, background: Bool) throws {
        guard autosave == nil else { throw WorkspaceStoreError.conflict }
        let item = try entry(id)
        let store = try documentStore(item, write: true)
        guard let document = documents[item.id], item.revision == document.revision else {
            throw WorkspaceStoreError.conflict
        }
        let staged = try document.prepareSave(data, id: item.id, row: row)
        if background {
            let commit = store.submit(request: staged.request)
            autosave = DesktopAutosave(id: id, document: document, staged: staged, store: store,
                                       isPrivate: item.isPrivateEntry, commit: commit)
            return
        }
        let receipt = try store.save(staged.request)
        document.publish(staged, revision: receipt.revision)
        if item.isPrivateEntry { privateSpace?.privateSync.wake() }
    }

    func collectAutosave(_ id: UInt64, wait: Bool) throws -> Data {
        guard let write = autosave, write.id == id else { throw WorkspaceStoreError.conflict }
        if !wait && write.commit.running { return Data("pending".utf8) }
        autosave = nil
        let receipt = try write.commit.wait()
        // The queue operates on the original package and revision. Never
        // install its completion into a reopened document or another space.
        guard documents[write.staged.request.id] === write.document,
              write.document.revision == write.staged.request.revision else {
            throw WorkspaceStoreError.conflict
        }
        write.document.publish(write.staged, revision: receipt.saved.revision)
        if receipt.queued { write.store.onSyncQueued?() }
        if write.isPrivate { privateSpace?.privateSync.wake() }
        return Data()
    }
}
