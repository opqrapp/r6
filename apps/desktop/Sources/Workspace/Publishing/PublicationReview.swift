import Foundation

/// Both snapshots are server-validated, have unique row IDs, and contain
/// only files actually used by that edition. A renamed file can keep its ID.
struct PublicationReview: Sendable {
    struct Change: Sendable {
        let old: Int?
        let new: Int?
    }

    let current: PublicationSnapshot
    let posted: PublicationSnapshot?
    let changes: [Change]
    let removedFiles: String?

    var changed: Bool { posted != nil && posted?.source != current.source }

    @concurrent
    static func compare(_ current: PublicationSnapshot, to posted: PublicationSnapshot?) async throws -> Self {
        guard let posted, posted.source != current.source else {
            return Self(current: current, posted: posted, changes: [], removedFiles: nil)
        }
        let old = Dictionary(uniqueKeysWithValues: posted.rows.enumerated().map { ($1.id, $0) })
        let ids = Set(current.rows.map(\.id))
        try Task.checkCancellation()
        var changes = [Change]()
        var missing = Set(posted.files.keys).subtracting(current.files.keys)
        let count = missing.count
        var names = [String]()
        var kept = [String]()
        for (index, row) in posted.rows.enumerated() {
            if ids.contains(row.id) { kept.append(row.id) }
            else { changes.append(Change(old: index, new: nil)) }
            guard !missing.isEmpty, names.count < 2 else { continue }
            for part in row.content {
                guard let key = part.assetID, missing.remove(key) != nil else { continue }
                names.append(String((part.name ?? "첨부").prefix(42)))
                if names.count == 2 { break }
            }
        }
        // Compare order among surviving IDs so inserting one row doesn't
        // mark every following row as changed.
        var remaining = kept[...]
        for (index, row) in current.rows.enumerated() {
            if let earlier = old[row.id] {
                let moved = row.id != remaining.popFirst()
                if !moved, row == posted.rows[earlier] { continue }
            }
            changes.append(Change(old: old[row.id], new: index))
        }
        try Task.checkCancellation()
        let removed = count > 0 ? "원본에서 뺀 첨부 \(count)개가 아직 게시 중입니다.\n" + names.joined(separator: ", ") : nil
        return Self(current: current, posted: posted, changes: changes, removedFiles: removed)
    }
}

extension PublicationSnapshot {
    var scope: String { "전체 \(rows.count)행 · 직접 첨부 \(files.count)개" }
}
