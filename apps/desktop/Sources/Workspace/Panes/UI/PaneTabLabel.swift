import AppKit

extension WorkspaceWindow {
    func ambiguousTabNames() -> Set<String> {
        var first = [String: String]()
        var duplicates = Set<String>()
        for tab in paneLayout.tabs {
            guard let id = panes.contents[tab.active]?.session.id, let name = paneNames[id] else { continue }
            if let previous = first.updateValue(id, forKey: name), previous != id { duplicates.insert(name) }
        }
        return duplicates
    }

    func panePath(_ id: UUID) -> String {
        PaneTabLabel(id, in: self, duplicates: []).path
    }
}

@MainActor
struct PaneTabLabel {
    let title: String
    let path: String
    let lineBreak: NSLineBreakMode

    init(_ pane: UUID, in owner: WorkspaceWindow, duplicates: Set<String>) {
        let content = owner.panes.contents[pane]
        let document = content?.session.id
        let name = document.flatMap { owner.paneNames[$0] } ?? "제목 없음"
        let location = owner.paneEntries.navigationPath(document)
        let branch = content?.editor.focusedWorkspaceRow?.navigationTitle
        let suffix = branch.map { " › " + $0 } ?? ""
        let ambiguous = duplicates.contains(name)
        let full = location.isEmpty ? name : location
        title = (ambiguous ? full : name) + suffix
        path = full + suffix
        lineBreak = ambiguous ? .byTruncatingMiddle : (branch == nil ? .byTruncatingTail : .byTruncatingHead)
    }
}

enum PaneTabStatus: String {
    case normal = ""
    case delayed = "저장 대기 중"
    case failed = "저장 실패"

    @MainActor
    static func status(_ tab: PaneTab, in owner: WorkspaceWindow) -> Self {
        let saves = owner.saves
        guard !saves.failures.isEmpty || !saves.delayed.isEmpty else { return .normal }
        var status = Self.normal
        for pane in tab.panes {
            guard let id = owner.panes.contents[pane]?.session.id else { continue }
            if saves.failures[id] != nil { return .failed }
            if saves.delayed.contains(id) { status = .delayed }
        }
        return status
    }
}

// The title ends at the same point before and after a save, or when hovering the close button.
@MainActor
struct PaneTabFrame {
    let bounds: CGRect
    let count: Int

    var close: CGRect { CGRect(x: bounds.maxX - 27, y: bounds.midY - 11.5, width: 23, height: 23) }
    private var mark: CGRect { CGRect(x: close.minX - 16, y: bounds.midY - 6.5, width: 13, height: 13) }
    private var showCount: Bool { count > 1 && bounds.width >= 134 }
    var title: CGRect {
        let left: CGFloat = bounds.width < 130 ? 6 : 10
        let end = mark.minX - (showCount ? 36 : 2)
        return CGRect(x: left, y: bounds.midY - 9, width: max(0, end - left), height: 18)
    }

    func draw(active: Bool, hover: Bool, status: PaneTabStatus) {
        if active || hover {
            (active ? NSColor.textBackgroundColor : NSColor.quaternaryLabelColor).setFill()
            var tab = bounds
            tab.size.height += 10
            NSBezierPath(roundedRect: tab, xRadius: 10, yRadius: 10).fill()
        }
        if !active {
            NSColor.separatorColor.setFill()
            CGRect(x: bounds.maxX - 1, y: bounds.midY - 9, width: 1, height: 17).fill()
        }
        if showCount {
            let icon = CGRect(x: title.maxX + 2, y: bounds.midY - 6, width: 13, height: 12)
            NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [.secondaryLabelColor]))?.draw(in: icon)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
            String(count).draw(at: CGPoint(x: icon.maxX + 2, y: icon.minY - 1), withAttributes: attributes)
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
