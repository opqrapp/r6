import Foundation

/// A result's position in its original row is independent of its list index.
struct FindResultLabels {
    struct Label {
        let path: String
        let compact: String
        let ordinal: String?
    }

    private enum Line: Hashable {
        case outline(FindDocumentID, String)
        case message(FindItem.ID)

        init(_ id: FindItem.ID) {
            switch id.target {
            case .row(let row, _), .attachment(let row, _, _): self = .outline(id.document, row)
            case .title, .comment: self = .message(id)
            }
        }
    }

    private var positions = [Int]()
    private var totals = [Line: Int]()
    private var sharedHeadings = Set<String>()
    private var documents = [String: (name: String, compact: String)]()

    init(_ hits: [FindHit] = []) {
        var firstPath = [String: String]()
        var names = [String: String]()
        positions.reserveCapacity(hits.count)
        for hit in hits {
            let item = hit.item
            let line = Line(item.id)
            let next = hits.index(after: totals[line, default: 0])
            totals[line] = next
            positions.append(next)
            if names[item.path] == nil { names[item.path] = item.documentName }
            guard let heading = item.parentTitle else { continue }
            if let path = firstPath[heading] {
                if path != item.path { sharedHeadings.insert(heading) }
            } else {
                firstPath[heading] = item.path
            }
        }
        // Adjacent reversed paths determine which folder or workspace disambiguates a document.
        let sorted = names.map { path, title in
            let folders = path.dropLast(title.count).components(separatedBy: " › ").dropLast()
            return (path: path, parts: [title] + folders.reversed())
        }.sorted { $0.parts.lexicographicallyPrecedes($1.parts) }
        var previous = 0
        for (index, entry) in sorted.enumerated() {
            let next = sorted.index(after: index)
            let shared = next == sorted.endIndex ? 0 :
                zip(entry.parts, sorted[next].parts).prefix { $0.0 == $0.1 }.count
            let unique = min(max(previous, shared), entry.parts.index(before: entry.parts.endIndex))
            let name = entry.parts[...unique].reversed().joined(separator: " › ")
            documents[entry.path] = (name, entry.parts[unique])
            previous = shared
        }
        assert(positions.count == hits.count)
    }

    func label(for hit: FindHit, at index: Int) -> Label {
        let item = hit.item
        let total = totals[Line(item.id)] ?? 0
        precondition(positions.indices.contains(index) && positions[index] <= total)
        let ordinal = total > 1 ? "\(positions[index])/\(total)" : nil
        let document = documents[item.path] ?? (name: item.path, compact: item.path)
        guard let heading = item.parentTitle else {
            return Label(path: document.name, compact: document.compact, ordinal: ordinal)
        }
        return Label(path: document.name + " › " + heading,
                     compact: sharedHeadings.contains(heading) ? document.compact : heading, ordinal: ordinal)
    }
}
