#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    func checkPaneLocations() throws {
        let left = try find("왼쪽", in: call(4, text: "왼쪽")).id
        let right = try find("오른쪽", in: call(4, text: "오른쪽")).id
        try call(2, left)
        try call(2, right)
        try call(648, left, success: false)
        let draft = try list(call(26, text: "닫아도 유지할 문서")).selected
        try call(2, draft)
        try call(3, draft, text: #"{"version":2,"rows":[{"id":1,"parent":0,"style":0,"text":"개인 기록"}]}"#)
        let auto = try service.entry(draft)
        try check(auto.isDraft)
        struct Prompt: Decodable { let token: String }
        let prompt = try JSONDecoder().decode(Prompt.self, from: call(649, draft))
        try call(648, draft)
        // Another window saved the private document while the sheet was presented.
        try call(650, draft, parent: 1, text: prompt.token, success: false)
        try call(649, draft, success: false)
        let saved = try service.entry(draft)
        try check(saved.id == auto.id && saved.parent == auto.parent && !saved.isDraft && saved.isPrivateEntry)
        try call(648, draft)
        try check(service.entry(draft).revision == saved.revision)
        let layout: [String: Any] = [
            "opened": [left, 999_999_999, right, left],
            "archive": ["locations": [["slot": 0], ["slot": 2], ["slot": 3], ["slot": 7]]]
        ]
        let json = try JSONSerialization.data(withJSONObject: layout)
        try call(24, right, text: String(decoding: json, as: UTF8.self))
        struct Readback: Decodable {
            struct Archive: Decodable {
                struct Location: Decodable { let slot: Int }
                let locations: [Location]
            }
            let opened: [UInt64]
            let archive: Archive
        }
        func read() throws -> Readback { try JSONDecoder().decode(Readback.self, from: call(23)) }
        let restored = try read()
        try check(restored.opened == [left, 0, right, left])
        try check(restored.archive.locations.map(\.slot) == [0, 2, 3])
        try call(3, left, text: #"{"version":2,"rows":[{"id":1,"parent":0,"style":0,"text":"수정한 문서"}]}"#)
        let changed = try read()
        try check(changed.opened == restored.opened && changed.archive.locations.map(\.slot) == [2])
    }
}
#endif
