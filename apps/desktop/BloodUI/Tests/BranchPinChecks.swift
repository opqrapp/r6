#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    func mixedPins(_ doc: UInt64) throws {
        struct Pin: Decodable {
            let title: String
            let op, a, b: UInt64
        }
        func list(_ data: Data) throws -> [Pin] { try JSONDecoder().decode([Pin].self, from: data) }

        let original = try list(call(69))
        try check(original.isEmpty)
        let first = try list(call(73, parent: doc))
        try check(first.count == 1 && first[0].a == doc && first[0].op == 607)
        let pins = try list(call(70, doc, parent: 2))
        try check(pins.count == 2 && pins[1].op == 601 && pins[1].title == "하위 항목")
        let branch = pins[1].b
        try call(74, doc, parent: branch)
        try check(list(call(69)).map(\.b) == [branch, doc])
        try call(74, .max, parent: branch, success: false)
        let jump = try JSONDecoder().decode([UInt64].self, from: call(71, parent: branch))
        try check(jump == [doc, 2])
        try call(72, parent: branch)
        try call(71, parent: branch, success: false)
        try check(list(call(72, parent: doc)).isEmpty)
    }
}
#endif
