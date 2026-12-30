import Foundation

let count = Int(CommandLine.arguments[1])!
precondition((102...1_000_000).contains(count))
let body = String(repeating: "다음 회의 준비", count: 5)
precondition(body.utf8.count == 100 && body.utf16.count == 40)
func report(_ step: String, _ ns: UInt64) {
    // OutlineRows.Node retains items: [Row] and ends: [Int] per leaf.
    report_model("swift", UInt64(count), UInt64(MemoryLayout<Row>.stride),
                 UInt64(MemoryLayout<Int>.stride), 0, step, ns)
}
report("start", 0)
let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
let doc = try Outline(preorder: (1...count).map { i in
    Row(id: UInt64(i), depth: (3...102).contains(i) ? 1 : 0, text: body)
})
let loaded = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
precondition(doc.rows.count == count && doc.rows.start(count - 1) == (count - 1) * 41)
report("model", loaded - start)
let before = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
let (next, id) = try doc.editing(.split, 0...0, body + "\n")!
let end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
precondition(next.rows.count == count + 1 && next.rows[1].id == id && next.rows[1].text.isEmpty)
withExtendedLifetime((doc, next)) { report("split", end - before) }
