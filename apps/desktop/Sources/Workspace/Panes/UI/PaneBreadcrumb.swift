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
    private let gap: CGFloat = 12
    private var parts = [Part]()
    private var widths = [CGFloat]()
    private var links = [WorkspaceButton]()
    private var collapsedParts = [Part]()
    let star = PaneButton("star", "즐겨찾기에 추가") {}
    override var isFlipped: Bool { true }

    init(_ pane: UUID, in host: WorkspacePaneView, current: NSTextField) {
        self.pane = pane
        self.host = host
        self.current = current
        super.init(frame: .zero)
        clipsToBounds = true
        star.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        star.onPress = { [weak self] in
            guard let self, let target = parts.last?.target else { return }
            self.host?.owner?.performPaneAction(.favorite(self.pane, target))
        }
        addSubview(star)
        current.font = .r6Font(ofSize: 13, weight: .semibold)
        current.textColor = .padoInk
        addSubview(current)
    }

    required init?(coder: NSCoder) { nil }

    func update(in owner: WorkspaceWindow) -> String? {
        guard let tab = owner.paneLayout.group(pane)?.active, let content = owner.panes.contents[tab] else { return nil }
        let document = content.session.id
        var path = [Part(target: .document(document), name: content.space.names[document] ?? "제목 없음")]
        for row in content.editor.focusedPath {
            path.append(Part(target: .branch(row.id), name: String(row.navigationTitle.prefix(120))))
        }
        guard let last = path.last else { return nil }
        let pinned = content.space.navigation.pins.contains(last.target)
        let kind = path.count == 1 ? " 문서를 " : " 가지를 "
        let action = pinned ? "즐겨찾기에서 제거" : "즐겨찾기에 추가"
        let help = last.name + kind + action
        if star.toolTip != help {
            star.show(pinned ? "star.fill" : "star", help)
            star.contentTintColor = pinned ? .controlAccentColor : .secondaryLabelColor
        }
        let warning = content.space.saves.failures[document] == nil ? "" : "저장 실패 · "
        let title = warning + last.name
        guard parts != path || current.stringValue != title else { return current.toolTip }
        parts = path
        current.stringValue = title
        current.toolTip = warning + path.map(\.name).joined(separator: " › ")
        widths = path.dropLast().map { ceil(($0.name as NSString).size(withAttributes: [.font: font]).width) + 10 }
        needsLayout = true
        return current.toolTip
    }

    override func layout() {
        super.layout()
        guard bounds.height >= 4 else { return }
        // Center the star over a top-level bullet and align the first label with the row text.
        star.frame = CGRect(x: 0, y: 2, width: 26, height: bounds.height - 4)
        var x = star.frame.maxX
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
            link.frame = CGRect(x: x, y: 2, width: max(0, width), height: bounds.height - 4)
            link.title = part?.name ?? "…"
            link.contentTintColor = .secondaryLabelColor
            link.action = part == nil ? #selector(openMenu(_:)) : #selector(visit(_:))
            link.cell?.representedObject = part?.target
            if let part {
                let action = part.target == parts.first?.target ? " 전체 보기" : " 가지로 이동"
                link.toolTip = part.name + action
            } else {
                link.toolTip = "숨긴 상위 경로"
            }
            link.setAccessibilityLabel(link.toolTip)
            x = link.frame.maxX + gap
        }

        if full <= available {
            for (part, width) in zip(parts, widths) { place(part, width: width) }
        } else if let parentWidth = widths.last {
            // Keep the immediate parent one click away, even at the minimum pane width.
            if widths.count > 1 {
                let overflow: CGFloat = 24
                let rootWidth = widths[0]
                let compact = rootWidth + overflow + parentWidth + titleWidth + 3 * gap
                let keepRoot = widths.count > 2 && compact <= available
                if keepRoot { place(parts[0], width: rootWidth) }
                collapsedParts = Array(parts.dropLast(2).dropFirst(keepRoot ? 1 : 0))
                place(nil, width: overflow)
            }
            let remaining = max(0, bounds.width - x - gap)
            let width = min(parentWidth, max(remaining / 2, remaining - titleWidth))
            place(parts[widths.count - 1], width: floor(width))
        }
        for link in links.dropFirst(count) { link.isHidden = true }
        current.frame = CGRect(x: x + 3, y: (bounds.height - 16) / 2,
                               width: max(0, bounds.width - x - 3), height: 18)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 16),
                                                         .foregroundColor: NSColor.padoSecondary]
        for link in links where !link.isHidden {
            ("›" as NSString).draw(at: CGPoint(x: link.frame.maxX + 3, y: bounds.midY - 10),
                                   withAttributes: attributes)
        }
    }

    @objc private func visit(_ sender: NSButton) {
        guard let target = sender.cell?.representedObject as? SidebarTarget else { return }
        host?.owner?.performPaneAction(.ancestor(pane, target))
    }

    func ancestorMenu() -> NSMenu {
        let menu = NSMenu.r6Menu()
        for part in collapsedParts {
            let name = part.name + (part.target == parts.first?.target ? " 전체" : "")
            let item = menu.addItem(withTitle: name, action: #selector(WorkspacePaneView.runMenuAction(_:)),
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
