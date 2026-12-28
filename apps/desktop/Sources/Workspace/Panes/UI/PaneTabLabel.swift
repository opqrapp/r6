import AppKit

extension WorkspaceWindow {
    func ambiguousTabNames() -> Set<String> {
        var seen = Set<String>()
        var duplicates = Set<String>()
        for tab in paneLayout.tabs {
            guard let content = panes.contents[tab.id], let name = content.space.names[content.session.id] else { continue }
            if !seen.insert(name).inserted { duplicates.insert(name) }
        }
        return duplicates
    }

    func panePath(_ id: UUID) -> String {
        PaneTabLabel(id, in: self, duplicates: []).path
    }

    fileprivate func pathPrefix(for space: PaneWorkspace) -> String {
        guard hostedSpaces.count > 1 else { return "" }
        let prefix = space.name + "  ›  "
        guard hostedSpaces.values.contains(where: { $0 !== space && $0.name == space.name }) else { return prefix }
        if let id = space.remoteID, let organization = sidebar.spaces[id]?.choice?.organizationID,
           let root = sidebar.roots.first(where: { $0.id == organization }) {
            return root.title + "  ›  " + prefix
        }
        let suffix = shortID(space.store.id, among: Array(hostedSpaces.keys))
        return "\(space.name) · \(suffix)  ›  "
    }
}

@MainActor
struct PaneTabLabel {
    let title: String
    let path: String
    let lineBreak: NSLineBreakMode

    init(_ pane: UUID, in owner: WorkspaceWindow, duplicates: Set<String>) {
        let content = owner.panes.contents[pane]
        let space = content?.space ?? owner.space
        let document = content?.session.id
        let name = document.flatMap { space.names[$0] } ?? "제목 없음"
        let location = space.byID.navigationPath(document)
        let branch = content?.editor.focusedWorkspaceRow?.navigationTitle
        let suffix = branch.map { " › " + $0 } ?? ""
        let ambiguous = duplicates.contains(name)
        let full = owner.pathPrefix(for: space) + (location.isEmpty ? name : location)
        title = ambiguous ? full : name
        path = full + suffix
        lineBreak = ambiguous ? .byTruncatingMiddle : .byTruncatingTail
    }
}

enum PaneTabStatus: String {
    case normal = ""
    case delayed = "저장 대기 중"
    case failed = "저장 실패"

    @MainActor
    static func status(_ tab: PaneTab, in owner: WorkspaceWindow) -> Self {
        guard let content = owner.panes.contents[tab.id] else { return .normal }
        let saves = content.space.saves
        let id = content.session.id
        if saves.failures[id] != nil { return .failed }
        return saves.delayed.contains(id) ? .delayed : .normal
    }
}

// The title ends at the same point before and after a save, or when hovering the close button.
@MainActor
struct PaneTabFrame {
    let bounds: CGRect

    var close: CGRect { CGRect(x: bounds.maxX - 27, y: bounds.midY - 11.5, width: 23, height: 23) }
    private var mark: CGRect { CGRect(x: close.minX - 16, y: bounds.midY - 6.5, width: 13, height: 13) }
    var title: CGRect {
        let left: CGFloat = bounds.width < 130 ? 6 : 10
        let end = mark.minX - 2
        return CGRect(x: left, y: bounds.midY - 9, width: max(0, end - left), height: 18)
    }

    func draw(selected: Bool, activePane: Bool, hover: Bool, status: PaneTabStatus) {
        if selected || hover {
            let selection: NSColor = activePane ? .padoPaper : .padoSelection
            (selected ? selection : .quaternaryLabelColor).setFill()
            var tab = bounds
            tab.size.height += 10
            NSBezierPath(roundedRect: tab, xRadius: 10, yRadius: 10).fill()
        }
        if !selected {
            NSColor.padoSeparator.setFill()
            CGRect(x: bounds.maxX - 1, y: bounds.midY - 9, width: 1, height: 17).fill()
        }
        switch status {
        case .normal: break
        case .delayed:
            NSColor.secondaryLabelColor.setFill()
            NSBezierPath(ovalIn: mark.insetBy(dx: 3.5, dy: 3.5)).fill()
        case .failed:
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: mark).fill()
            NSColor.white.setFill()
            let stem = CGRect(x: mark.midX - 1, y: mark.midY - 4, width: 2, height: 5)
            NSBezierPath(roundedRect: stem, xRadius: 1, yRadius: 1).fill()
            NSBezierPath(ovalIn: CGRect(x: stem.minX, y: mark.midY + 2, width: 2, height: 2)).fill()
        }
    }
}
