import Foundation

extension WorkspaceFileTransfer {
    func apply(in store: WorkspaceStore, to destination: WorkspaceEntry?) throws -> String {
        try apply(in: store, to: destination) { entry, name, parent in
            if entry.isPrivateEntry {
                try store.updateDraft(entry.id, name: name, parent: parent)
            } else {
                try store.update(entry.id, name: name, parent: parent)
            }
        }
    }
}

@MainActor
func checkWorkspaceFileTransfer(_ directory: URL) throws {
    let store = try WorkspaceStore(url: directory.appending(component: "파일 이동.r6workspace"), create: true)
    let source = try store.create(.folder, name: "기획", parent: nil)
    let target = try store.create(.folder, name: "보관", parent: nil)
    let url = directory.appending(component: "제안.pdf")
    try Data("첫째".utf8).write(to: url)
    let asset = try store.importAsset(url)
    let file = try store.create(.file, name: "제안.pdf", parent: source.id, assetID: asset)
    let cut = WorkspaceFileTransfer(source: file, move: true)
    let copy = WorkspaceFileTransfer(source: file, move: false)
    let initial = try store.entries()
    precondition(copy.pasteName(in: initial, parent: target.id) == file.name)
    precondition(copy.pasteName(in: initial, parent: source.id) == "제안 복사.pdf")

    let first = try copy.apply(in: store, to: target)
    let title = "제안 복사.pdf".decomposedStringWithCanonicalMapping
    let link = WorkspacePart(type: .link, fileID: file.id, name: file.name)
    let document = try store.create(.document, name: title, parent: target.id,
                                    rows: [WorkspaceRow(depth: 0, content: [link])])
    let siblings = try store.entries()
    precondition(cut.pasteName(in: siblings, parent: target.id) == "제안 복사 2.pdf")
    precondition(copy.pasteName(in: siblings, parent: target.id) == "제안 복사 2.pdf")
    var hidden = file
    hidden.name = ".env"
    let dotFile = WorkspaceFileTransfer(source: hidden, move: false)
    precondition(dotFile.pasteName(in: [hidden], parent: source.id) == ".env 복사")

    func reject(_ transfer: WorkspaceFileTransfer, _ destination: WorkspaceEntry?, line: UInt = #line) throws {
        let before = try store.explorerEntries()
        do {
            _ = try transfer.apply(in: store, to: destination)
            preconditionFailure("잘못된 파일 붙여넣기 허용 (\(line))")
        } catch {
            let after = try store.explorerEntries()
            precondition(before == after, "붙여넣기 실패 후 파일 변경 (\(line))")
        }
    }

    try store.prepareDraftFolder()
    guard let draft = try store.explorerEntries().first(where: { $0.isDraft && $0.kind == .folder }) else {
        preconditionFailure("초안 폴더 없음")
    }
    let inDrafts = try copy.apply(in: store, to: draft)
    let besideDocument = try copy.apply(in: store, to: document)
    let visible = try store.explorerEntries()
    precondition(visible.filter { $0.id == draft.id } == [draft])
    precondition(visible.contains { $0.id == inDrafts && $0.parent == draft.id && $0.assetID == asset })
    precondition(visible.contains { $0.id == besideDocument && $0.parent == target.id })
    precondition(visible.first { $0.id == inDrafts }?.name == file.name)
    precondition(visible.first { $0.id == besideDocument }?.name == "제안 복사 2.pdf")

    // Replacing a file keeps its entry ID and revision. Only the copy may reuse the earlier asset.
    try Data("둘째".utf8).write(to: url)
    let replacement = try store.importAsset(url)
    try store.replaceFile(file.id, assetID: replacement)
    try reject(cut, target)
    let second = try copy.apply(in: store, to: nil)
    let entries = try store.entries()
    guard let current = entries.first(where: { $0.id == file.id }) else { preconditionFailure("원본 없음") }
    precondition(current.assetID == replacement && current.parent == source.id)
    precondition(first != second && first != file.id && second != file.id)
    precondition(entries.first { $0.id == first }?.assetID == asset)
    precondition(entries.contains { $0.id == second && $0.parent == nil && $0.assetID == asset })

    let move = WorkspaceFileTransfer(source: current, move: true)
    guard let neighbor = entries.first(where: { $0.id == first }) else { preconditionFailure("대상 파일 없음") }
    store.db.beforeCommit = { throw WorkspaceStoreError.sqlite("저장 실패") }
    try reject(move, neighbor)
    try reject(copy, neighbor)
    store.db.beforeCommit = nil
    let moved = try move.apply(in: store, to: neighbor)
    let result = try store.entries()
    precondition(moved == file.id && result.count == entries.count)
    precondition(result.contains {
        $0.id == file.id && $0.parent == target.id && $0.name == "제안 복사 3.pdf" && $0.assetID == replacement
    })
    try reject(move, nil)
    try reject(copy, current)
    let third = try copy.apply(in: store, to: neighbor)
    let pasted = try store.entries()
    precondition(pasted.contains { $0.id == third && $0.name == "제안 복사 4.pdf" && $0.parent == target.id && $0.assetID == asset })
    precondition(pasted.contains(neighbor))
    let saved = try store.load(document.id)
    precondition(saved.rows.first?.content.first?.fileID == moved)
    let folderCut = WorkspaceFileTransfer(source: target, move: true)
    try reject(folderCut, target)
    try reject(WorkspaceFileTransfer(source: target, move: false), draft)
    let movedFolder = try folderCut.apply(in: store, to: draft)
    guard let nested = try store.explorerEntries().first(where: { $0.id == movedFolder }),
          nested.parent == draft.id, try store.entries().contains(neighbor) else { throw SyncFailure.invalid }
    let draftCut = WorkspaceFileTransfer(source: draft, move: true)
    try reject(draftCut, nested)
    try reject(draftCut, neighbor)
    _ = try draftCut.apply(in: store, to: source)
    _ = try WorkspaceFileTransfer(source: nested, move: true).apply(in: store, to: nil)
    let restored = try store.explorerEntries()
    precondition(restored.contains(target) && restored.contains(neighbor))
    precondition(restored.contains { $0.id == draft.id && $0.parent == source.id && $0.name == draft.name })
    print("파일·문서 행과 초안 폴더 간 이동·복사, 기존 링크, 이름 충돌, 저장 실패 복원과 원본 교체 통과")
}
