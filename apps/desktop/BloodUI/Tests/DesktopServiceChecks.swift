#if R6_BLOOD_TESTS
import Foundation

// Invoked by the non-UI test host after blood_thread_enter, without credentials or a server.
@MainActor
@_cdecl("test_desktop_service")
func testDesktopService() -> UInt64 {
    checkSyntaxBridge()
    guard desktopTestFixture() == 1 else { return 0 }
    defer { DesktopService.shared.stop() }
    do {
        try ServiceChecks().checkLoginAndPortrait()
        try checkShortcutService()
        try checkPublicationPaging()
        try checkDesktopFind()
        try ServiceChecks().exercise()
        try ServiceChecks().clipboard()
        try ServiceChecks().checkWorkspaceDrags()
        try ServiceChecks().checkPaneLocations()
        try ServiceChecks().checkDesktopAutosave()
        return 1
    } catch {
        FileHandle.standardError.write(Data(("워크스페이스 검사 실패 · " + error.localizedDescription + "\n").utf8))
        return 0
    }
}

@MainActor
struct ServiceChecks {
    let service = DesktopService.shared

    struct Entry: Decodable {
        let id: UInt64
        let parent: UInt64
        let name: String
        let excerpt: String?
    }

    struct Catalog: Decodable {
        let entries: [Entry]
        let selected: UInt64
    }

    func check(_ success: Bool, line: Int = #line) throws {
        if !success { throw WorkspaceIssue("DesktopServiceChecks.swift \(line)행") }
    }

    @discardableResult
    func call(_ op: UInt64, _ id: UInt64 = 0, parent: UInt64 = 0,
              text: String = "", success: Bool = true) throws -> Data {
        var input = text
        let accepted = input.withUTF8 { desktopService(op, id, parent, $0.baseAddress, $0.count) }
        let count = desktopResult(nil, 0)
        guard let size = Int(exactly: count), size <= SyncOperation.maxBytes else { throw SyncFailure.size }
        var data = Data(count: size)
        let written = data.withUnsafeMutableBytes { desktopResult($0.bindMemory(to: UInt8.self).baseAddress, size) }
        try check(written == count)
        if (accepted == 1) != success {
            throw WorkspaceIssue("명령 \(op) · " + String(decoding: data, as: UTF8.self))
        }
        return data
    }

    func list(_ data: Data) throws -> Catalog {
        try JSONDecoder().decode(Catalog.self, from: data)
    }

    func find(_ name: String, in data: Data) throws -> Entry {
        guard let item = try list(data).entries.first(where: { $0.name == name }) else {
            throw WorkspaceStoreError.invalidEntry
        }
        return item
    }

