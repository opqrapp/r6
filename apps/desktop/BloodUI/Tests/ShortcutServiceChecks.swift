#if R6_BLOOD_TESTS
import Foundation

@MainActor
func checkShortcutService() throws {
    let domain = "r6.shortcut-fixture." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: domain) else { throw AccountError.invalid }
    defer { defaults.removePersistentDomain(forName: domain) }
    let setup = Data("""
    {"commands":[{"op":112,"a":0,"title":"워크스페이스 검색"},{"op":115,"a":0,"title":"새 문서"},
                 {"op":130,"a":0,"title":"키보드 단축키"},{"op":631,"a":0,"title":"열기…"},
                 {"op":599,"a":0,"title":"새 행"},{"op":101,"a":0,"title":"탭 닫기"},
                 {"op":233,"a":0,"title":"문서 링크 열기…"},{"op":662,"a":0,"title":"UI 컴포넌트 둘러보기"}],
     "defaults":[{"op":112,"a":0,"key":"k","mods":1,"second":"","second_mods":0,"condition":0},
                 {"op":115,"a":0,"key":"n","mods":1,"second":"","second_mods":0,"condition":0},
                 {"op":631,"a":0,"key":"o","mods":1,"second":"","second_mods":0,"condition":0},
                 {"op":599,"a":0,"key":"\\r","mods":1,"second":"","second_mods":0,"condition":0}],
     "legacy":[]}
    """.utf8)
    let original = try ShortcutRule.encode([ShortcutRule("search.open", CommandShortcut("u", .control))])
    defaults.set(original, forKey: "r6.commandBindings.v3")
    var service = DesktopShortcuts(defaults: defaults)

    func check(_ ok: Bool, line: Int = #line) throws {
        if !ok { throw WorkspaceIssue("ShortcutServiceChecks.swift \(line)행") }
    }
    func list(_ op: UInt64, text: String) throws -> [UInt64] {
        let data = try service.perform(op, id: service.revision, parent: 0, data: Data(text.utf8))
        return try JSONDecoder().decode([UInt64].self, from: data)
    }
    struct Matches: Decodable {
        struct Entry: Decodable { let index: UInt64, showsID: Bool }
        let query: String
        let rows: [Entry]
    }
    func matches(_ text: String, options: UInt64 = 2) throws -> Matches {
        let result = try service.perform(43, id: service.revision, parent: options, data: Data(text.utf8))
        return try JSONDecoder().decode(Matches.self, from: result)
    }
    struct Preview: Decodable {
        let error, link, query: String
    }
    func preview(_ index: UInt64, _ key: String, second: String = "", when: String = "") throws -> Preview {
        let body: [String: Any] = [
            "index": index, "command": 262, "expression": when,
            "stroke": ["key": key, "mods": 1, "second": second, "second_mods": 0] as [String: Any]
        ]
        let bytes = try JSONSerialization.data(withJSONObject: body)
        let result = try service.perform(43, id: service.revision, parent: 8, data: bytes)
        return try JSONDecoder().decode(Preview.self, from: result)
    }
    func edit(_ command: Int, index: UInt64, key: String = "k", second: String = "", expression: String = "") throws {
        let body: [String: Any] = [
            "index": index, "command": command, "expression": expression,
            "stroke": ["key": key, "mods": 1, "second": second, "second_mods": 0] as [String: Any]
        ]
        let data = try JSONSerialization.data(withJSONObject: body)
        _ = try service.perform(42, id: service.revision, parent: 0, data: data)
    }
    func resolve(_ language: String, key: String = "k") throws -> [UInt64] {
        try list(41, text: """
        {"stroke":{"key":"\(key)","mods":1,"second":"","second_mods":0},
         "field":0,"sidebar":1,"tabs":3,"panes":2,"group":1,"document":1,
         "writable":true,"selection":true,"multiple":false,"file":true,"code":true,"language":"\(language)"}
        """)
    }
    _ = try service.perform(40, id: 0, parent: 0, data: setup)
    try check(list(43, text: "@command:search.open").count == 2)
    try check(list(43, text: "@source:user ctrl+u").count == 1)
    let byID = try matches("@command:search.open")
    try check(byID.rows.map(\.index) == list(43, text: byID.query))
    try check(byID.rows.allSatisfy(\.showsID))
    try check(matches("search.open").rows.contains(where: \.showsID))
    try check(matches("@keybinding:cmd+w").rows.map(\.showsID) == [false])
    let chord = try matches(#"{"key":"k","mods":1,"second":"a","second_mods":0}"#, options: 6)
    try check(chord.query == "\"cmd+k a\"")
    let one = try matches(#"{"key":"u","mods":8,"second":"","second_mods":0}"#, options: 7)
    try check(one.query == "\"ctrl+u\"" && one.rows.count == 1)
    let originalRows = try list(43, text: "")
    let systemCopy = try list(43, text: "@command:copy:")
    try check(systemCopy.count == 1 && originalRows.contains(systemCopy[0]))
    try check((try? edit(262, index: systemCopy[0], key: "y")) == nil)
    try check(list(43, text: "@command:file.chooseDocumentLink").isEmpty)
    try check(list(43, text: "@keybinding:cmd+w").count == 1)
    let extensions = try list(43, text: "@source:blood")
    try check(extensions.count == 1 && !originalRows.contains(extensions[0]))
    try check(list(43, text: "컴포넌트") == extensions)
    try check(resolve("r6", key: "o") == [631, 0])
    guard let open = try list(43, text: "@command:file.chooseFile").first else { throw AccountError.invalid }
    let beforePreview = service.revision
    let beforeData = defaults.data(forKey: "r6.blood.commandBindings.v1")
    let blocked = try preview(open, "c")
    try check(!blocked.error.isEmpty && blocked.query == "\"cmd+c\"")
    try check(!blocked.link.isEmpty && list(43, text: blocked.query) == systemCopy)
    let blockedChord = try preview(open, "c", second: "a")
    try check(blockedChord.query == blocked.query && !blockedChord.error.isEmpty)
    let available = try preview(open, "y")
    try check(available.error.isEmpty && available.link.isEmpty && available.query.isEmpty)
    try check(!preview(open, "y", when: "editorLangId =~ /(a+)+/").error.isEmpty)
    try check(service.revision == beforePreview && defaults.data(forKey: "r6.blood.commandBindings.v1") == beforeData)
    try check(resolve("r6", key: "o") == [631, 0])
    try edit(262, index: open, key: "y")
    try check(resolve("r6", key: "o").isEmpty)
    try check(resolve("r6", key: "y") == [631, 0])
    guard let newRow = try list(43, text: "@command:outline.newRow").first else { throw AccountError.invalid }
    try edit(262, index: newRow, key: "j")
    try check(resolve("r6", key: "j") == [599, 0])
    let syncService = DesktopShortcuts(sync: true)
    _ = try syncService.perform(40, id: 0, parent: 0, data: setup)
    let query = Data("@command:file.chooseDocumentLink".utf8)
    let synced = try syncService.perform(43, id: syncService.revision, parent: 0, data: query)
    try check(JSONDecoder().decode([UInt64].self, from: synced).count == 1)
    guard let row = try list(43, text: "새문서").first else { throw AccountError.invalid }
    let condition = "editorLangId =~ /^swift$/i && editorHasSelection && activeEditorGroupIndex >= 1"
    try edit(264, index: row, expression: condition)
    try check(resolve("Swift") == [115, 0])
    try check(resolve("r6") == [112, 0])
    try check(list(43, text: "@keybinding:cmd+k").count == 2)
    let shared = try preview(row, "k", when: "editorReadonly")
    try check(shared.error.isEmpty)
    try check(shared.link.contains("2개 보기") && list(43, text: shared.query).count == 2)
    let revision = service.revision
    try check((try? edit(264, index: row, key: "c")) == nil)
    try check((try? edit(264, index: row, key: "y", expression: "editorLangId =~ /(a+)+/")) == nil)
    try check(service.revision == revision)
    try check(defaults.data(forKey: "r6.commandBindings.v3") == original)

    service = DesktopShortcuts(defaults: defaults)
    _ = try service.perform(40, id: 0, parent: 0, data: setup)
    try check(resolve("swift") == [115, 0])
    try check(resolve("swift", key: "y") == [631, 0])
    try check(resolve("swift", key: "j") == [599, 0])
    guard let added = try list(43, text: "@source:user editorLangId").first else { throw AccountError.invalid }
    try edit(266, index: added)
    try check(resolve("swift") == [112, 0])
    try check(list(43, text: "@command:search.open").count == 2)
    try edit(268, index: 0)
    try check(list(43, text: "@source:user").isEmpty)
    try check(resolve("r6", key: "o") == [631, 0])
    try check(list(43, text: "@command:search.open").count == 1)
    guard let file = try list(43, text: "@command:file.chooseFile").first else { throw AccountError.invalid }
    try edit(262, index: file, key: "y", second: "a")
    guard let search = try list(43, text: "@command:search.open").first else { throw AccountError.invalid }
    let prefix = try preview(search, "y")
    try check(prefix.link.hasPrefix("첫 키") && prefix.query == "\"cmd+y\"")
    try check(list(43, text: prefix.query) == list(43, text: "@command:file.chooseFile"))
    let distinct = try preview(search, "y", second: "b")
    try check(distinct.error.isEmpty && distinct.query.isEmpty)
}
#endif
