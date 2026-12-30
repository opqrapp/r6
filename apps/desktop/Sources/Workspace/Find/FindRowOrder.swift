import Foundation

/// Row IDs are unique inside one workspace. A comment may refer to a deleted row.
struct FindRowHeadings {
    private struct Row {
        let document: String
        let parent: String?
        let title: String
    }

    private var rows = [String: Row]()

    mutating func insert(_ id: String, in document: String, parent: String?, title: String) -> Bool {
        guard rows[id] == nil else { return false }
        let heading = String(title.prefix(120).prefix { !$0.isNewline })
        rows[id] = Row(document: document, parent: parent, title: heading)
        return true
    }

    func contains(_ id: String, in document: String) -> Bool { rows[id]?.document == document }

    // Resolve once all pages have arrived, including parents that followed their children.
    func apply(to items: inout [FindItem], documents: [String: String]) throws {
        for index in items.indices {
            try Task.checkCancellation()
            let document = items[index].id.documentID
            items[index].documentTitle = documents[document]
            let parent: String?
            switch items[index].id.target {
            case .row(let id, _), .attachment(let id, _, _): parent = rows[id]?.parent
            case .title: continue
            case .comment: parent = items[index].anchor?.row
            }
            guard let parent, let heading = rows[parent], heading.document == document else { continue }
            items[index].parentTitle = heading.title
        }
    }
}

/// Pages arrive in ID order. A child or a later sibling can arrive before its
/// predecessor, and an empty row can still be the parent of a searchable row.
struct FindRowOrder {
    private struct Slot: Hashable {
        let document: String
        let parent: String?
        let previous: String?
    }

    private struct Row {
        let id: String
        let items: Range<Int>
    }

    private var roots: [Slot] = []
    private var rows = [Slot: Row]()
    private var hasLinks = false
    private var duplicate = false
    private var end = 0

    mutating func append(id: String, document: String, parent: String?, previous: String?, through count: Int) {
        assert(count >= end)
        let slot = Slot(document: document, parent: parent, previous: previous)
        if parent == nil && previous == nil { roots.append(slot) }
        else { hasLinks = true }
        let row = Row(id: id, items: end..<count)
        if rows.updateValue(row, forKey: slot) != nil { duplicate = true }
        end = count
    }

    mutating func apply(to items: inout [FindItem]) throws -> Bool {
        // Older servers provide neither link. Keep their original sequence.
        guard hasLinks else { return true }
        guard !duplicate, end <= items.count else { return false }
        var ordered: [FindItem] = []
        ordered.reserveCapacity(items.count)
        var pending = Array(roots.reversed())
        // Consume each slot at most once. Orphans and cycles must not drop text silently.
        while let slot = pending.popLast() {
            try Task.checkCancellation()
            guard let row = rows.removeValue(forKey: slot) else { continue }
            ordered.append(contentsOf: items[row.items])
            pending.append(Slot(document: slot.document, parent: slot.parent, previous: row.id))
            pending.append(Slot(document: slot.document, parent: row.id, previous: nil))
        }
        guard rows.isEmpty else { return false }
        assert(ordered.count == end)
        ordered.append(contentsOf: items[end...]) // Comments follow the last page of rows.
        items = ordered
        return true
    }
}
