import Foundation

func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }
func record(_ name: String, _ start: UInt64) {
    let elapsed = now() - start
    var info = rusage()
    precondition(getrusage(RUSAGE_SELF, &info) == 0)
    print(name, Double(elapsed)/1e6, info.ru_maxrss)
}

@MainActor
func compare() throws {
    let start = now()
    let store = try WorkspaceStore(url: URL(fileURLWithPath: CommandLine.arguments[1]), create: false)
    let id = try store.entries().first!.id
    record("open",start)
    let before = now()
    let original = try store.load(id)
    let content = WorkspaceContent()
    let doc = try content.load(original.rows)
    record("load",before)
    precondition(doc.rows.count == 1000000 && doc.rows[101].depth == 1 && !doc.rows[9].runs.isEmpty)
    let text = doc.rows[0].text + "\n"
    let t = now()
    let (next, _) = try doc.editing(.split, 0...0, text)!
    record("split",t)
    precondition(next.rows.count == 1000001 && next.rows[1].text.isEmpty)
    var revision = original.revision
    func apply(_ old: Outline, _ new: Outline, _ label: String) throws {
        let tick = now()
        var edits = WorkspaceEdits()
        edits.record(content.updateIDs(from: old, to: new, restoring: nil))
        let splice = try WorkspaceSplice(edits: edits, source: new.rows, export: content.export)!
        revision = try store.save(id,revision: revision,splice: splice)
        record(label,tick)
    }
    for _ in 0..<12 {
        try apply(doc,next,"insert")
        try apply(next,doc,"delete")
    }
    let restored = try store.load(id)
    precondition(restored.rows == original.rows)
}
try compare()
