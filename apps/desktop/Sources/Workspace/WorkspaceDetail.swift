import AppKit

/// The detail header stays reachable even when the navigation column is hidden.
final class WorkspaceDetail: NSView {
    let body = NSView()
    let status = WorkspaceButton()
    let presence = WorkspacePresence()
    private let title = NSTextField(labelWithString: "")
    private let star = WorkspaceButton()
    private let attach = WorkspaceButton()
    private weak var createDocument: WorkspaceButton?
    var canEdit = true {
        didSet {
            attach.isEnabled = canEdit && star.isEnabled
            createDocument?.isHidden = !canEdit
        }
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
        button(star, "star", "바로가기에 추가", #selector(owner.toggleCurrentPin(_:)))
        button(attach, "paperclip", "파일 첨부", #selector(owner.attachFile(_:)))
        button(comments, "bubble.left", "댓글 보기", #selector(owner.toggleComments(_:)))
        comments.addSubview(unread)
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        title.lineBreakMode = .byTruncatingHead
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let minimumTitle = title.widthAnchor.constraint(greaterThanOrEqualToConstant: 64)
        minimumTitle.priority = .init(rawValue: 410)
        minimumTitle.isActive = true
        status.isBordered = false
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.init(rawValue: 400), for: .horizontal)
        status.widthAnchor.constraint(greaterThanOrEqualToConstant: 33).isActive = true
        status.target = owner
        status.action = #selector(owner.saveWorkspace(_:))
        presence.install(for: owner)
        let bar = NSStackView(views: [title, star, status, owner.syncUI.button, comments, attach,
                                     presence.avatars, presence.share])
        bar.distribution = .fill
        bar.spacing = 7
        bar.setClippingResistancePriority(.init(rawValue: 450), for: .horizontal)
        bar.setVisibilityPriority(.detachOnlyIfNecessary, for: star)
        bar.setVisibilityPriority(.detachOnlyIfNecessary, for: attach)
        let line = NSBox()
        line.boxType = .separator
        for view in [bar, line, body] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let edge = body.trailingAnchor.constraint(equalTo: trailingAnchor)
        editorEdge = edge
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
            edge
        ])
        let right = NSViewController()
        right.view = self
        let editor = NSSplitViewItem(viewController: right)
        editor.minimumThickness = 320
        split.addSplitViewItem(editor)
        // Keep the icons reachable even when AppKit collapses the entire sidebar item.
        let root = NSViewController()
        root.addChild(split)
        root.view = NSView(frame: window.contentLayoutRect)
        let rail = owner.rail
        for view in [rail, split.view] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.view.addSubview(view)
        }
        NSLayoutConstraint.activate([
            rail.leadingAnchor.constraint(equalTo: root.view.leadingAnchor),
            rail.topAnchor.constraint(equalTo: root.view.topAnchor),
            rail.bottomAnchor.constraint(equalTo: root.view.bottomAnchor),
            rail.widthAnchor.constraint(equalToConstant: 48),
            split.view.leadingAnchor.constraint(equalTo: rail.trailingAnchor),
            split.view.topAnchor.constraint(equalTo: root.view.topAnchor),
            split.view.bottomAnchor.constraint(equalTo: root.view.bottomAnchor),
            split.view.trailingAnchor.constraint(equalTo: root.view.trailingAnchor)
        ])
        window.contentViewController = root
        return item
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
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        let button = WorkspaceButton(title: "새 문서 만들기", target: owner,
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

    func show(path: String?, pinned: Bool) {
        title.stringValue = path ?? "문서를 선택하세요"
        title.toolTip = title.stringValue
        star.isEnabled = path != nil
        star.image = NSImage(systemSymbolName: pinned ? "star.fill" : "star", accessibilityDescription: nil)
        star.contentTintColor = pinned ? .controlAccentColor : .secondaryLabelColor
        star.toolTip = pinned ? "바로가기에서 해제" : "바로가기에 추가"
        star.setAccessibilityLabel(star.toolTip)
        attach.isEnabled = path != nil && canEdit
    }
}
