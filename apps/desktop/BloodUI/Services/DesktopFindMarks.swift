import Foundation

// Row ordinals refer to this one fully expanded snapshot. Never reuse them
// after an edit or on another copy, even when document identifiers match.
struct FindMark: Encodable {
    let row: Int
    let start: Int
    let length: Int
    let selected: Bool

    static func ranges(in snapshot: WorkspaceSnapshot, hits: [FindHit], selected: FindHit) throws -> [Self] {
        let document = selected.item.id.document
        var groups = [String: [FindHit]]()
        for hit in hits where hit.item.id.document == document && hit.item.isPrivateTab == selected.item.isPrivateTab {
            switch hit.item.id.target {
            case .row(let id, _), .attachment(let id, _, _): groups[id, default: []].append(hit)
            case .title, .comment: continue
            }
        }
        var marks = [Self]()
        for (index, row) in snapshot.rows.enumerated() {
            guard let group = groups[row.id] else { continue }
            var current = FindSnapshot()
            current.append(row, in: document.workspaceID, document: document.documentID, path: "")
            let segments = Dictionary(uniqueKeysWithValues: current.items.map { ($0.id, $0.text) })
            var validated = Set<FindItem.ID>()
            for hit in group {
                let id = hit.item.id
                if !validated.contains(id) {
                    guard let text = segments[id], sameUTF8(text, hit.item.text) else { continue }
                    validated.insert(id)
                }
                let isSelected = hit.id == selected.id
                switch id.target {
                case .row(_, let offset):
                    for span in hit.ranges {
                        let (start, overflow) = offset.addingReportingOverflow(span.location)
                        guard !overflow, start >= 0, span.length > 0 else { throw WorkspaceStoreError.invalidRows }
                        marks.append(Self(row: index, start: start, length: span.length, selected: isSelected))
                    }
                case .attachment(_, let offset, _):
                    marks.append(Self(row: index, start: offset, length: 1, selected: isSelected))
                case .title, .comment: break
                }
            }
        }
        return marks
    }
}