    func exercise() throws {
        guard let store = service.fixture else { throw WorkspaceStoreError.corrupt }
        try checkPersonalDocuments(store)
        try checkWelcomeSelection(store)
        let initial = try list(call(1))
        try check(initial.entries.count == 1 && initial.selected != 0)
        let folder = try find("폴더", in: call(5, text: "폴더")).id
        try call(5, parent: folder, text: "하위 컬렉션", success: false)
        try call(4, text: "최상위 문서", success: false)
        try call(4, success: false)
        let doc = try find("문서", in: call(4, parent: folder, text: "문서")).id
        try call(4, parent: folder, text: "문서", success: false)
        try call(7, folder, parent: folder, success: false)
        try call(2, .max, success: false)
        try call(2, doc)
        let uuid = try service.entry(doc).id
        let original = try store.load(uuid).rows.first?.id
        let content = #"{"version":2,"rows":[{"id":1,"parent":0,"style":0,"text":"한글 👩🏻‍💻"},{"id":2,"parent":1,"style":0,"text":"하위 항목"}]}"#
        try call(3, doc, text: content)
        try check(find("문서", in: call(1)).excerpt == "한글 👩🏻‍💻")
        var entry = try service.entry(doc)
        entry.name = "한글 👩🏻‍💻"
        try check(service.documents[uuid]?.excerpt(for: entry) == "하위 항목")
        entry.revision = .max
        try check(service.documents[uuid]?.excerpt(for: entry) == nil)
        let snapshot = try store.load(uuid)
        try check(snapshot.rows.first?.id == original && snapshot.rows.last?.depth == 1)
        try check(call(2, doc) == Data(content.utf8))
        try check(list(call(11, text: "하위")).entries.count == 1)
        try mixedPins(doc)
        try call(3, doc, text: "{", success: false)
        try call(6, doc, text: "새 이름")
        let moved = try find("새 이름", in: call(7, doc))
        try check(moved.id == doc && moved.parent == 0)
        try call(8, doc, success: false)
        try call(30, doc, parent: 1, text: #"{"start":0,"len":0,"value":"최상위 페이지"}"#, success: false)
        let copied = try find("새 이름 사본", in: call(8, doc, parent: folder)).id
        let rows = try store.load(service.entry(copied).id).rows
        try check(rows.count == 2 && rows.first?.id != original)
        try call(12, text: content, success: false)
        let imported = try list(call(12, parent: folder, text: content)).selected
        try check(!call(2, imported).isEmpty)
        try comments(doc)
        try conflict(doc, uuid: uuid, snapshot: snapshot, store: store)
        try privateDocument(store, content: content)
        try attachment(store)
        try links(store: store, destination: copied, folder: folder)
        try checkPictures(in: store)
        try fileActions(store)
        try searchExample(store)
        try transfers(store)
        try checkWorkspaceAdmin(store)
        try backgroundTabs(store)
        try organizationForms(doc)
        try publicationOptions(doc)
        let session = try JSONEncoder().encode([copied])
        try call(19, text: String(decoding: session, as: UTF8.self))
        let keep = try service.entry(copied)
        try check(Set(service.documents.keys) == [keep.id])
    }

    private func publicationOptions(_ document: UInt64) throws {
        let item = try service.entry(document)
        var draft = PublicationDraft(item: item, version: "", source: "검사", key: 5)
        let create = DesktopRequest(panel: 9, command: 159, target: 5, text: item.name)
        try draft.setPeriod("일주일")
        let request = try draft.mutation(create)
        try check(request.duration == 604800 && request.source == "검사" && request.action == "create")
        let invalid = (try? draft.setPeriod("2000-01-01 00:00")) == nil
        try check(invalid)
        let stale = DesktopRequest(panel: 9, command: 159, target: 6, text: item.name)
        try check((try? draft.mutation(stale)) == nil)
        draft = PublicationDraft(item: item, version: "기존", source: "검사", key: 5)
        draft.password = .remove
        try draft.setPeriod("무기한")
        let settings = try draft.mutation(DesktopRequest(panel: 9, command: 247, target: 5, text: item.name))
        try check(settings.action == "settings" && settings.expiresAt == 0 && settings.password == "")
        draft.password = .change
        let secure = DesktopRequest(panel: 9, command: 240, target: 5, text: "임시 검사")
        try check((try? draft.mutation(secure)) == nil)
        draft.awaitingPassword = true
        try check(draft.mutation(secure).password == secure.text)
    }

    private func organizationForms(_ document: UInt64) throws {
        let group = AccountOrganization(id: UUID().uuidString, name: "조직", role: "admin")
        var draft = AgentDraft(nil)
        let panel = OrganizationPanel(document: document)
        let initial = panel.only(.agent(group, draft), id: service.issueID())
        try check(!draft.rows(group, target: initial).contains { $0.op == 219 })
        try draft.edit(211, value: "교정 도우미")
        try draft.edit(213, value: "model")
        let invalid = (try? draft.edit(212, value: "https://example.org/?private=value")) == nil
        try check(invalid && draft.baseURL.isEmpty)
        try draft.edit(212, value: "https://example.org/v1/")
        try draft.edit(214, value: "한글 맞춤법 확인")
        let next = panel.only(.agent(group, draft), id: service.issueID())
        try check(next != initial && panel.actions[initial] == nil)
        let rows = draft.rows(group, target: next)
        try check(rows.contains { $0.op == 219 && $0.a == next && $0.detail == "https://example.org/v1" })
        try check(!rows.contains { $0.op == 215 || $0.op == 216 || $0.op == 217 })
        _ = panel.finished("완료", name: draft.name)
        try check(panel.actions.isEmpty)
    }

    private func conflict(_ id: UInt64, uuid: String, snapshot: WorkspaceSnapshot, store: WorkspaceStore) throws {
        var rows = snapshot.rows
        rows[0].content = [.init(type: .text, text: "외부 변경", marks: InlineStyle.bold)]
        _ = try store.save(uuid, revision: snapshot.revision, rows: rows)
        try call(3, id, text: "{}", success: false)
        try call(2, id, success: false)
        struct State: Decodable { let stale: [UInt64] }
        let status = try JSONDecoder().decode(State.self, from: call(13))
        try check(status.stale == [id])
        let refreshed = try call(17, id)
        let tree = try Outline(data: refreshed)
        try check(tree.rows[0].text == "외부 변경" && tree.rows[0].runs.first?.style.marks == InlineStyle.bold)
        try call(3, id, text: String(decoding: refreshed, as: UTF8.self))
        try check(store.load(uuid).rows == rows)
    }

    private func privateDocument(_ store: WorkspaceStore, content: String) throws {
        try store.prepareDraftFolder()
        guard let folder = try store.privateTabStore().draftFolder() else { throw WorkspaceStoreError.corrupt }
        let legacy = try store.createDraft(name: "나만의 글", parent: folder.id)
        try store.keepLegacyPersonalDocuments()
        let catalog = try call(1)
        let id = try find("나만의 글", in: catalog).id
        try check(!list(catalog).entries.contains { $0.name == "초안" })
        let saved = try service.entry(id)
        try check(saved.visibility == .personal && saved.id == legacy.id && saved.parent == nil)
        try check(store.privateTabStore().savedDocumentIDs().contains(legacy.id))
        try store.keepLegacyPersonalDocuments()
        try check(service.entry(id) == saved)
        try call(2, id)
        try call(3, id, text: content)
        try checkDraftSync(store, id)
        try comments(id)
        try checkQuotedComments(id)
        try call(6, id, text: "나만 보기")
        let privateItems = try store.privateTabStore().entries()
        let ordinary = try store.entries()
        try check(privateItems.contains { $0.name == "나만 보기" } && !ordinary.contains { $0.name == "나만 보기" })
    }

    private func attachment(_ store: WorkspaceStore) throws {
        let input = store.url.deletingLastPathComponent().appending(component: "첨부.txt")
        let bytes = Data("첨부".utf8)
        try bytes.write(to: input)
        try call(9, text: input.path, success: false)
        let file = try legacyFile(input, in: store, parent: nil)
        let preview = URL(fileURLWithPath: String(decoding: try call(10, file.id), as: UTF8.self))
        try check(Data(contentsOf: preview) == bytes)
    }

    private func links(store: WorkspaceStore, destination: UInt64, folder: UInt64) throws {
        struct Insertion: Encodable {
            let start, len: Int
            let value: String
        }
        struct Result: Decodable {
            let body, catalog: String
            let selected: UInt64
        }
        struct Token: Decodable {
            let name: String
            let scalar, kind, target: UInt64
        }
        let source = try find("링크", in: call(4, parent: folder, text: "링크")).id
        let body = #"{"version":1,"rows":[{"id":1,"parent":0,"text":"한글 /page"},{"id":2,"parent":1,"text":"하위"}]}"#
        try call(2, source)
        try call(3, source, text: body)
        let make = Insertion(start: 3, len: 5, value: "연결한 페이지")
        let pageRequest = String(decoding: try JSONEncoder().encode(make), as: UTF8.self)
        let page = try JSONDecoder().decode(Result.self, from: call(30, source, parent: 1, text: pageRequest))
        try check(!page.body.contains("/page"))
        try check(find("연결한 페이지", in: Data(page.catalog.utf8)).id == page.selected)
        try call(30, source, parent: 1, text: pageRequest, success: false)
        let path = store.url.deletingLastPathComponent().appending(component: "첨부.txt")
        let attach = Insertion(start: 0, len: 0, value: path.path)
        let request = String(decoding: try JSONEncoder().encode(attach), as: UTF8.self)
        try call(32, source, parent: 2, text: request)
        let tokens = try JSONDecoder().decode([Token].self, from: call(31, source))
        try check(tokens.contains { $0.kind == 1 && $0.target == page.selected })
        guard let file = tokens.first(where: { $0.kind == 3 }) else { throw WorkspaceStoreError.missingAsset }
        let copy = try call(35, source, parent: file.scalar)
        try check(Data(contentsOf: URL(fileURLWithPath: String(decoding: copy, as: UTF8.self))) == Data("첨부".utf8))
        try call(34, source, parent: destination, text: "1")
        try call(17, destination)
        let targetID = try service.entry(destination).id
        try check(store.load(targetID).rows.count == 4)
        try call(33, source, parent: destination, text: "1")
        try call(17, destination)
        try check(store.load(targetID).rows.count == 6)
        try check(Outline(data: call(17, source)).rows[0].text.isEmpty)
    }

    private func comments(_ document: UInt64) throws {
        func rows(_ command: UInt64, _ target: UInt64, _ text: String = "") throws -> [DesktopRow] {
            try service.discussion(panel: 7, document: document, command: command, target: target, text: text)
        }
        guard let add = try rows(0, 2).first(where: { $0.op == 150 }),
              let reply = try rows(150, add.a, "의견").first(where: { $0.op == 151 }) else {
            throw WorkspaceStoreError.invalidEntry
        }
        _ = try rows(151, reply.a, "답글")
        let resolved = try rows(171, reply.a)
        try check(resolved.contains { $0.op == 172 })
        let reopened = try rows(172, reply.a)
        try check(reopened.contains { $0.op == 151 })
    }
}
#endif

#if R6_BLOOD_TESTS
@MainActor
@_cdecl("test_open_outline")
func testOpenOutline(_ id: UInt64, bytes: UnsafePointer<UInt8>, length: Int) -> Bool {
    guard let store = DesktopService.shared.fixture else { return false }
    do {
        let file = store.url.deletingLastPathComponent().appending(component: "test.r6")
        try Data(bytes: bytes, count: length).write(to: file, options: .withoutOverwriting)
        Standalone.openFiles[id] = try Standalone(file)
        return true
    } catch { return false }
}
#endif
