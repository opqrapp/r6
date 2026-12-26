import Foundation

extension WorkspaceSplice {
    // Store and sync fixtures have complete before/after documents instead of an editor.
    // Supply only the differing intervals to the same planner the editor uses.
    init?(from old: [WorkspaceRow], to new: [WorkspaceRow]) {
        func identity(_ item: WorkspaceRow) -> WorkspaceRowIdentity {
            WorkspaceRowIdentity(id: item.id, depth: item.depth)
        }

        let positions = Dictionary(old.indices.map { (old[$0].id, $0) }, uniquingKeysWith: min)
        guard positions.count == old.count, Set(new.map(\.id)).count == new.count else { return nil }
        var regions: [WorkspaceEdits.Region] = []
        var content = IndexSet()
        var left = 0
        var right = 0
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for (index, row) in new.enumerated() {
            guard let prior = positions[row.id] else { continue }
            guard prior >= left, old[prior].depth == row.depth else { return nil }
            if left < prior || right < index {
                regions.append(.init(current: right..<index, original: old[left..<prior].map(identity)))
            }
            if try! encoder.encode(old[prior].content) != encoder.encode(row.content) { content.insert(index) }
            left = prior + 1
            right = index + 1
        }
        if left < old.count || right < new.count {
            regions.append(.init(current: right..<new.count, original: old[left...].map(identity)))
        }
        self.init(regions: regions, content: content, count: new.count,
                  identity: { identity(new[$0]) }, row: { new[$0] })
    }
}
