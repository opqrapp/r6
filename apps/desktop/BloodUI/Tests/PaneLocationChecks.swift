#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    func checkPaneLocations() throws {
        let collection = try find("자동 이름", in: call(5, text: "자동 이름")).id
        let left = try find("왼쪽", in: call(4, parent: collection, text: "왼쪽")).id
        let right = try find("오른쪽", in: call(4, parent: collection, text: "오른쪽")).id
        try call(2, left)
        try call(2, right)
        for op: UInt64 in [26, 648, 649, 650, 651] { try call(op, left, success: false) }
        let first = try list(call(4, parent: collection)).selected
        let second = try list(call(4, parent: collection)).selected
        let automatic = try service.entry(first)
        try check(automatic.name == "제목 없음 1" && !automatic.isPrivateEntry)
        try check(service.entry(second).name == "제목 없음 2" && automatic.parent == service.entry(collection).id)
        try call(4, parent: first, success: false)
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
