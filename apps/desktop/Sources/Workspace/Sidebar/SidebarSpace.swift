import AppKit

// Entry IDs are scoped to one workspace, including when two copies share document IDs.
final class SidebarItem: NSObject {
    weak var space: SidebarSpace?
    var entry: WorkspaceEntry

    init(_ entry: WorkspaceEntry, space: SidebarSpace) {
        self.space = space
        self.entry = entry
    }
}

final class SidebarNotice: NSObject {
    var text = ""
    var failed = false
}

final class SidebarOrganization: NSObject {
    let id: String
    var title = ""
    var personal = false
    var canManage = false
    var spaces: [SidebarSpace] = []
    var expandedSpaces: Set<String> = []
    let notice = SidebarNotice()

    init(id: String) {
        self.id = id
    }
}

final class SidebarSpace: NSObject {
    var choice: WorkspaceChoice?
    // A collapsed preview releases its items. Remember expanded folders by parent ID across reloads.
    var expandedChildren: [String?: Set<String>] = [:]
    private(set) var items: [String: SidebarItem] = [:]
    private(set) var children: [String?: [SidebarItem]] = [:]
    private var sortLocale = Locale.current
    let notice = SidebarNotice()

    func update(_ entries: [WorkspaceEntry], message: String = "빈 워크스페이스", failed: Bool = false) {
        notice.text = message
        notice.failed = failed
        // Preserve node identities so NSOutlineView can keep each branch expanded.
        // Opening another document often changes only revisions and the current selection.
        if entries.count == items.count, sortLocale == Locale.current, entries.allSatisfy({ entry in
            guard let old = items[entry.id]?.entry else { return false }
            return old.parent == entry.parent && old.kind == entry.kind && old.name.utf8.elementsEqual(entry.name.utf8)
        }) {
            for entry in entries { items[entry.id]?.entry = entry }
            return
        }
        sortLocale = Locale.current
        var next: [String: SidebarItem] = [:]
        next.reserveCapacity(entries.count)
        for entry in entries {
            let item = items[entry.id] ?? SidebarItem(entry, space: self)
            item.entry = entry
            next[entry.id] = item
        }
        items = next
        if !items.isEmpty {
            expandedChildren = expandedChildren.filter { parent, _ in
                parent.map { items[$0]?.entry.kind == .folder } ?? true
            }
        }
        let ordered = items.values.sorted { a, b in
            let l = a.entry, r = b.entry
            if (l.kind == .folder) != (r.kind == .folder) { return l.kind == .folder }
            let order = l.name.localizedStandardCompare(r.name)
            return order == .orderedSame ? l.id < r.id : order == .orderedAscending
        }
        children = Dictionary(grouping: ordered) { $0.entry.parent }
    }
}
