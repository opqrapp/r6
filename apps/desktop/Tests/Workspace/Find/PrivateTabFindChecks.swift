import Foundation

@MainActor
func checkPrivateTabFind() async throws {
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    let store = try fixture.store("개인 탭 검색")
    _ = try SyncServerFixture.seed(directory: fixture.directory.appending(component: "server"),
                                   token: fixture.token, workspace: store.id)
    try fixture.start()
    let endpoint = try fixture.endpoint(store.id)
    let initial = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "기존 일정")])
    _ = try store.create(.document, name: "일정", parent: nil, rows: [initial])
    try store.enableSync(server: endpoint.binding.server, workspace: store.id, publish: true)
    try await WorkspaceSync(store: store, endpoint: endpoint).synchronize()
    let space = PaneWorkspace(store: store)
    let transfer = try PrivateTabTransfer(space: space, endpoint: endpoint) { true }
    let tab = try store.newPrivateTab()
    let title = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "여름 여행")])
    let detail = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "숙소 예약")])
    let revision = try transfer.store.save(tab.id, revision: tab.revision, rows: [title, detail])
    let first = try transfer.store.privateTabHeading(tab.id)
    precondition(first == title)

    let source = FindSource(id: store.id, title: store.name, documentID: nil,
                            copy: .init(url: store.url, localID: store.id, binding: endpoint.binding),
                            endpoint: endpoint)
    let local = try await source.local(editing: nil)
    let items = local.merging(nil)
    let target = FindDocumentID(workspaceID: store.id, documentID: tab.id)
    let scoped = FindSearch(scope: .current(target)).items(in: items)
    precondition(items.count == 3 && scoped.count == 2 && scoped.allSatisfy(\.isPrivateTab))
    let hits = FindMatcher.search(items, query: "숙소", options: .init(), limit: 10).hits
    precondition(hits.count == 1 && hits[0].item.displayPath == tab.name + " › 여름 여행")
    precondition(hits[0].item.id.document == target && hits[0].item.id.target == .row(id: detail.id, offset: 0))

    // Live edits win even before the first autosave and without a private server version.
    let content = WorkspaceContent()
    let outline = try content.load([title, WorkspaceRow(depth: 1, content: [.init(type: .text, text: "변경")])])
    let live = FindSource.Editing(content: content.export, rows: outline.rows, isPrivateTab: true)
    let edited = try await source.local(editing: [tab.id: live])
    precondition(edited.merging(nil).map(\.text) == ["기존 일정", "여름 여행", "변경"])

    try await transfer.reconcile(tab.id, head: nil)
    let shared = try await source.remote(ifChangedSince: nil)
    precondition(shared?.items.map(\.text) == ["기존 일정"])
    let unopened = try await source.remotePrivateTabs(known: [:])
    precondition(unopened[tab.id]?.items.map(\.text) == ["여름 여행", "숙소 예약"])
    let pending = try await source.remotePrivateTabs(known: [tab.id: .closing])
    precondition(pending[tab.id]?.items.isEmpty == true)

    // A delayed private response cannot duplicate a promoted hit.
    try await transfer.promote(tab.id) {
        _ = try store.promotePrivateTab(tab.id, revision: revision, name: "여름 여행", tracking: [])
    }
    var published = try await source.local(editing: nil)
    published.privateTabs = unopened
    let promoted = published.merging(nil).filter { $0.id.documentID == tab.id }
    precondition(promoted.count == 2 && !promoted.contains(where: \.isPrivateTab))
    let refreshed = try await source.remotePrivateTabs(known: unopened)
    precondition(refreshed.isEmpty)

    let other = try store.newPrivateTab()
    _ = try transfer.store.save(other.id, revision: other.revision,
                                rows: [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "닫을 글")])])
    try await transfer.reconcile(other.id, head: nil)
    let beforeClose = try await source.remotePrivateTabs(known: [:])
    precondition(beforeClose[other.id]?.items.first?.text == "닫을 글")
    try await transfer.close(other.id, force: true)
    let closed = try await source.local(editing: nil)
    let afterClose = try await source.remotePrivateTabs(known: beforeClose)
    precondition(closed.privateTabs.isEmpty && afterClose.isEmpty)
    print("개인 탭 본문과 현재 문서 검색, 미전송 편집, 미열람 공간, 승격과 종료 후 결과 정리 통과")
}
