import Foundation

private struct RowLocation: Hashable {
    let parent: String?
    let rank: String
}

extension WorkspaceStore {
    // Each side has a valid outline. Together, independent moves can form a
    // cycle or a new child can lose its parent. Repair only the affected edge.
    func repairLayout(in document: String, changes: inout ReplicaDocument) throws {
        var locations: [String: RowLocation] = [:]
        let _: [Void] = try db.query("SELECT id,parent_id,rank FROM rows WHERE document_id=?", [document]) {
            try locations[$0.string(0)] = RowLocation(parent: $0.optional(1), rank: $0.string(2))
        }
        for id in changes.removed { locations[id] = nil }
        for row in changes.updated.values { locations[row.id] = RowLocation(parent: row.parent, rank: row.rank) }
        guard locations.count <= SyncOperation.maxRows else { throw SyncFailure.size }
        if locations.isEmpty {
            let blank = Self.blankRow()
            changes.updated[blank.id] = try SyncRow(id: blank.id, parent: nil, rank: RowRank.initial(0),
                                                     content: blank.content)
            return
        }

        var changed: Set<String> = []
        var complete: Set<String> = []
        for id in locations.keys where !complete.contains(id) {
            var path: [String] = []
            var seen: Set<String> = []
            var next = id
            while !complete.contains(next) {
                let cut: String
                if !seen.insert(next).inserted {
                    // Cut the same edge regardless of dictionary iteration order.
                    guard let start = path.firstIndex(of: next), let selected = path[start...].min() else {
                        throw WorkspaceStoreError.corrupt
                    }
                    cut = selected
                } else {
                    path.append(next)
                    guard let parent = locations[next]?.parent else { break }
                    if locations[parent] != nil {
                        next = parent
                        continue
                    }
                    cut = next
                }
                let suffix = cut.replacingOccurrences(of: "-", with: "").lowercased()
                locations[cut] = RowLocation(parent: nil, rank: "9" + suffix + "8")
                changed.insert(cut)
                break
            }
            complete.formUnion(path)
        }

        // A precision rebalance can assign the same rank on two replicas.
        // Keep the byte order, using the immutable row ID as the final tie.
        var seen: Set<RowLocation> = []
        var duplicates: Set<String?> = []
        for location in locations.values where !seen.insert(location).inserted { duplicates.insert(location.parent) }
        if !duplicates.isEmpty {
            let groups = Dictionary(grouping: locations.filter { duplicates.contains($0.value.parent) }) {
                $0.value.parent
            }
            for (parent, siblings) in groups {
                let sorted = siblings.sorted { ($0.value.rank, $0.key) < ($1.value.rank, $1.key) }
                for (index, sibling) in sorted.enumerated() {
                    let rank = try RowRank.initial(index)
                    if sibling.value.rank == rank { continue }
                    locations[sibling.key] = RowLocation(parent: parent, rank: rank)
                    changed.insert(sibling.key)
                }
            }
        }

        for id in changed {
            let row: SyncRow
            if let pending = changes.updated[id] {
                row = pending
            } else {
                guard let current = try currentReplica(id), current.document == document else {
                    throw WorkspaceStoreError.corrupt
                }
                changes.previous[id] = current.row
                row = current.row
            }
            guard let location = locations[id] else { throw WorkspaceStoreError.corrupt }
            changes.updated[id] = SyncRow(id: id, parent: location.parent, rank: location.rank,
                                          content: row.content, crdt: row.crdt)
        }
    }
}
