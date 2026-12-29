import Foundation

@MainActor
func checkWorkspaceTransferStores(_ directory: URL) throws {
    func check(_ condition: @autoclosure () throws -> Bool, line: UInt = #line) throws {
        let valid = try condition()
        precondition(valid, "워크스페이스 간 전송 검사 실패 (\(line))")
    }
    func reject(_ operation: () throws -> Void, line: UInt = #line) {
        do {
            try operation()
            preconditionFailure("전송 거절 누락 (\(line))")
        } catch {}
    }
    let source = try WorkspaceStore(url: directory.appending(component: "원본.r6workspace"), create: true)
    let target = try WorkspaceStore(url: directory.appending(component: "대상.r6workspace"), create: true)
    let user = UUID().uuidString
    for store in [source, target] {
        let account = WorkspaceAccount(userID: user, organizationID: UUID().uuidString, localOnly: true)
        try store.enableSync(server: AppChannel.dev.server, workspace: UUID().uuidString, publish: true, account: account)
    }
    let folder = try source.create(.folder, name: "출시", parent: nil)
    let subfolder = try source.create(.folder, name: "자료", parent: folder.id)
    let page = try source.create(.document, name: "가격표", parent: nil)
    let path = directory.appending(component: "전송.pdf")
    try Data("당시".utf8).write(to: path)
    let prior = try source.importAsset(path)
    try Data("최신".utf8).write(to: path)
    let latest = try source.importAsset(path)
    let file = try source.create(.file, name: "견적.pdf", parent: subfolder.id, assetID: latest)
    let original = WorkspaceRow(depth: 0, content: [
        .init(type: .file, assetID: prior, name: "당시.pdf"),
        .init(type: .link, fileID: file.id, name: "견적.pdf"),
        .init(type: .link, fileID: page.id, name: "새 페이지")
    ])
    let doc = try source.create(.document, name: "출시안", parent: folder.id, rows: [original])
    try checkTransferReview(doc, page: page, file: file)
    let selected = try source.transferSelection([folder])
    try check(selected.count == 4 && source.transferLinks(selected) == [doc.id: [page]])
    reject { _ = try source.transferEntries([folder], to: target, parent: nil, move: true) }
    reject { _ = try source.transferEntries([file], to: target, parent: nil, move: true) }
    target.db.beforeCommit = { throw WorkspaceStoreError.conflict }
    reject { _ = try source.transferEntries(selected, to: target, parent: nil, move: true) }
    target.db.beforeCommit = nil
    try check(target.entries().isEmpty && source.entries().count == 5)
    try check(FileManager.default.contentsOfDirectory(atPath: target.url.appending(component: "assets").path).isEmpty)
    let ids = try source.transferEntries(selected, to: target, parent: nil, move: false)
    guard let copied = ids[doc.id], let current = ids[file.id],
          let newAsset = try target.entries().first(where: { $0.id == current })?.assetID else {
        throw WorkspaceStoreError.invalidEntry
    }
    let row = try target.load(copied).rows[0]
    guard let oldAsset = row.content.first?.assetID else { throw WorkspaceStoreError.missingAsset }
    try check(copied != doc.id && current != file.id && row.id != original.id && ids.count == selected.count)
    try check(row.content[1].fileID == current && row.content[2] == WorkspacePart(type: .text, text: page.name))
    try check(Data(contentsOf: target.assetURL(newAsset)) == Data("최신".utf8))
    try check(Data(contentsOf: target.assetURL(oldAsset)) == Data("당시".utf8))
    try check(source.entries().count == 5)
    reject { _ = try source.transferEntries(selected, to: target, parent: nil, move: true) }

    try source.prepareDraftFolder()
    let personal = try source.privateTabStore()
    guard let draftFolder = try personal.draftFolder() else { throw WorkspaceStoreError.invalidEntry }
    let asset = try personal.privateAttachment(prior, from: source)
    let personalRow = WorkspaceRow(depth: 0, content: [.init(type: .file, assetID: asset, name: "사본")])
    let saved = try source.createDraft(name: "개인 자료", parent: draftFolder.id, rows: [personalRow], saved: true)
    let draft = try source.createDraft(name: "비공개", parent: draftFolder.id)
    reject { _ = try source.transferSelection([draft]) }
    let all = selected + [saved]
    target.db.beforeCommit = { throw WorkspaceStoreError.conflict }
    reject { _ = try source.transferEntries(all, to: target, parent: nil, names: [folder.id: "출시 2"], move: true) }
    target.db.beforeCommit = nil
    try check(source.entries().count == 5 && personal.privateRevision(saved.id) == saved.revision)
    try check(target.entries().count == 4)
    let moved = try source.transferEntries(all, to: target, parent: nil, names: [folder.id: "출시 2"], move: true)
    try check(source.entries() == [page] && personal.privateRevision(saved.id) == nil)
    try check(personal.privateRevision(draft.id) == draft.revision)
    guard let promoted = moved[saved.id] else { throw WorkspaceStoreError.invalidEntry }
    try check(target.load(promoted).rows[0].content[0].assetID == oldAsset)
    try check(target.entries().count == 9 && target.pendingSync() == nil)
    let stale = try source.create(.document, name: "기준", parent: nil)
    _ = try source.save(stale.id, revision: stale.revision,
                        rows: [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "편집")])])
    reject { _ = try source.transferEntries([stale], to: target, parent: nil, move: true) }
    try check(source.load(stale.id).rows[0].content[0].text == "편집")
    try checkReceivedTransfer(directory)
}

