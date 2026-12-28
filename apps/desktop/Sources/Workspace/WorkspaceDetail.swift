import AppKit

/// The editor fills its split item. Only inline popups appear above it.
final class WorkspaceDetail: NSView {
    let body = NSView()
    let findComment = FindCommentPreview()
    let status = WorkspaceStatusButton(.save)
    let presence = WorkspacePresence()
    let notice = NSTextField(labelWithString: "")
    private var subtitleObservation: NSKeyValueObservation?
    private weak var createDocument: WorkspaceButton?
    var canEdit = true {
        didSet { createDocument?.isHidden = !canEdit }
    }

    func install(in window: NSWindow, for owner: WorkspaceWindow) -> NSSplitViewItem {
        let split = NSSplitViewController()
        split.splitView.isVertical = true

        func sidebar(_ view: NSView) -> NSSplitViewItem {
            let navigation = NSViewController()
            navigation.view = view
            let item = NSSplitViewItem(sidebarWithViewController: navigation)
            item.minimumThickness = SidebarColumn.minimumWidth
            item.maximumThickness = 400
            item.preferredThicknessFraction = 0.235
            item.canCollapse = true
            item.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
            split.addSplitViewItem(item)
            return item
        }
        let left = sidebar(owner.dock.left)
        left.isCollapsed = true
        owner.dock.leftItem = left

        presence.install(for: owner)
        body.translatesAutoresizingMaskIntoConstraints = false
        addSubview(body)
        addSubview(findComment)
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: topAnchor),
            body.bottomAnchor.constraint(equalTo: findComment.topAnchor),
            findComment.bottomAnchor.constraint(equalTo: bottomAnchor),
            findComment.leadingAnchor.constraint(equalTo: leadingAnchor),
            findComment.trailingAnchor.constraint(equalTo: trailingAnchor),
            body.leadingAnchor.constraint(equalTo: leadingAnchor),
            body.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        let content = NSViewController()
        content.view = self
        let editor = NSSplitViewItem(viewController: content)
        editor.minimumThickness = 320
        split.addSplitViewItem(editor)

        let item = sidebar(owner.panel)
        let root = NSViewController()
        root.addChild(split)
        root.view = NSView(frame: window.contentLayoutRect)
        let strip = owner.paneView.toolbar
        strip.install(for: owner)
        let line = NSBox()
        line.boxType = .separator
        let footer = statusBar(for: owner, in: window)
        for view in [split.view, strip, line, footer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.view.addSubview(view)
        }
        NSLayoutConstraint.activate([
            strip.topAnchor.constraint(equalTo: root.view.topAnchor),
            strip.leadingAnchor.constraint(equalTo: root.view.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: root.view.trailingAnchor),
            split.view.leadingAnchor.constraint(equalTo: root.view.leadingAnchor),
            split.view.topAnchor.constraint(equalTo: strip.bottomAnchor),
            split.view.bottomAnchor.constraint(equalTo: line.topAnchor),
            split.view.trailingAnchor.constraint(equalTo: root.view.trailingAnchor),
            line.leadingAnchor.constraint(equalTo: root.view.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: root.view.trailingAnchor),
            footer.topAnchor.constraint(equalTo: line.bottomAnchor),
            footer.leadingAnchor.constraint(equalTo: root.view.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: root.view.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: root.view.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 28)
        ])
        window.contentViewController = root
        return item
    }

    private func statusBar(for owner: WorkspaceWindow, in window: NSWindow) -> NSStackView {
        status.target = owner
        status.action = #selector(owner.saveWorkspace(_:))
        status.isHidden = true
        notice.font = .r6Font(ofSize: NSFont.smallSystemFontSize)
        notice.textColor = .secondaryLabelColor
        notice.lineBreakMode = .byTruncatingTail
        notice.setContentHuggingPriority(.defaultLow, for: .horizontal)
        notice.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // Editor warnings still use the standard subtitle in standalone document windows.
        subtitleObservation = window.observe(\.subtitle, options: [.initial, .new]) { [weak self] window, _ in
            MainActor.assumeIsolated {
                self?.notice.stringValue = window.subtitle
                self?.notice.toolTip = window.subtitle.isEmpty ? nil : window.subtitle
            }
        }
        let footer = NSStackView()
        if SyncServer.current == .beta {
            let server = NSTextField.r6Label("베타 서버")
            server.font = .r6Font(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
            server.textColor = .systemOrange
            server.setContentCompressionResistancePriority(.required, for: .horizontal)
            footer.setViews([owner.rail.left, server, notice], in: .leading)
        } else {
            footer.setViews([owner.rail.left, notice], in: .leading)
        }
        footer.setViews([status, owner.syncUI.button, owner.rail.right], in: .trailing)
        for group in [owner.rail.left, owner.rail.right] {
            footer.setVisibilityPriority(.mustHold, for: group)
        }
        footer.spacing = 3
        return footer
    }

    func showEmpty(_ message: String, for owner: WorkspaceWindow) {
        let label = NSTextField(wrappingLabelWithString: message)
        label.font = .r6Font()
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        let button = WorkspaceButton("새 문서 만들기", target: owner,
                                     action: #selector(owner.newWorkspaceDocument(_:)))
        createDocument = button
        button.isHidden = !canEdit
        let hint = NSStackView(views: [label, button])
        hint.orientation = .vertical
        hint.spacing = 16
        hint.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(hint)
        NSLayoutConstraint.activate([hint.centerXAnchor.constraint(equalTo: body.centerXAnchor),
                                     hint.centerYAnchor.constraint(equalTo: body.centerYAnchor),
                                     hint.widthAnchor.constraint(lessThanOrEqualTo: body.widthAnchor, constant: -32)])
    }
}
