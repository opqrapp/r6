import Foundation

func checkTabDocumentCreation(_ store: WorkspaceStore, asset: String) throws {
    let root = try store.create(.document, name: "제목 없음", parent: nil)
    let first = try store.createTabDocument(beside: root)
    precondition(first.parent == nil && first.name == "제목 없음 - 1")
    let folder = try store.create(.folder, name: "개인", parent: nil)
    let source = try store.create(.document, name: "메모", parent: folder.id)
    let occupied = "제목 없음 - 1".decomposedStringWithCanonicalMapping
    _ = try store.create(.folder, name: occupied, parent: folder.id)
    _ = try store.create(.file, name: "제목 없음 - 3", parent: folder.id, assetID: asset)
    let second = try store.createTabDocument(beside: source)
    let fourth = try store.createTabDocument(beside: second)
    precondition(second.parent == folder.id && second.name == "제목 없음 - 2")
    precondition(fourth.parent == folder.id && fourth.name == "제목 없음 - 4")
    let rows = try store.load(fourth.id).rows
    precondition(rows.count == 1 && rows[0].content == WorkspaceStore.blankRow().content)

    try store.update(source.id, name: source.name, parent: nil)
    let before = try store.entries()
    do {
        _ = try store.createTabDocument(beside: source)
        preconditionFailure("기준 탭의 위치가 바뀌었는데 이전 폴더에 문서를 만들었습니다.")
    } catch is WorkspaceIssue {}
    let after = try store.entries()
    precondition(before == after)
    print("새 탭 문서의 폴더별 빈 번호, 파일·폴더 이름 충돌, 기준 위치 재확인 통과")
}
