import AppKit

/// The editor and comments share the area between the window-wide tab and status bars.
final class WorkspaceDetail: NSView {
    let body = NSView()
    let status = WorkspaceStatusButton(.save)
    let presence = WorkspacePresence()
    let notice = NSTextField(labelWithString: "")
    private var subtitleObservation: NSKeyValueObservation?
    private weak var createDocument: WorkspaceButton?
    var canEdit = true {
        didSet { createDocument?.isHidden = !canEdit }
    }

    let comments = WorkspaceButton()
    private let unread = CommentBadge()
    private var editorEdge: NSLayoutConstraint?
    private var commentPane: CommentPanel?
    var showsCommentSidebar: Bool {
        guard let pane = commentPane else { return false }
        return !pane.isHidden && !pane.isPopup
    }

    func install(in window: NSWindow, for owner: WorkspaceWindow) -> NSSplitViewItem {
        let split = NSSplitViewController()
        split.splitView.isVertical = true

        comments.isBordered = false
        comments.image = NSImage(systemSymbolName: "bubble.left", accessibilityDescription: nil)
        comments.imagePosition = .imageOnly
        comments.toolTip = "댓글 보기"
        comments.setAccessibilityLabel(comments.toolTip)
        comments.target = owner
        comments.action = #selector(owner.toggleComments(_:))
        comments.addSubview(unread)
        presence.install(for: owner)
        body.translatesAutoresizingMaskIntoConstraints = false
        addSubview(body)
        let edge = body.trailingAnchor.constraint(equalTo: trailingAnchor)
        editorEdge = edge
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: topAnchor),
            body.bottomAnchor.constraint(equalTo: bottomAnchor),
            body.leadingAnchor.constraint(equalTo: leadingAnchor),
            edge
        ])
        let content = NSViewController()
        content.view = self
        let editor = NSSplitViewItem(viewController: content)
        editor.minimumThickness = 320
        split.addSplitViewItem(editor)

        let navigation = NSViewController()
        navigation.view = owner.panel
        let item = NSSplitViewItem(sidebarWithViewController: navigation)
        item.minimumThickness = 180
        item.maximumThickness = 400
        item.preferredThicknessFraction = 0.235
        item.canCollapse = true
        item.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
        split.addSplitViewItem(item)

        // Keep the icons reachable even when AppKit collapses the entire sidebar item.
        let root = NSViewController()
        root.addChild(split)
        root.view = NSView(frame: window.contentLayoutRect)
        let rail = owner.rail
        let strip = owner.paneView.tabBar
        strip.install(for: owner)
        let line = NSBox()
        line.boxType = .separator
        let footer = statusBar(for: owner, in: window)
        for view in [rail, split.view, strip, line, footer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.view.addSubview(view)
        }
        NSLayoutConstraint.activate([
            strip.topAnchor.constraint(equalTo: root.view.topAnchor),
            strip.leadingAnchor.constraint(equalTo: root.view.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: root.view.trailingAnchor),
            rail.trailingAnchor.constraint(equalTo: root.view.trailingAnchor),
            rail.topAnchor.constraint(equalTo: strip.bottomAnchor),
            rail.bottomAnchor.constraint(equalTo: line.topAnchor),
            rail.widthAnchor.constraint(equalToConstant: 48),
            split.view.leadingAnchor.constraint(equalTo: root.view.leadingAnchor),
            split.view.topAnchor.constraint(equalTo: rail.topAnchor),
            split.view.bottomAnchor.constraint(equalTo: rail.bottomAnchor),
            split.view.trailingAnchor.constraint(equalTo: rail.leadingAnchor),
            line.leadingAnchor.constraint(equalTo: root.view.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: root.view.trailingAnchor),
            footer.topAnchor.constraint(equalTo: line.bottomAnchor),
            footer.leadingAnchor.constraint(equalTo: root.view.leadingAnchor, constant: 12),
            footer.trailingAnchor.constraint(equalTo: root.view.trailingAnchor, constant: -10),
            footer.bottomAnchor.constraint(equalTo: root.view.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 22)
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
            footer.setViews([server, notice], in: .leading)
        } else {
            footer.setViews([notice], in: .leading)
        }
        footer.setViews([status, owner.syncUI.button], in: .trailing)
        footer.spacing = 3
        return footer
    }

    func updateComments(open: Int, unread count: Int) {
        let symbol = open == 0 && count == 0 ? "bubble.left" : "bubble.left.fill"
        comments.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        comments.contentTintColor = showsCommentSidebar ? .controlAccentColor : .secondaryLabelColor
        comments.toolTip = "댓글 \(open)개 · 읽지 않은 멘션과 답글 \(count)개"
        comments.setAccessibilityLabel(comments.toolTip)
        unread.update(count)
    }

    func displayComments(_ pane: CommentPanel) {
        // Keep the same input (including its selection and undo history) in both modes.
        if pane.superview == nil {
            commentPane = pane
            addSubview(pane)
        }
        updateEditorWidth()
        needsLayout = true
        window?.contentView?.layoutSubtreeIfNeeded()
    }

    override func layout() {
        super.layout()
        guard showsCommentSidebar, let pane = commentPane else { return }
        let width = min(bounds.width, CommentPanel.width)
        pane.frame = NSRect(x: bounds.maxX - width, y: body.frame.minY, width: width, height: body.frame.height)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateEditorWidth()
    }

    var paneMinimumWidth: CGFloat = 300 {
        didSet { if paneMinimumWidth != oldValue { updateEditorWidth() } }
    }

    private func updateEditorWidth() {
        // Overlay the panel in compact windows so the text view keeps its minimum width.
        let reserve = showsCommentSidebar && bounds.width >= CommentPanel.width + paneMinimumWidth
        editorEdge?.constant = reserve ? -CommentPanel.width : 0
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
