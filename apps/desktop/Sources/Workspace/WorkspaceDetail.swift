import AppKit

/// The detail header stays reachable even when the navigation column is hidden.
final class WorkspaceDetail: NSView {
    let body = NSView()
    let status = WorkspaceButton()
    private let title = NSTextField(labelWithString: "")
    private let sidebar = WorkspaceButton()
    private let star = WorkspaceButton()
    private let contents = WorkspaceButton()
    private let attach = WorkspaceButton()

    func install(in window: NSWindow, for owner: WorkspaceWindow) -> NSSplitViewItem {
        let split = NSSplitViewController()
        split.splitView.isVertical = true
        let left = NSViewController()
        left.view = owner.panel
        let item = NSSplitViewItem(sidebarWithViewController: left)
        item.minimumThickness = 180
        item.maximumThickness = 400
        item.preferredThicknessFraction = 0.235
        item.canCollapse = true
        item.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
        split.addSplitViewItem(item)

        func button(_ button: NSButton, _ symbol: String, _ label: String, _ action: Selector) {
            button.isBordered = false
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageOnly
            button.toolTip = label
            button.setAccessibilityLabel(label)
            button.target = owner
            button.action = action
            button.widthAnchor.constraint(equalToConstant: 25).isActive = true
            button.heightAnchor.constraint(equalToConstant: 26).isActive = true
        }
        button(sidebar, "sidebar.left", "사이드바 표시 전환 (⌃⌘S)", #selector(owner.toggleNavigation(_:)))
        button(star, "star", "바로가기에 추가", #selector(owner.toggleCurrentPin(_:)))
        button(contents, "list.bullet", "이 문서 목차 (⌥⌘T)", #selector(owner.toggleContents(_:)))
        button(attach, "paperclip", "파일 첨부", #selector(owner.attachFile(_:)))
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        title.lineBreakMode = .byTruncatingHead
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.isBordered = false
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.target = owner
        status.action = #selector(owner.saveWorkspace(_:))
        let bar = NSStackView(views: [sidebar, title, star, contents, status, owner.syncUI.button, attach])
        bar.distribution = .fill
        bar.spacing = 7
        let line = NSBox()
        line.boxType = .separator
        for view in [bar, line, body] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            bar.topAnchor.constraint(equalTo: topAnchor),
            bar.heightAnchor.constraint(equalToConstant: 42),
            line.topAnchor.constraint(equalTo: bar.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            body.topAnchor.constraint(equalTo: line.bottomAnchor),
            body.bottomAnchor.constraint(equalTo: bottomAnchor),
            body.leadingAnchor.constraint(equalTo: leadingAnchor),
            body.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        let right = NSViewController()
        right.view = self
        let editor = NSSplitViewItem(viewController: right)
        editor.minimumThickness = 320
        split.addSplitViewItem(editor)
        window.contentViewController = split
        return item
    }

    func show(path: String?, pinned: Bool, showingContents: Bool) {
        title.stringValue = path ?? "문서를 선택하세요"
        title.toolTip = title.stringValue
        star.isEnabled = path != nil
        star.image = NSImage(systemSymbolName: pinned ? "star.fill" : "star", accessibilityDescription: nil)
        star.contentTintColor = pinned ? .controlAccentColor : .secondaryLabelColor
        star.toolTip = pinned ? "바로가기에서 해제" : "바로가기에 추가"
        star.setAccessibilityLabel(star.toolTip)
        contents.isEnabled = path != nil
        contents.contentTintColor = showingContents ? .controlAccentColor : .secondaryLabelColor
        contents.toolTip = showingContents ? "폴더와 문서로 돌아가기 (⌥⌘T)" : "이 문서 목차 (⌥⌘T)"
        contents.setAccessibilityLabel(contents.toolTip)
        attach.isEnabled = path != nil
    }
}
