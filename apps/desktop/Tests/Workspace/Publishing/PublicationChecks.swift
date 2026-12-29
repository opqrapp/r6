import Foundation

/// Use the actual desktop codecs and an isolated Go server. No window or
/// workspace session is supplied to the web reader.
@MainActor
func checkPublicationRoundTrip() async throws {
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    let store = try fixture.store("게시")
    _ = try SyncServerFixture.seed(directory: fixture.directory.appending(component: "server"),
                                   token: fixture.token, workspace: store.id)
    try fixture.start()
    let endpoint = try fixture.endpoint(store.id)
    let doc = try store.create(.document, name: "봄 워크숍", parent: nil, rows: [
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "준비")]),
        WorkspaceRow(depth: 1, content: [.init(type: .style, style: .checked), .init(type: .text, text: "10시")])
    ])
    try store.enableSync(server: endpoint.binding.server, workspace: store.id, publish: true)
    let sender = WorkspaceSync(store: store, endpoint: endpoint)
    try await sender.synchronize()
    let path = "publications/" + doc.id
    let first = try await endpoint.publication(path, preview: true)
    guard !first.active, first.url == nil, let original = first.current,
          original.revision == (try store.syncVersion(doc.id)),
          original.rows.map(\.depth) == [0, 1],
          original.rows[1].content.first?.style == .checked else { throw SyncFailure.invalid }
    let create = PublicationRequest(action: "create", version: first.version,
                                    source: original.source, duration: 3600)
    let edition = try await endpoint.publication(path, mutation: create)
    guard edition.active, !edition.locked, let url = edition.url,
          url.absoluteString == endpoint.binding.server + edition.path else { throw SyncFailure.invalid }
    var rows = try store.load(doc.id).rows
    rows[1].content = [.init(type: .text, text: "11시")]
    _ = try store.save(doc.id, revision: doc.revision, rows: rows)
    try await sender.synchronize()
    let review = try await endpoint.publication(path, preview: true)
    guard let latest = review.current, latest.source != original.source, review.posted == original else {
        throw SyncFailure.invalid
    }
    let reader = URLSession(configuration: .ephemeral)
    defer { reader.invalidateAndCancel() }
    func read(_ expected: String, status: Int = 200) async throws {
        let (data, response) = try await reader.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == status,
              String(decoding: data, as: UTF8.self).contains(expected) else { throw SyncFailure.invalid }
    }
    try await read("10시")
    let update = PublicationRequest(action: "update", version: edition.version, source: latest.source)
    let revised = try await endpoint.publication(path, mutation: update)
    guard revised.url == url, revised.expiresAt == edition.expiresAt else { throw SyncFailure.invalid }
    try await read("11시")
    do {
        _ = try await endpoint.publication(path, mutation: update)
        throw SyncFailure.invalid
    } catch PublicationFailure.conflict {}
    let secure = PublicationRequest(action: "settings", version: revised.version, password: "암호", expiresAt: 0)
    let locked = try await endpoint.publication(path, mutation: secure)
    guard locked.locked, locked.url == url, locked.expiresAt == 0 else { throw SyncFailure.invalid }
    try await read("게시 암호")
    let stopped = try await endpoint.publication(path, mutation: .init(action: "stop", version: locked.version))
    guard !stopped.active, stopped.url == nil else { throw SyncFailure.invalid }
    try await read("열 수 없습니다", status: 404)

    try store.prepareDraftFolder()
    let tab = try store.createDraft(name: "혼자 쓰는 문서", parent: nil)
    let personal = try store.privateTabStore()
    let bytes = Data("개인 문서의 원본 첨부".utf8)
    let file = fixture.directory.appending(component: "안내.txt")
    try bytes.write(to: file)
    let asset = try personal.importAsset(file)
    let row = WorkspaceRow(depth: 0, content: [.init(type: .file, assetID: asset, name: "안내.txt")])
    let local = try personal.save(tab.id, revision: tab.revision, rows: [row])
    let saved = try store.saveDraft(tab.id, revision: local)
    let archive = try await PrivateTabContent.encoded(url: personal.url, id: tab.id, revision: saved)
    let remote = try await endpoint.updatePrivateTab(tab.id, clientID: personal.privateTabClient(), base: 0,
                                                      action: .write, data: archive.data)
    let privatePath = "private-publications/" + tab.id
    let privateState = try await endpoint.publication(privatePath, preview: true)
    guard let source = privateState.current, source.revision == String(remote), source.title == tab.name,
          source.rows.first?.content.first?.assetID == PrivateTabContent.hash(bytes), source.files.count == 1,
          try store.entries().allSatisfy({ $0.id != tab.id }) else { throw SyncFailure.invalid }
    let deadline = Int64(Date().timeIntervalSince1970) + 86400
    let publish = PublicationRequest(action: "create", version: "", source: source.source, expiresAt: deadline)
    let privateCopy = try await endpoint.publication(privatePath, mutation: publish)
    guard let link = privateCopy.url, privateCopy.expiresAt == deadline else { throw SyncFailure.invalid }
    let download = link.appending(path: "assets/" + source.source + "/0/0")
    let (data, reply) = try await reader.data(from: download)
    guard (reply as? HTTPURLResponse)?.statusCode == 200, data == bytes else { throw SyncFailure.invalid }
    let remove = PublicationRequest(action: "stop", version: privateCopy.version)
    _ = try await endpoint.publication(privatePath, mutation: remove)
    let (_, retired) = try await reader.data(from: download)
    guard (retired as? HTTPURLResponse)?.statusCode == 404 else { throw SyncFailure.invalid }
    print("웹 게시 미리보기, 고정본 갱신, 암호와 중단, 개인 문서 원본 첨부 및 기한 검사 통과")
}
