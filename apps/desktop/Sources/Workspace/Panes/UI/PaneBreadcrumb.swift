import AppKit

/// Each pane follows its own focused branch, independently of the insertion point.
final class PaneBreadcrumb: NSView {
    private struct Part: Equatable {
        let target: SidebarTarget
        let name: String
    }

    private let pane: UUID
    private weak var host: WorkspacePaneView?
    private let current: NSTextField
    private let font = NSFont.r6Font(ofSize: 13)
    private var compact: Bool { bounds.width < 132 }
    private var gap: CGFloat { compact ? 6 : 12 }
    private var parts = [Part]()
    private var widths = [CGFloat]()
    private var links = [WorkspaceButton]()
    private var collapsedParts = [Part]()
    let root = PaneButton("smallcircle.filled.circle", "문서 전체 보기") {}
    // Leave a drag target even when the document root has no visible path.
    var reservedWidth: CGFloat { root.isHidden && current.stringValue.isEmpty ? 48 : 120 }
    override var isFlipped: Bool { true }

    init(_ pane: UUID, in host: WorkspacePaneView, current: NSTextField) {
        self.pane = pane
        self.host = host
        self.current = current
        super.init(frame: .zero)
        clipsToBounds = true
        root.isHidden = true
        root.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        root.onPress = { [weak self] in
            guard let self, let target = parts.first?.target else { return }
            self.host?.owner?.performPaneAction(.ancestor(self.pane, target))
        }
        addSubview(root)
        current.font = .r6Font(ofSize: 13, weight: .semibold)
        current.textColor = .padoInk
        addSubview(current)
    }

    required init?(coder: NSCoder) { nil }

    func update(in owner: WorkspaceWindow, star: PaneButton) -> String? {
        guard let tab = owner.paneLayout.group(pane)?.active, let content = owner.panes.contents[tab] else { return nil }
        let document = content.session.id
        let name = content.space.names[document] ?? "제목 없음"
        var path = [Part(target: .document(document), name: name)]
        for row in content.editor.focusedPath {
            path.append(Part(target: .branch(row.id), name: String(row.navigationTitle.prefix(120))))
        }
        guard let last = path.last else { return nil }
        let focused = path.count > 1
        let pinned = content.space.navigation.pins.contains(last.target)
        let action = pinned ? "즐겨찾기에서 제거" : "즐겨찾기에 추가"
        let help = last.name + (focused ? " 가지를 " : " 문서를 ") + action
        if star.toolTip != help {
            star.show(pinned ? "star.fill" : "star", help)
            star.contentTintColor = pinned ? .controlAccentColor : .secondaryLabelColor
        }
        let failed = content.space.saves.failures[document] != nil
        let warning = failed ? "저장 실패 · " : ""
        var title = focused ? warning + last.name : (failed ? "저장 실패" : "")
        let completed = content.editor.focusHasCompletedAncestor ? " · 상위 항목 완료" : ""
        title += completed
        #if !R6_RELEASE
        if title.isEmpty, let heading = content.space.store.findExampleTitles?[document] { title = heading }
        #endif
        guard parts != path || current.stringValue != title else { return current.toolTip }
        let previousWidth = reservedWidth
        parts = path
        root.isHidden = !focused
        root.toolTip = name + " 전체 보기"
        root.setAccessibilityLabel(root.toolTip)
        current.stringValue = title
        if previousWidth != reservedWidth { superview?.needsLayout = true }
        current.toolTip = warning + path.map(\.name).joined(separator: " › ") + completed
        widths = path.dropFirst().dropLast().map {
            ceil(($0.name as NSString).size(withAttributes: [.font: font]).width) + 10
        }
        needsLayout = true
        return current.toolTip
    }

    override func layout() {
        super.layout()
        guard bounds.height >= 4 else { return }
        // The document root stays over the top-level bullet even when ancestors collapse.
        root.frame = CGRect(x: 0, y: 0, width: 26, height: bounds.height)
        var x = root.isHidden ? 0 : root.frame.maxX + gap
        let ancestors = parts.dropFirst().dropLast()
        assert(ancestors.count == widths.count)
        let available = max(0, bounds.width - x)
        let titleWidth = ceil(current.intrinsicContentSize.width) + 12
        let full = widths.reduce(titleWidth) { $0 + $1 + gap }
        var count = 0
        collapsedParts.removeAll(keepingCapacity: true)

        func place(_ part: Part?, width: CGFloat) {
            if count == links.count {
                let link = WorkspaceButton(frame: .zero)
                link.target = self
                link.font = font
                link.isBordered = false
                link.lineBreakMode = .byTruncatingTail
                addSubview(link)
                links.append(link)
            }
            let link = links[count]
            count += 1
            link.isHidden = false
            link.frame = CGRect(x: x, y: 0, width: max(0, width), height: bounds.height)
            link.title = part?.name ?? "…"
            link.contentTintColor = .secondaryLabelColor
            link.action = part == nil ? #selector(openMenu(_:)) : #selector(visit(_:))
            link.cell?.representedObject = part?.target
            link.toolTip = part.map { $0.name + " 가지로 이동" } ?? "숨긴 상위 경로"
            link.setAccessibilityLabel(link.toolTip)
            x = link.frame.maxX + (compact && part == nil ? 0 : gap)
        }

        if full <= available {
            for (part, width) in zip(ancestors, widths) { place(part, width: width) }
        } else if let parent = ancestors.last, let parentWidth = widths.last {
            // Keep the immediate parent one click away, even at the minimum pane width.
            if widths.count > 1 {
                collapsedParts = Array(ancestors.dropLast())
                // The ellipsis separates the root and parent on its own in a narrow header.
                if compact { x = root.frame.maxX }
                place(nil, width: compact ? 18 : 24)
            }
            let remaining = max(0, bounds.width - x - gap)
            let width = min(parentWidth, max(remaining / 2, remaining - titleWidth))
            place(parent, width: floor(width))
        }
        for link in links.dropFirst(count) { link.isHidden = true }
        let titleX = root.isHidden ? 0 : x + (compact ? 0 : 3)
        current.frame = CGRect(x: titleX, y: (bounds.height - 16) / 2,
                               width: max(0, bounds.width - titleX), height: 18)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 16),
                                                         .foregroundColor: NSColor.padoSecondary]
        func separator(after link: NSButton) {
            if compact && !collapsedParts.isEmpty && (link === root || link === links.first) { return }
            let x = link.frame.maxX + (compact ? 0 : 3)
            ("›" as NSString).draw(at: CGPoint(x: x, y: bounds.midY - 10),
                                   withAttributes: attributes)
        }
        if !root.isHidden { separator(after: root) }
        for link in links where !link.isHidden { separator(after: link) }
    }

    @objc private func visit(_ sender: NSButton) {
        guard let target = sender.cell?.representedObject as? SidebarTarget else { return }
        host?.owner?.performPaneAction(.ancestor(pane, target))
    }

    func ancestorMenu() -> NSMenu {
        let menu = NSMenu.r6Menu()
        for part in collapsedParts {
            let item = menu.addItem(withTitle: part.name, action: #selector(WorkspacePaneView.runMenuAction(_:)),
                                    keyEquivalent: "")
            item.target = host
            item.representedObject = PaneAction.ancestor(pane, part.target)
        }
        return menu
    }

    @objc private func openMenu(_ sender: NSButton) {
        ancestorMenu().popUp(positioning: nil, at: CGPoint(x: sender.frame.minX, y: bounds.maxY), in: self)
    }
}
