import Foundation

/// Bridge a live draft to the IDs on disk without allocating speculative IDs.
/// A draft and its eventual save use the same retained scalar ranges.
struct PresenceTextPositions: Sendable {
    private let saved: SyncTextPositions
    private let live: [WorkspacePart]
    private let runs: [CRDTEdit.Run]?

    init(saved: SyncTextPositions, live: [WorkspacePart], hint: CRDTEditHint? = nil) {
        self.saved = saved
        self.live = live
        let unchanged = saved.row.content.elementsEqual(live) { a, b in
            guard a == b else { return false }
            guard let left = a.text, let right = b.text else { return true }
            return sameUTF8(left, right)
        }
        runs = unchanged ? nil : CRDTEdit.retained(from: saved.row.content, to: live, hint: hint)
    }

    func anchor(at column: Int, preferNext: Bool = false) -> SyncTextAnchor {
        guard let runs else { return saved.anchor(at: column, preferNext: preferNext) }
        let index = CRDTBody.index(at: column, in: live)
        var left: Int?
        for run in runs where run.count > 0 {
            // Unsaved typing has no IDs. Stay with the last surviving atom
            // until the writer commits, or the next one at the start of a row.
            if index <= run.target {
                if !preferNext, let left { return saved.anchor(atIndex: left, preferNext: false) }
                return saved.anchor(atIndex: run.source, preferNext: true)
            }
            let distance = index - run.target
            if distance < run.count || (distance == run.count && !preferNext) {
                return saved.anchor(atIndex: run.source + distance, preferNext: preferNext)
            }
            left = run.source + run.count
        }
        guard let left else { return SyncTextAnchor(key: nil, preferNext: false) }
        return saved.anchor(atIndex: left, preferNext: false)
    }

    func offset(for anchor: SyncTextAnchor) -> Int {
        guard anchor.key != nil else { return 0 }
        guard let runs else { return saved.offset(for: anchor) }
        let index = saved.index(for: anchor)
        for run in runs {
            // A replacement is inserted before the deleted keys. A cursor
            // attached to one of those keys ends up after the replacement.
            if index <= run.source { return CRDTBody.column(at: run.target, in: live) }
            let distance = index - run.source
            if distance < run.count || (distance == run.count && !anchor.preferNext) {
                return CRDTBody.column(at: run.target + distance, in: live)
            }
        }
        return CRDTBody.column(at: Int.max, in: live)
    }
}
