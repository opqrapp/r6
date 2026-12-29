import AppKit

/// The document column owns its tab strip and status bar.
final class WorkspaceDetail: NSView {
    private static let ruleHeight: CGFloat = 1
    private static let accountSize: CGFloat = 34
    private static let accountInset: CGFloat = 5
    private let footer = NSStackView()
    let account = WorkspaceAccountButton()
    let body = NSView()
    let findComment = FindCommentPreview()
    let status = WorkspaceStatusButton(.save)
    let updateButton = WorkspaceUpdateButton()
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

        func sidebar(_ side: SidebarSide) -> NSSplitViewItem {
            let navigation = NSViewController()
            let inset = SidebarIconStrip.height + Self.ruleHeight
            navigation.view = SidebarContainer(owner.dock.column(side), bottomInset: inset)
            let item = NSSplitViewItem(sidebarWithViewController: navigation)
            item.minimumThickness = SidebarColumn.minimumWidth
            item.maximumThickness = 400
            item.preferredThicknessFraction = 0.235
            item.canCollapse = true
            item.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
            split.addSplitViewItem(item)
            return item
        }
        let left = sidebar(.left)
        left.isCollapsed = true
        owner.dock.leftItem = left

        let content = NSViewController()
        content.view = NSView(frame: window.contentLayoutRect)
        installDocument(in: content.view, window: window, owner: owner)
        let editor = NSSplitViewItem(viewController: content)
        editor.minimumThickness = 320
        split.addSplitViewItem(editor)

        let item = sidebar(.right)
        let root = NSViewController()
        root.addChild(split)
        root.view = NSView(frame: window.contentLayoutRect)
        // The icons keep their window positions even when their sidebar collapses.
        let rail = owner.rail
        for view in [split.view, rail.left, rail.right, account] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.view.addSubview(view)
        }
        account.install(for: owner)
        NSLayoutConstraint.activate([
            split.view.leadingAnchor.constraint(equalTo: root.view.leadingAnchor),
            split.view.trailingAnchor.constraint(equalTo: root.view.trailingAnchor),
            split.view.topAnchor.constraint(equalTo: root.view.topAnchor),
            split.view.bottomAnchor.constraint(equalTo: root.view.bottomAnchor),
            account.trailingAnchor.constraint(equalTo: root.view.trailingAnchor, constant: -Self.accountInset),
            account.centerYAnchor.constraint(equalTo: root.view.topAnchor, constant: WorkspaceTitlebar.height / 2),
            account.widthAnchor.constraint(equalToConstant: Self.accountSize),
            account.heightAnchor.constraint(equalToConstant: Self.accountSize),
            rail.left.leadingAnchor.constraint(equalTo: root.view.leadingAnchor),
            rail.right.trailingAnchor.constraint(equalTo: root.view.trailingAnchor),
            rail.left.bottomAnchor.constraint(equalTo: root.view.bottomAnchor),
            rail.right.bottomAnchor.constraint(equalTo: root.view.bottomAnchor),
            rail.left.heightAnchor.constraint(equalToConstant: SidebarIconStrip.height),
            rail.right.heightAnchor.constraint(equalToConstant: SidebarIconStrip.height)
        ])
        window.contentViewController = root
        return item
    }

    private func installDocument(in column: NSView, window: NSWindow, owner: WorkspaceWindow) {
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

        let strip = owner.paneView.toolbar
        strip.install(for: owner)
        let line = NSBox()
        line.boxType = .separator
        configureStatusBar(for: owner, in: window)
        for view in [strip, self, line, footer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            column.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: column.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: column.trailingAnchor)
            ])
        }
        NSLayoutConstraint.activate([
            strip.topAnchor.constraint(equalTo: column.topAnchor),
            topAnchor.constraint(equalTo: strip.bottomAnchor),
            bottomAnchor.constraint(equalTo: line.topAnchor),
            line.heightAnchor.constraint(equalToConstant: Self.ruleHeight),
            footer.topAnchor.constraint(equalTo: line.bottomAnchor),
            footer.bottomAnchor.constraint(equalTo: column.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: SidebarIconStrip.height)
        ])
    }

    func updateSidebarInsets(for owner: WorkspaceWindow) {
        let leftClosed = owner.sidebarModes(.left).isEmpty
        let rightClosed = owner.sidebarModes(.right).isEmpty
        let left = leftClosed ? owner.rail.left.intrinsicContentSize.width : 0
        let right = rightClosed ? owner.rail.right.intrinsicContentSize.width : 0
        footer.edgeInsets = NSEdgeInsets(top: 0, left: left + 6, bottom: 0, right: right + 6)
        let accountSpace = rightClosed ? Self.accountInset + Self.accountSize : 0
        owner.paneView.toolbar.updateSidebarInsets(accountSpace: accountSpace)
    }

    private func configureStatusBar(for owner: WorkspaceWindow, in window: NSWindow) {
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
        if SyncServer.current == .beta {
            let server = NSTextField.r6Label("베타 서버")
            server.font = .r6Font(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
            server.textColor = .systemOrange
            server.setContentCompressionResistancePriority(.required, for: .horizontal)
            footer.setViews([server, notice], in: .leading)
        } else {
            footer.setViews([notice], in: .leading)
        }
        footer.setViews([updateButton, status, owner.syncUI.button], in: .trailing)
        footer.spacing = 3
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

/// Only the middle of a sidebar accepts panel drops. Its background fills the split item.
private final class SidebarContainer: NSView {
    init(_ column: SidebarColumn, bottomInset: CGFloat) {
        super.init(frame: column.frame)
        let title = WorkspaceTitlebar()
        for view in [title, column] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: topAnchor),
            title.leadingAnchor.constraint(equalTo: leadingAnchor),
            title.trailingAnchor.constraint(equalTo: trailingAnchor),
            title.heightAnchor.constraint(equalToConstant: WorkspaceTitlebar.height),
            column.topAnchor.constraint(equalTo: title.bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -bottomInset)
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.padoSidebar.setFill()
        bounds.fill()
    }
}
