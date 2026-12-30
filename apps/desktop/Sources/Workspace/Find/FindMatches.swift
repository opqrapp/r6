import Foundation

/// Editor offsets are row-local until a particular set of folds has been applied.
/// Several hits may share a single attachment or comment anchor.
struct FindMatches {
    struct Position {
        let row: Int
        let ranges: [NSRange]
    }

    let hits: [FindHit]
    private(set) var positions = [FindHit.ID: Position]()
    private(set) var ranges = [Int: Set<NSRange>]()
    private(set) var folded = [UInt64: Int]()

    @MainActor
    init(_ hits: [FindHit], document: FindDocumentID, editor: OutlineEditor,
         folds: Set<UInt64>, threads: [CommentThread]) {
        self.hits = hits
        guard let workspace = editor.workspace else { return }
        var body = [String: [FindHit]]()
        var comments = [String: [FindHit]]()
        for hit in hits where hit.item.id.document == document {
            switch hit.item.id.target {
            case .title: continue
            case .row(let row, _), .attachment(let row, _, _): body[row, default: []].append(hit)
            case .comment(let thread, _): comments[thread, default: []].append(hit)
            }
        }
        guard !body.isEmpty || !comments.isEmpty else { return }
        var anchors = [Int: [(FindHit, NSRange)]]()
        if !comments.isEmpty {
            for thread in threads where thread.documentID == document.documentID {
                guard let group = comments[thread.id],
                      let anchor = editor.commentHighlights.target(for: thread.anchor.displayAnchor, in: editor) else { continue }
                for hit in group { anchors[anchor.row, default: []].append((hit, anchor.range)) }
            }
        }

        // Count descendants at every folded level, including nested folds revealed by navigation.
        var pending = [(id: UInt64, depth: Int, start: Int)]()
        let export = workspace.export
        for (index, row) in editor.outline.rows.enumerated() {
            while let last = pending.last, last.depth >= row.depth {
                folded[last.id] = last.start.distance(to: positions.count)
                pending.removeLast()
            }
            if let id = export.ids[row.id], let group = body.removeValue(forKey: id),
               let original = try? export.row(row) {
                add(group, at: index, source: original, document: document)
            }
            if let group = anchors.removeValue(forKey: index) {
                for (hit, range) in group { add(hit.id, at: index, ranges: [range]) }
            }
            if body.isEmpty && anchors.isEmpty { break }
            if folds.contains(row.id) {
                pending.append((row.id, row.depth, positions.count))
            }
        }
        for last in pending { folded[last.id] = last.start.distance(to: positions.count) }
        assert(positions.count <= hits.count)
    }

    // Validate each matching text segment only once, even if the same line contains thousands of hits.
    private mutating func add(_ hits: [FindHit], at index: Int, source: WorkspaceRow, document: FindDocumentID) {
        var snapshot = FindSnapshot()
        snapshot.append(source, in: document.workspaceID, document: document.documentID, path: "")
        let current = Dictionary(uniqueKeysWithValues: snapshot.items.map { ($0.id, $0.text) })
        for (item, group) in Dictionary(grouping: hits, by: { $0.item.id }) {
            guard let text = current[item], let hit = group.first, sameUTF8(hit.item.text, text) else { continue }
            for match in group { add(match.id, at: index, ranges: match.rowRanges) }
        }
    }

    private mutating func add(_ id: FindHit.ID, at row: Int, ranges: [NSRange]) {
        guard !ranges.isEmpty else { return }
        positions[id] = Position(row: row, ranges: ranges)
        self.ranges[row, default: []].formUnion(ranges)
    }
}

extension FindHit {
    // The text before a segment and each attachment occupy UTF-16 units in the editor.
    var rowRanges: [NSRange] {
        switch item.id.target {
        case .row(_, let offset): ranges.compactMap { $0.findOffset(by: offset) }
        case .attachment(_, let offset, _): [NSRange(location: offset, length: 1)]
        case .title, .comment: [] // Comments use the original quote instead of an offset in the message.
        }
    }
}

extension NSRange {
    func findOffset(by offset: Int) -> NSRange? {
        let (start, overflow) = location.addingReportingOverflow(offset)
        guard !overflow, start >= 0, length > 0, !start.addingReportingOverflow(length).overflow else { return nil }
        return NSRange(location: start, length: length)
    }
}
