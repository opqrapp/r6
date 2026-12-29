import Foundation

@MainActor
func checkBackgroundAssetImport() async throws {
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    let store = try fixture.store("첨부 가져오기")
    let source = fixture.directory.appending(component: "원본.txt")
    let contents = Data("original".utf8)
    try contents.write(to: source)
    let first = try await store.importAssetInBackground(source)
    let stored = try store.assetURL(first)
    let duplicate = try await store.importAssetInBackground(source)
    let files = try FileManager.default.contentsOfDirectory(atPath: stored.deletingLastPathComponent().path)
    precondition(duplicate == first && files == [first])

    // Size alone cannot establish that an existing copy is still intact.
    try Data("modified".utf8).write(to: stored)
    do {
        _ = try await store.importAssetInBackground(source)
        preconditionFailure("내용이 바뀐 첨부 사본을 재사용했습니다.")
    } catch WorkspaceStoreError.missingAsset {}
    let original = try Data(contentsOf: source)
    precondition(original == contents)
    print("첨부 백그라운드 복사, 중복 제거, 같은 크기의 손상된 사본 거부 통과")
}

@MainActor func checkWorkspaceStore() throws {
    try checkWorkspaceRowJSON()
    func reject(_ action: () throws -> Void, line: UInt = #line) {
        do {
            try action()
            preconditionFailure("저장소가 잘못된 작업을 허용함 (\(line))")
        } catch {}
    }
    func check(_ condition: @autoclosure () throws -> Bool, line: UInt = #line) throws {
        let valid = try condition()
        precondition(valid, "워크스페이스 저장 검사 실패 (\(line))")
    }

    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    try checkWorkspaceFileTransfer(directory)
    try checkWorkspaceTransferStores(directory)
    try checkExplorerDocumentTransfer(directory)
    try checkDraftFolderTransfers(directory)
    let url = directory.appendingPathComponent("기록.r6workspace", isDirectory: true)
    let original = directory.appendingPathComponent("견적서.pdf")
    let bytes = Data(repeating: 65, count: (1 << 20) + 3)
    try bytes.write(to: original)
    reject { _ = try WorkspaceStore(url: directory, create: true) }
    try check(try Data(contentsOf: original) == bytes)
    reject { _ = try WorkspaceStore(url: url, create: false) }
    try check(!files.fileExists(atPath: url.path))

    let store = try WorkspaceStore(url: url, create: true)
    try check(store.name == "기록" && store.entries().isEmpty)
    let folder = try store.create(.folder, name: "회의", parent: nil)
    let child = try store.create(.folder, name: "회의", parent: folder.id)
    let target = try store.create(.document, name: "후속", parent: nil)
    reject { _ = try store.create(.document, name: "회의", parent: nil) }
    reject { _ = try store.create(.document, name: "자료", parent: target.id) }
    reject { try store.update(folder.id, name: "이동", parent: child.id) }
    reject { _ = try store.create(.document, name: "잘못된/경로", parent: nil) }
    for title in ["정리/\u{301}검토", "분류\\\u{20dd}메모"] {
        reject { _ = try store.create(.folder, name: title, parent: nil) }
        reject { try store.update(target.id, name: title, parent: nil) }
    }
    try check(try store.load(target.id).rows.count == 1)

    let asset = try store.importAsset(original)
    let alias = directory.appendingPathComponent("다른 이름.pdf")
    try files.copyItem(at: original, to: alias)
    try check(try store.importAsset(alias) == asset)
    try check(try files.contentsOfDirectory(atPath: url.appendingPathComponent("assets").path).count == 1)
    let file = try store.create(.file, name: "견적서.pdf", parent: folder.id, assetID: asset)
    let pinned = WorkspacePart(type: .file, assetID: asset, name: "당시 견적.pdf")
    let link = WorkspacePart(type: .link, fileID: file.id, name: "최신 견적")
    let first = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "지난번 "), pinned, link])
    let second = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "가")])
    let third = WorkspaceRow(depth: 0, content: [.init(type: .image, assetID: asset, name: "그림", width: 100)])
    let initial = [first, second, third]
    let doc = try store.create(.document, name: "회의록", parent: folder.id, rows: initial)
    try store.update(doc.id, name: "회의록 개정", parent: nil)
    try store.update(file.id, name: "변경.pdf", parent: nil)
    try Data("새 견적".utf8).write(to: original)
    let replacement = try store.importAsset(original)
    try store.replaceFile(file.id, assetID: replacement)
    reject { try store.replaceFile(doc.id, assetID: asset) }
    reject { _ = try WorkspaceStore(url: url, create: true) }
    let other = try WorkspaceStore(url: url, create: false)
    try check(other.id == store.id && other.entries().first { $0.id == file.id }?.assetID == replacement)
    try check(try Data(contentsOf: other.assetURL(asset)) == bytes)
    let firstLoad = try other.load(doc.id)
    try check(firstLoad.rows == initial && firstLoad.revision == doc.revision)
    try check(try store.save(doc.id, revision: doc.revision, rows: initial) == doc.revision)

    var revision = doc.revision
    var edited = initial
    edited[1].content[0].text = "가"
    revision = try store.save(doc.id, revision: revision, rows: edited)
    try check(revision == doc.revision + 1)
    try check(try other.load(doc.id).rows[1].content[0].text?.utf8.elementsEqual("가".utf8) == true)
    do {
        _ = try other.save(doc.id, revision: doc.revision, rows: initial)
        preconditionFailure("충돌 감지 실패")
    } catch WorkspaceStoreError.conflict {}
    edited[2].content[0].width = 120
    revision = try store.save(doc.id, revision: revision, rows: edited)
    try check(revision == doc.revision + 2)
    let missing = WorkspacePart(type: .file, assetID: UUID().uuidString)
    let style = WorkspacePart(type: .style, style: .quote)
    let text = WorkspacePart(type: .text, text: "제목")
    let code = WorkspacePart(type: .style, style: .code)
    let lines = WorkspacePart(type: .text, text: "가\n나")
    let invalidParts: [[WorkspacePart]] = [
        [.init(type: .style, style: .heading1, language: "swift")],
        [code, .init(type: .text, language: "swift", text: "let x = 1")],
        [.init(type: .style, style: .code, language: "_js")],
        [.init(type: .style, style: .code, language: "")],
        [.init(type: .style, style: .code, language: "Swift")],
        [.init(type: .style, style: .code, language: String(repeating: "a", count: 33))],
        [lines], [style, lines], [code, .init(type: .text, text: "\r")],
        [code, .init(type: .text, text: "\u{2028}")], [code, .init(type: .text, text: "\u{2029}")],
        [style, style], [text, style], [.init(type: .style)], [.init(type: .style, style: .normal)],
        [.init(type: .style, style: .numbered, text: "숨김")], [.init(type: .text, style: .quote, text: "")]
    ]
    for parts in invalidParts {
        let invalid = WorkspaceRow(depth: 0, content: parts)
        reject { _ = try store.save(doc.id, revision: revision, rows: [invalid]) }
    }
    for invalid in [[], [second], [first, first], [WorkspaceRow(depth: 0, content: [missing])],
                    [WorkspaceRow(depth: 0, content: [.init(type: .link, fileID: folder.id)])],
                    [WorkspaceRow(depth: 0, content: [.init(type: .link, fileID: UUID().uuidString)])]] {
        reject { _ = try store.save(doc.id, revision: revision, rows: invalid) }
    }
    let targetBefore = try store.load(target.id)
    reject { _ = try store.save(doc.id, revision: revision, rows: targetBefore.rows) }
    try check(try store.saveContent(doc.id, revision: revision, rows: [edited[1]]) == revision)
    var changed = edited[1]
    changed.content.append(link)
    for invalid in [[], [changed, changed], [changed, targetBefore.rows[0]], [changed, WorkspaceStore.blankRow()]] {
        reject { _ = try store.saveContent(doc.id, revision: revision, rows: invalid) }
    }
    try check(try other.load(doc.id).rows == edited)
    revision = try store.saveContent(doc.id, revision: revision, rows: [changed])
    try check(try other.load(doc.id).rows == [first, changed, edited[2]])
    revision = try store.saveContent(doc.id, revision: revision, rows: [edited[1]])
    func transfer(_ toRevision: Int64, copy: Bool) throws {
        try store.transfer(row: first.id, from: doc.id, revision: revision,
                           to: target.id, targetRevision: toRevision, copy: copy)
    }
    reject { try transfer(target.revision + 1, copy: false) }
    reject {
        try store.transfer(row: first.id, from: doc.id, revision: revision,
                           to: target.id, targetRevision: target.revision, copy: false) { combined in
            precondition(combined.count == 3)
            throw WorkspaceIssue("대상 문서의 편집 한도 초과")
        }
    }
    // Fail *after* the source rows were removed. Neither document may change.
    try store.db.execute("""
        CREATE TEMP TRIGGER reject_transfer BEFORE INSERT ON rows
        BEGIN SELECT RAISE(ABORT, '중단'); END;
        """)
    reject { try transfer(target.revision, copy: false) }
    try store.db.execute("DROP TRIGGER reject_transfer")
    try check(try other.load(doc.id).rows == edited && other.load(doc.id).revision == revision)
    try check(try other.load(target.id).rows == targetBefore.rows)
    try transfer(target.revision, copy: true)
    let copied = try other.load(target.id)
    try check(copied.rows.count == 3 && copied.rows[1].id != first.id && copied.rows[2].id != second.id)
    try check(copied.rows[1].content == first.content && copied.rows[2].depth == 1)
    try transfer(copied.revision, copy: false)
    try check(try other.load(doc.id).rows == [edited[2]])
    let moved = try other.load(target.id)
    try check(Array(moved.rows.suffix(2)) == Array(edited.prefix(2)))
    try check(try store.db.one("SELECT count(*) FROM row_assets") { try $0.number(0) } == 3)
    try checkSiblingPositions(store)
    try checkTabDocumentCreation(store, asset: asset)
    try checkDraftPageCreation(directory)

    let assetLocation = try store.assetURL(asset)
    try files.removeItem(at: assetLocation)
    try files.createSymbolicLink(at: assetLocation, withDestinationURL: alias)
    reject { _ = try store.assetURL(asset) }
    try store.db.run("UPDATE assets SET path='../바깥' WHERE id=?", [replacement])
    reject { _ = try store.assetURL(replacement) }
    try store.db.run("UPDATE rows SET parent_id=id WHERE id=?", [first.id])
    reject { _ = try other.load(target.id) }
    print("워크스페이스 재열기, 계층, 원본·링크, 판 충돌과 가지 이동 원자성 통과")
}

@MainActor
private func checkSiblingPositions(_ store: WorkspaceStore) throws {
    let original = [WorkspaceStore.blankRow()] + ["첫째", "둘째", "셋째"].map {
        WorkspaceRow(depth: 1, content: [.init(type: .text, text: $0)])
    }
    let document = try store.create(.document, name: "순서", parent: nil, rows: original)
    var inserted = original
    inserted.insert(WorkspaceRow(depth: 1, content: [.init(type: .text, text: "추가")]), at: 1)
    // Even the general save path must leave every unaffected sibling untouched.
    try store.db.execute("""
        CREATE TEMP TRIGGER reject_rewrite BEFORE UPDATE ON rows
        BEGIN SELECT RAISE(ABORT, '불필요한 형제 변경'); END;
        """)
    let revision = try store.save(document.id, revision: document.revision, rows: inserted)
    let shifted = try store.load(document.id)
    precondition(shifted.rows == inserted && shifted.revision == revision)
    _ = try store.save(document.id, revision: revision, rows: original)
    let removed = try store.load(document.id)
    precondition(removed.rows == original)
    try store.db.execute("DROP TRIGGER reject_rewrite")
}
