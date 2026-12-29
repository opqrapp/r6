import Foundation

@MainActor
func checkExplorerDocumentTransfer(_ directory: URL) throws {
    let store = try WorkspaceStore(url: directory.appending(component: "탐색기 문서.r6workspace"), create: true)
    try store.prepareDraftFolder()
    guard let drafts = try store.explorerEntries().first(where: { $0.isDraft && $0.kind == .folder }) else {
        preconditionFailure("초안 폴더 없음")
    }
    let folder = try store.create(.folder, name: "보관", parent: nil)
    let neighbor = try store.create(.document, name: "기존 문서", parent: folder.id)
    let rows = [
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "처음")]),
        WorkspaceRow(depth: 1, content: [.init(type: .link, fileID: neighbor.id, name: neighbor.name)])
    ]
    let source = try store.create(.document, name: "회의록.v1", parent: nil, rows: rows)
    var edited = rows
    edited[0].content = [.init(type: .text, text: "복사 시점")]
    let revision = try store.save(source.id, revision: source.revision, rows: edited)
    let copy = try WorkspaceFileTransfer.captureDocument(source, move: false, in: store)
    let cut = try WorkspaceFileTransfer.captureDocument(source, move: true, in: store)
    precondition(copy.source.revision == revision && copy.rows == edited && cut.rows == nil)
    _ = try store.save(source.id, revision: revision, rows: rows)

    func paste(_ transfer: WorkspaceFileTransfer, at destination: WorkspaceEntry?) throws -> String {
        try transfer.apply(in: store, to: destination)
    }
    let first = try paste(copy, at: drafts)
    let second = try paste(copy, at: neighbor)
    let firstRows = try store.load(first).rows
    let secondRows = try store.load(second).rows
    let ids = Set((rows + firstRows + secondRows).map(\.id))
    precondition(ids.count == 6 && firstRows.map(\.depth) == [0, 1])
    precondition(firstRows.map(\.content) == edited.map(\.content) && secondRows.map(\.content) == edited.map(\.content))
    let moved = try paste(cut, at: drafts)
    let publicEntries = try store.entries()
    let latest = try store.load(moved)
    precondition(moved == source.id && latest.rows == rows)
    precondition(publicEntries.contains { $0.id == first && $0.name == source.name && $0.parent == drafts.id })
    precondition(publicEntries.contains { $0.id == second && $0.name == source.name && $0.parent == folder.id })
    precondition(publicEntries.contains { $0.id == moved && $0.name == "회의록.v1 복사" && $0.parent == drafts.id })
    do {
        _ = try paste(cut, at: folder)
        preconditionFailure("원본 위치가 바뀐 뒤에도 이동했습니다.")
    } catch SidebarNameFailure.unavailable {}

    let personal = try store.privateTabStore()
    let draft = try store.createDraft(name: "개인 메모", parent: drafts.id, rows: [rows[0]])
    let draftCopy = try WorkspaceFileTransfer.captureDocument(draft, move: false, in: store)
    let draftID = try paste(draftCopy, at: neighbor)
    let sameTitles = try store.explorerEntries().filter { $0.name == draft.name && $0.isDraft }
    precondition(sameTitles.count == 2 && Set(sameTitles.compactMap(\.parent)) == [folder.id, drafts.id])
    do {
        _ = try store.createDraft(name: draft.name, parent: folder.id)
        preconditionFailure("같은 폴더에서 동명 개인 문서를 직접 만들었습니다.")
    } catch is WorkspaceIssue {}
    try store.updateDraft(draftID, name: "다른 이름", parent: folder.id)
    try store.updateDraft(draftID, name: draft.name, parent: folder.id)
    let reopened = try WorkspaceStore(url: store.url, create: false, readOnly: true)
    let reopenedItems = try reopened.explorerEntries()
    precondition(reopenedItems.filter { $0.name == draft.name }.count == 2)
    try store.saveDraft(draft.id, revision: draft.revision)
    guard let saved = try store.explorerEntries().first(where: { $0.id == draft.id }) else {
        preconditionFailure("저장된 개인 문서 없음")
    }
    let savedCopy = try WorkspaceFileTransfer.captureDocument(saved, move: false, in: store)
    personal.db.beforeCommit = { throw WorkspaceStoreError.sqlite("저장 실패") }
    do {
        _ = try paste(savedCopy, at: folder)
        preconditionFailure("저장 실패를 무시했습니다.")
    } catch WorkspaceStoreError.sqlite {}
    personal.db.beforeCommit = nil
    let afterFailure = try personal.savedDocumentIDs()
    precondition(afterFailure == [saved.id])
    let savedID = try paste(savedCopy, at: folder)
    let savedCut = try WorkspaceFileTransfer.captureDocument(saved, move: true, in: store)
    let movedID = try paste(savedCut, at: neighbor)
    let entries = try store.explorerEntries()
    precondition(movedID == saved.id && savedID != saved.id && draftID != draft.id)
    precondition(entries.contains { $0.id == draftID && $0.isDraft && $0.parent == folder.id })
    for id in [savedID, movedID] {
        precondition(entries.contains { $0.id == id && $0.visibility == .personal && $0.parent == folder.id })
    }
    precondition(entries.first { $0.id == savedID }?.name == "개인 메모 복사")
    precondition(entries.first { $0.id == movedID }?.name == "개인 메모 복사 2")
    let original = try personal.load(movedID).rows
    let stored = try personal.load(savedID).rows
    let ordinary = try store.entries()
    precondition(ordinary == publicEntries && original == [rows[0]])
    precondition(stored.count == 1 && stored[0].content == rows[0].content && stored[0].id != rows[0].id)
    print("탐색기 문서 복사 시점, 반복 붙여넣기, 이동과 개인 문서 저장 상태 유지 통과")
}
