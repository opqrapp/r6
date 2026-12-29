import Foundation

@MainActor
func checkTabDocumentCreation(_ store: WorkspaceStore, asset: String) throws {
    let folder = try store.create(.folder, name: "문서 모음", parent: nil)
    let linked = try store.create(.file, name: "일정 원본", parent: folder.id, assetID: asset)
    let before = try store.entries()
    let first = try store.newPrivateTab()
    let second = try store.newPrivateTab()
    let personal = try store.privateTabStore()
    precondition(first.name == "제목 없음 1" && second.name == "제목 없음 2")
    precondition(personal.id != store.id && personal.url.deletingLastPathComponent() == store.url.deletingLastPathComponent())
    let original = try store.assetURL(asset)
    let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    try FileManager.default.copyItem(at: original, to: file)
    let copy = try personal.privateAttachment(asset, from: store)
    let imported = try personal.importAsset(file)
    precondition(imported == copy && copy != asset)
    let rows = [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "여름 워크숍")]),
                WorkspaceRow(depth: 1, content: [.init(type: .file, assetID: copy, name: "일정.txt")]),
                WorkspaceRow(depth: 1, content: [.init(type: .link, fileID: linked.id, name: linked.name)])]
    let content = WorkspaceContent()
    let outline = try content.load(rows)
    let token = try content.encode(rows[1].content)
    let revision = try personal.save(first.id, revision: first.revision, rows: rows)
    let reopened = try WorkspaceStore(url: store.url, create: false, readOnly: true)
    let restored = try reopened.existingPrivateTabStore()?.load(first.id)
    let unchanged = try reopened.entries()
    precondition(restored?.rows == rows && before == unchanged)
    do {
        _ = try store.promotePrivateTab(first.id, revision: revision, name: folder.name, tracking: [])
        preconditionFailure("이미 있는 이름으로 문서를 저장했습니다.")
    } catch is WorkspaceIssue {}
    do {
        _ = try store.promotePrivateTab(first.id, revision: first.revision, name: "지난 판", tracking: [])
        preconditionFailure("이미 바뀐 글을 저장했습니다.")
    } catch WorkspaceStoreError.conflict {}
    // A same-size damaged file must not replace the intact attachment when reusing its ID.
    let bytes = try Data(contentsOf: original)
    var damaged = bytes
    precondition(!damaged.isEmpty)
    damaged[0] ^= 1
    try damaged.write(to: original)
    do {
        _ = try store.promotePrivateTab(first.id, revision: revision, name: "여름 워크숍", tracking: [])
        throw WorkspaceIssue("손상된 첨부를 재사용했습니다.")
    } catch WorkspaceStoreError.missingAsset {}
    let retained = try Data(contentsOf: personal.assetURL(copy))
    let afterFailure = try store.entries()
    precondition(retained == bytes && afterFailure == before)
    try bytes.write(to: original)
    let originalRows = try personal.load(first.id).rows
    precondition(originalRows == rows)
    let mapping = try store.promotePrivateTab(first.id, revision: revision, name: "여름 워크숍", tracking: [copy])
    try personal.removePrivateTab(first.id)
    let saved = try store.load(first.id)
    let items = try store.entries()
    precondition(items.count == before.count + 1)
    precondition(items.contains { $0.id == first.id && $0.name == "여름 워크숍" && $0.parent == nil })
    precondition(saved.rows.map(\.id) == rows.map(\.id))
    precondition(mapping[copy] == asset && saved.rows[1].content.first?.assetID == asset)
    precondition(saved.rows.last?.content.first?.fileID == linked.id)
    content.remapPrivateAssets(mapping)
    let exported = try content.rows(outline.rows)
    let newToken = try content.encode(saved.rows[1].content)
    precondition(content.hasAttachments && token == newToken && exported == saved.rows)
    let copyURL = try personal.assetURL(copy)
    try personal.clearUnusedPrivateAssets()
    precondition(FileManager.default.fileExists(atPath: copyURL.path))
    try personal.removePrivateTab(second.id)
    try personal.clearUnusedPrivateAssets()
    precondition(!FileManager.default.fileExists(atPath: copyURL.path))
    precondition(FileManager.default.fileExists(atPath: original.path))
    let remaining = try personal.entries()
    precondition(remaining.isEmpty)
    print("개인 탭 생성·보존·이름 충돌·버전 확인·첨부와 본문 최상위 저장·종료 통과")
}
