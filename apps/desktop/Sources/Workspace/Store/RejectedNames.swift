import Foundation

extension WorkspaceStore {
    // Earlier clients accepted a separator with a combining mark, or missed
    // canonically equivalent sibling names. Even a later rename is queued
    // behind the rejected change. Never rewrite a request that could have a receipt.
    func repairRejectedNames(_ payload: String, conflict: Bool) throws -> Bool {
        try db.transaction {
            guard let first = try pendingSync(), first.utf8.elementsEqual(payload.utf8) else { return false }
            var operation = try SyncOperation.decode(first)
            let entries = try entries()
            let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
            let siblings = try submittedNames(entries, changes: operation.changes)
            var changed = false
            var unresolved: String?
            for index in operation.changes.indices {
                let edit = operation.changes[index]
                guard let entry = byID[edit.id] else { throw WorkspaceStoreError.corrupt }
                let original = SubmittedName(edit.name, edit.parent)
                if conflict {
                    guard siblings[original, default: 0] > 1 else { continue }
                } else if !edit.name.hasWorkspaceSeparator { continue }
                let replacement = SubmittedName(entry.name, edit.parent)
                guard !entry.name.hasWorkspaceSeparator, replacement != original else {
                    // In a seed with two colliding names, renaming either one is enough.
                    unresolved = edit.name
                    continue
                }
                var name = entry.name
                if siblings[replacement] != nil {
                    // A queued rename will free this name. Use a temporary title
                    // only when another queued edit will restore the user's title.
                    let successor = try db.one("SELECT count(*) FROM sync_pending WHERE entry=?", [edit.id]) {
                        try $0.number(0)
                    }
                    guard successor > 1 else { throw WorkspaceStoreError.conflict }
                    name = "이름 변경 중 · \(UUID().uuidString)"
                }
                operation.changes[index].name = name
                try repairPreviousName(edit.id, base: operation.operation, name: name)
                changed = true
            }
            if let unresolved, !changed || !conflict {
                throw WorkspaceIssue("‘\(unresolved)’ 이름을 바꾼 뒤 동기화를 다시 시도하세요.")
            }
            guard changed else { return false }
            let repaired = try operation.outboxPayload()
            guard repaired.utf8.count <= SyncOperation.maxBytes else { throw SyncFailure.size }
            try db.run("UPDATE sync_outbox SET payload=? WHERE operation=?", [repaired, operation.operation])
            guard db.changed() else { throw WorkspaceStoreError.corrupt }
            return true
        }
    }

    private struct SubmittedName: Hashable {
        let name: String
        let parent: String?

        init(_ name: String, _ parent: String?) {
            self.name = name.workspaceNameKey
            self.parent = parent
        }
    }

    // A sibling may already have been renamed locally in a later operation.
    // Read its earliest predecessor without decoding the rows of each document.
    private func submittedNames(_ entries: [WorkspaceEntry], changes: [SyncChange]) throws -> [SubmittedName: Int] {
        struct Prior: Decodable {
            let id: String
            let name: String
            let parent: String?
        }
        var names = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, SubmittedName($0.name, $0.parent)) })
        let _: [Void] = try db.query("""
            SELECT changes FROM sync_previous
            WHERE position IN (SELECT min(position) FROM sync_pending GROUP BY entry)
            ORDER BY position DESC
            """) { row in
                let data = try Data(row.string(0).utf8)
                for entry in try JSONDecoder().decode([Prior].self, from: data) {
                    names[entry.id] = SubmittedName(entry.name, entry.parent)
                }
            }
        for edit in changes { names[edit.id] = SubmittedName(edit.name, edit.parent) }
        var counts: [SubmittedName: Int] = [:]
        for key in names.values { counts[key, default: 0] += 1 }
        return counts
    }

    // Rewinding the immediately following edit during a concurrent change
    // must restore the same title as the corrected predecessor.
    private func repairPreviousName(_ id: String, base: String, name: String) throws {
        let pending = try db.query("""
            SELECT position,changes FROM sync_previous WHERE position=(
                SELECT position FROM sync_pending WHERE entry=? ORDER BY position LIMIT 1 OFFSET 1
            )
            """, [id]) { try ($0.number(0), $0.string(1)) }
        guard let (position, json) = pending.first else { return }
        var prior = try JSONDecoder().decode([SyncChange].self, from: Data(json.utf8))
        guard let index = prior.firstIndex(where: { $0.id == id && $0.base == base }) else { return }
        prior[index].name = name
        let updated = String(decoding: try JSONEncoder().encode(prior), as: UTF8.self)
        try db.run("UPDATE sync_previous SET changes=? WHERE position=?", [updated, String(position)])
    }
}
