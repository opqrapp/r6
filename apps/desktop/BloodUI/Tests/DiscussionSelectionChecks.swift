#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    func checkQuotedComments(_ id: UInt64) throws {
        struct Row: Decodable { let op, a: UInt64 }
        struct Panel: Decodable { let rows: [Row] }
        let ranges = #"[{"row":1,"start":1,"len":1},{"row":2,"start":0,"len":2}]"#
        let query = #"{"panel":7,"command":0,"target":1,"text":"","ranges":\#(ranges)}"#
        let panel = try JSONDecoder().decode(Panel.self, from: call(20, id, text: query))
        guard let key = panel.rows.first(where: { $0.op == 150 })?.a else { throw WorkspaceStoreError.conflict }
        let prefix = #"{"panel":7,"command":150,"target":\#(key),"text":"선택 검사","ranges":"#
        try call(20, id, text: prefix + "[]}", success: false)
        let added = try JSONDecoder().decode(Panel.self, from: call(20, id, text: prefix + ranges + "}"))
        try call(20, id, text: prefix + ranges + "}", success: false)
        let document = try service.entry(id).id
        let threads = try service.discussions.drafts.threads(documentID: document)
        guard let anchor = threads.first(where: { $0.lastVisibleMessage?.body == "선택 검사" })?.anchor else {
            throw WorkspaceStoreError.invalidRows
        }
        try check(anchor.quote == "글\n하위" && anchor.withoutSelection != true)
        try check(anchor.segments.count == 2 && anchor.segments[0].start == 1)
        guard let edit = added.rows.first(where: { $0.op == 530 }),
              let remove = added.rows.first(where: { $0.op == 531 }) else { throw WorkspaceStoreError.invalidRows }
        func send(_ op: UInt64, _ key: UInt64, _ text: String, success: Bool = true) throws -> Panel {
            let data = #"{"panel":7,"command":\#(op),"target":\#(key),"text":"\#(text)"}"#
            let response = try call(20, id, text: data, success: success)
            return try success ? JSONDecoder().decode(Panel.self, from: response) : Panel(rows: [])
        }
        _ = try send(531, remove.a, "아니요", success: false)
        let edited = try send(530, edit.a, "다시 검사")
        _ = try send(531, remove.a, "삭제", success: false)
        guard let next = edited.rows.first(where: { $0.op == 531 }) else { throw WorkspaceStoreError.invalidRows }
        _ = try send(531, next.a, "삭제")
        let remaining = try service.discussions.drafts.threads(documentID: document)
        try check(!remaining.contains { $0.lastVisibleMessage?.body == "다시 검사" })
    }
}
#endif
