import AppKit

extension WorkspaceWindow {
    // A tab in the title bar may need a folder or a number, but never the workspace name.
    func duplicateTabTitles() -> [UUID: String] {
        var byName = [String: [UUID]]()
        for tab in paneLayout.tabs {
            guard let content = panes.contents[tab.id], let name = content.space.names[content.session.id] else { continue }
            byName[name, default: []].append(tab.id)
        }
        var paths = [String: [String: [UUID]]]()
        for ids in byName.values where ids.count > 1 {
            for id in ids {
                guard let content = panes.contents[id] else { continue }
                let location = content.space.explorerPath(content.session.id)
                let path = location.isEmpty ? content.space.names[content.session.id] ?? "제목 없음" : location
                paths[path, default: [:]][content.space.store.id, default: []].append(id)
            }
        }
        // Splits of the same document share a number, independent of the active tab or tab order.
        var titles = [UUID: String]()
        for (path, spaces) in paths {
            for (index, space) in spaces.keys.sorted().enumerated() {
                let title = spaces.count > 1 ? "\(path) · \(index + 1)" : path
                for id in spaces[space] ?? [] { titles[id] = title }
            }
        }
        return titles
    }

    func panePath(_ id: UUID) -> String {
        PaneTabLabel(id, in: self).path
    }

    func tabCloseHelp(_ id: UUID) -> String {
        guard let content = panes.contents[id], content.visibility == .draft,
              !content.session.hasMultipleViews, finding.tabs?.temporary != id,
              let name = content.space.names[content.session.id] else { return "탭 닫기" }
        return "‘" + name + "’ 초안 삭제하고 닫기…"
    }

    func pathPrefix(for space: PaneWorkspace, includeSingle: Bool = false) -> String {
        guard includeSingle || hostedSpaces.count > 1 else { return "" }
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
    let visibility: WorkspaceEntry.Visibility

    init(_ pane: UUID, in owner: WorkspaceWindow, duplicateTitle: String? = nil) {
        let content = owner.panes.contents[pane]
        let space = content?.space ?? owner.space
        let document = content?.session.id
        visibility = content?.visibility ?? .workspace
        let name = document.flatMap { space.names[$0] } ?? "제목 없음"
        let location = space.explorerPath(document)
        let branch = content?.editor.focusedWorkspaceRow?.navigationTitle
        let suffix = branch.map { " › " + $0 } ?? ""
        title = duplicateTitle ?? name
        path = owner.pathPrefix(for: space) + (location.isEmpty ? name : location) + suffix
        lineBreak = duplicateTitle == nil && visibility != .draft ? .byTruncatingTail : .byTruncatingMiddle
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
    // Leave the top strip available for window drags, but center the content in the entire bar.
    static let topInset: CGFloat = 3
    let bounds: CGRect
    private var centerY: CGFloat { bounds.midY - Self.topInset / 2 }

    var background: CGRect {
        CGRect(x: bounds.minX + 2, y: centerY - 14, width: max(0, bounds.width - 4), height: 28)
    }
    var close: CGRect { CGRect(x: bounds.maxX - 27, y: centerY - 11.5, width: 23, height: 23) }
    private var mark: CGRect { CGRect(x: close.minX - 16, y: centerY - 6.5, width: 13, height: 13) }
    var title: CGRect {
        let left: CGFloat = bounds.width < 130 ? 6 : 11
        let end = mark.minX - 2
        return CGRect(x: left, y: centerY - 9, width: max(0, end - left), height: 18)
    }

    func draw(selected: Bool, activePane: Bool, hover: Bool, status: PaneTabStatus) {
        if selected {
            (activePane ? NSColor.padoTabSelected : .padoTabInactive).setFill()
            NSBezierPath(roundedRect: background, xRadius: 6, yRadius: 6).fill()
        } else if hover {
            NSColor.padoTabOutline.setStroke()
            let edge = background.insetBy(dx: 0.5, dy: 0.5)
            NSBezierPath(roundedRect: edge, xRadius: 5.5, yRadius: 5.5).stroke()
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