@MainActor
private func checkTransferReview(_ doc: WorkspaceEntry, page: WorkspaceEntry, file: WorkspaceEntry) throws {
    let roots = [doc, file]
    let names = TransferReview.localNames(roots, parent: nil, entries: [
        WorkspaceEntry(id: UUID().uuidString, parent: nil, name: file.name, kind: .file)
    ])
    precondition(names[file.id] == "견적 복사.pdf")
    for move in [true, false] {
        let detail = TransferReview.scope(from: "개인", to: "팀", personal: "개인", move: move)
        precondition(detail == (move ? "팀 전원이 편집할 수 있어요" : "팀 전원이 사본을 편집할 수 있어요"))
        let review = TransferReview(roots: roots, items: roots, links: [doc.id: [page]], added: [],
                                    title: "팀 › 자료", detail: detail, move: move, names: names)
        let lines = try review.lines(locked: false)
        guard lines.count == 3, lines[0].name == doc.name, lines[1].warning,
              lines[1].name == (move ? "" : "사본에서 ") + "‘가격표’ 페이지 링크가 끊겨요.",
              lines[1].button == (move ? "함께 이동" : "함께 복사"),
              case .include(page) = lines[1].action else { throw SyncFailure.invalid }
        let all = roots + [page]
        let included = TransferReview(roots: all, items: all, links: [:], added: [page.id],
                                      title: review.title, detail: detail, move: move, names: names)
        let updated = try included.lines(locked: false)
        guard updated.count == 3, !updated.contains(where: \.warning),
              case .exclude(page.id) = updated.last?.action,
              try included.lines(locked: true).allSatisfy({ $0.action == nil }) else { throw SyncFailure.invalid }
    }
    precondition(TransferReview.scope(from: "팀", to: "개인", personal: "개인", move: true) == "현재 나만 볼 수 있어요")
    precondition(TransferReview.scope(from: "팀", to: "팀", personal: "개인", move: true) == "공유 범위가 같아요")
    precondition(TransferReview.scope(from: "팀", to: "팀", personal: "개인", move: true, sourceShared: true)
                 == "팀 전원이 편집할 수 있어요")
}

@MainActor
private func checkReceivedTransfer(_ directory: URL) throws {
    let origin = try WorkspaceStore(url: directory.appending(component: "전송 수신.r6workspace"), create: true)
    let folder = try origin.create(.folder, name: "출시", parent: nil)
    let doc = try origin.create(.document, name: "제안", parent: folder.id)
    let workspace = UUID().uuidString
    try origin.enableSync(server: AppChannel.dev.server, workspace: workspace, publish: true)
    guard let payload = try origin.pendingSync() else { throw SyncFailure.invalid }
    let first = try SyncEvent(seq: 1, payload: payload, digest: SyncEvent.hash(payload))
    try origin.receiveSync(first, files: [:])
    func removal(_ items: [WorkspaceEntry]) throws -> SyncEvent {
        let changes = items.map {
            SyncChange(id: $0.id, base: first.operation.operation, kind: "removed", parent: nil,
                       name: $0.name, asset: nil, rows: [], removed: [])
        }
        let operation = SyncOperation(workspace: workspace, operation: UUID().uuidString,
                                      seed: false, changes: changes, assets: [])
        let payload = try operation.encoded()
        return try SyncEvent(seq: 2, payload: payload, digest: SyncEvent.hash(payload))
    }
    do {
        try origin.receiveSync(removal([folder]), files: [:])
        preconditionFailure("자식이 있는 폴더 제거 허용")
    } catch WorkspaceStoreError.conflict {}
    let second = try removal([folder, doc])
    try origin.receiveSync(second, files: [:])
    let complete = try origin.syncCursor() == 2 && origin.entries().isEmpty && origin.syncVersion(doc.id) == nil
    precondition(complete)
    let peer = try WorkspaceStore(url: directory.appending(component: "전송 충돌.r6workspace"), create: true)
    try peer.enableSync(server: AppChannel.dev.server, workspace: workspace, publish: false)
    try peer.receiveSync(first, files: [:])
    _ = try peer.save(doc.id, revision: doc.revision,
                      rows: [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "미전송")])])
    do {
        try peer.receiveSync(second, files: [:])
        preconditionFailure("미전송 문서 제거 허용")
    } catch WorkspaceStoreError.conflict {}
    let retained = try peer.syncCursor() == 1 && peer.pendingSync() != nil &&
        peer.load(doc.id).rows[0].content[0].text == "미전송"
    precondition(retained)

    let commenter = try WorkspaceStore(url: directory.appending(component: "댓글 대기.r6workspace"), create: true)
    let account = WorkspaceAccount(userID: UUID().uuidString, organizationID: UUID().uuidString, localOnly: false)
    try commenter.enableSync(server: AppChannel.dev.server, workspace: workspace, publish: false, account: account)
    try commenter.receiveSync(first, files: [:])
    let comments = try CommentStore(commenter)
    let commentID = UUID().uuidString
    let anchor = try CommentAnchor.blank(rowID: commenter.load(doc.id).rows[0].id)
    let comment = CommentOperation(id: commentID, threadID: commentID, documentID: doc.id,
                                   anchor: anchor, body: "전송하지 못한 의견")
    try comments.write(comment, author: CommentMember(userID: account.userID, email: "local@example.invalid"))
    do {
        try commenter.receiveSync(second, files: [:])
        preconditionFailure("미전송 댓글이 있는 문서 제거 허용")
    } catch WorkspaceStoreError.conflict {}
    let keptComment = try commenter.syncCursor() == 1 && comments.pending()?.id == commentID &&
        commenter.entries().contains(doc)
    precondition(keptComment)
}
