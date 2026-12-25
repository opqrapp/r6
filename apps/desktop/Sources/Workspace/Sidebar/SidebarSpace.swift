import AppKit

// Entry IDs are scoped to one workspace, including when two copies share document IDs.
final class SidebarItem: NSObject {
    weak var space: SidebarSpace?
    var entry: WorkspaceEntry
    var expandedChildren: Set<String> = []

    init(_ entry: WorkspaceEntry, space: SidebarSpace) {
        self.space = space
        self.entry = entry
    }
}

final class SidebarNotice: NSObject {
    var text = ""
    var failed = false
}

final class SidebarSpace: NSObject {
    var choice: WorkspaceChoice?
    var expandedChildren: Set<String> = []
    private(set) var items: [String: SidebarItem] = [:]
    private(set) var children: [String?: [SidebarItem]] = [:]
    let notice = SidebarNotice()

    func update(_ entries: [WorkspaceEntry], message: String = "빈 워크스페이스", failed: Bool = false) {
        notice.text = message
        notice.failed = failed
        // Preserve node identities so NSOutlineView can keep each branch expanded.
        var next: [String: SidebarItem] = [:]
        next.reserveCapacity(entries.count)
        for entry in entries {
            let item = items[entry.id] ?? SidebarItem(entry, space: self)
            item.entry = entry
            next[entry.id] = item
        }
        items = next
        let ordered = items.values.sorted { a, b in
            let l = a.entry, r = b.entry
            if (l.kind == .folder) != (r.kind == .folder) { return l.kind == .folder }
            let order = l.name.localizedStandardCompare(r.name)
            return order == .orderedSame ? l.id < r.id : order == .orderedAscending
        }
        children = Dictionary(grouping: ordered) { $0.entry.parent }
    }
}
