import AppKit

private final class CommentStack: NSStackView {
    override var isFlipped: Bool { true }
}

final class CommentPanel: NSView {
    static let minimumWidth: CGFloat = 180
    static let regularWidth: CGFloat = 250
    static let width: CGFloat = 334
    var quote: CommentQuote?
    var findHit: FindHit?
    weak var matchedRow: NSView?

    func scrollToFindHit() {
        guard let matchedRow else { return }
        layoutSubtreeIfNeeded()
        matchedRow.scrollToVisible(matchedRow.bounds)
    }
    let composer = CommentComposer()
    let back = WorkspaceButton()
    let expand = WorkspaceButton()
    let close = WorkspaceButton()
    let resolve = WorkspaceButton()
    let retry = WorkspaceButton()
    var inboxMessage: String?
    var showsResolved = false
    private var listing = false
    private let heading = NSTextField(labelWithString: "")
    private let scroll = AppScrollView(frame: NSRect(x: 0, y: 0, width: CommentPanel.width, height: 1))
    private let list = CommentStack()
    private let warning = NSTextField(labelWithString: "")
    private let divider = NSBox()
    var onRead: (() -> Void)?
    var onShowMore: (() -> Void)?
    var onPopupHeightChange: (() -> Void)?
    var isPopup = false {
        didSet {
            guard isPopup != oldValue else { return }
            lastPopupHeight = nil
            lastCompactHeight = nil
            composer.isPopup = isPopup
            expand.isHidden = !isPopup
            clipsToBounds = !isPopup
            shadow = isPopup ? NSShadow() : nil
            layer?.shadowOpacity = isPopup ? 0.19 : 0
            layer?.shadowRadius = 10
            layer?.shadowOffset = CGSize(width: 0, height: -3)
            heading.font = .r6Font(ofSize: isPopup ? 13 : 15, weight: .semibold)
            heading.textColor = isPopup ? .secondaryLabelColor : .labelColor
            list.edgeInsets = listInsets
            setAccessibilityLabel(isPopup ? "댓글 팝업" : "댓글 패널")
            needsLayout = true
            needsDisplay = true
        }
    }
    private(set) var limit = 40
    private var previousCount = 0
    private var readingDistance: CGFloat?
    private var updating = false
    private var lastPopupHeight: CGFloat?
    private var lastCompactHeight: CGFloat?
    private var listInsets: NSEdgeInsets {
        let margin: CGFloat = isPopup ? 16 : 12
        return NSEdgeInsets(top: isPopup ? 6 : 14, left: margin, bottom: 14, right: margin)
    }
    private var headerHeight: CGFloat { isPopup ? 36 : 34 }
    var readingPosition: CGFloat { scroll.contentView.bounds.minY }

    func restorePosition(_ position: CGFloat) {
        layoutSubtreeIfNeeded()
        scrollMessages(to: position)
    }

    private var warningHeight: CGFloat { warning.isHidden ? 0 : 32 }
    private var bottomInset: CGFloat { isPopup || bounds.height < 260 ? 8 : 14 }
    var preferredPopupHeight: CGFloat {
        let messages = scroll.isHidden ? 0 : list.bounds.height
        let input = composer.isHidden ? 0 : composer.preferredHeight + bottomInset
        return ceil(headerHeight + messages + warningHeight + input)
    }
    private var minimumMessages: CGFloat { scroll.isHidden ? 0 : min(40, list.bounds.height) }
    var compactPopupHeight: CGFloat? {
        guard isPopup, warning.isHidden, !composer.isHidden, let input = composer.compactPopupHeight else { return nil }
        return ceil(headerHeight + minimumMessages + input + bottomInset)
    }
    private var inputHeight: CGFloat {
        if isPopup, warning.isHidden, let compact = composer.compactPopupHeight,
           bounds.height < headerHeight + minimumMessages + composer.preferredHeight + bottomInset {
            let room = bounds.height - headerHeight - bottomInset - minimumMessages
            if room >= 68 { return room }
            return compact
        }
        return composer.preferredHeight
    }
    var atEnd: Bool { scroll.contentView.bounds.maxY >= list.bounds.height - 1 }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 500))
        wantsLayer = true
        clipsToBounds = true
        isHidden = true
        setAccessibilityLabel("댓글 패널")
        heading.font = .r6Font(ofSize: 15, weight: .semibold)
        divider.boxType = .separator
        warning.font = .r6Font(ofSize: 12)
        warning.textColor = .systemOrange
        warning.lineBreakMode = .byTruncatingTail
        warning.isHidden = true
        retry.isHidden = true
        expand.isHidden = true
        resolve.isBordered = false
        resolve.font = .r6Font(ofSize: 12, weight: .medium)
        resolve.imagePosition = .imageLeading
        for (button, symbol, title) in [(back, "chevron.left", "댓글 목록으로"),
                                        (expand, "sidebar.right", "댓글창에서 이어 보기"),
                                        (close, "xmark", "댓글 닫기"),
                                        (retry, "arrow.clockwise", "댓글 전송 다시 시도")] {
            button.isBordered = false
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageOnly
            button.toolTip = title
            button.setAccessibilityLabel(title)
            button.contentTintColor = .secondaryLabelColor
        }
        for item in [divider, heading, back, expand, close, resolve, scroll, warning, retry, composer] {
            addSubview(item)
        }
        composer.onHeightChange = { [weak self] in self?.updatePopupHeight() }
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 14
        list.edgeInsets = listInsets
        list.translatesAutoresizingMaskIntoConstraints = false
        let clip = scroll.contentView
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                               name: NSView.boundsDidChangeNotification, object: clip)
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            list.topAnchor.constraint(equalTo: clip.topAnchor),
            list.widthAnchor.constraint(equalTo: clip.widthAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    @objc private func scrolled() {
        if !updating && !isHidden && atEnd { onRead?() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        // Capture the reading position before a narrower window rewraps the messages.
        let resized = isPopup && !isHidden && newSize != frame.size
        let follow = resized && !updating && atEnd
        super.setFrameSize(newSize)
        guard resized else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, isPopup, !isHidden else { return }
            layoutSubtreeIfNeeded()
            updatePopupHeight()
            if follow { scrollMessages(to: nil) }
        }
    }

    private func updatePopupHeight() {
        guard isPopup, !isHidden else { return }
        let height = preferredPopupHeight
        guard lastPopupHeight != height || lastCompactHeight != compactPopupHeight else { return }
        lastPopupHeight = height
        lastCompactHeight = compactPopupHeight
        let follow = !updating && atEnd
        onPopupHeightChange?()
        layoutSubtreeIfNeeded()
        if follow { scrollMessages(to: nil) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isPopup else {
            NSColor.windowBackgroundColor.setFill()
            bounds.fill()
            return
        }
        NSColor.controlBackgroundColor.blended(withFraction: 0.05, of: .white)?.setFill()
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        card.fill()
        NSColor.separatorColor.setStroke()
        card.stroke()
    }

    private var messageLine: CGFloat { scroll.isHidden ? 0 : 20 }
    private var warningInTitle: Bool {
        !isPopup && !warning.isHidden && !composer.isHidden &&
            bounds.height < headerHeight + warningHeight + composer.compactPaneHeight + messageLine
    }

    private func layoutTitle(_ w: CGFloat, narrow: Bool) {
        let y: CGFloat = isPopup ? 5 : 4
        back.frame = NSRect(x: narrow ? 4 : 7, y: y, width: 26, height: 25)
        let margin: CGFloat = narrow ? 4 : (isPopup ? 8 : 12)
        close.frame = NSRect(x: w - margin - 26, y: y, width: 26, height: 25)
        expand.frame = NSRect(x: close.frame.minX - 28, y: y, width: 26, height: 25)
        resolve.imagePosition = narrow ? .imageOnly : .imageLeading
        let actionWidth = narrow ? 26 : resolve.fittingSize.width + 4
        let trailing = isPopup ? expand.frame.minX : close.frame.minX
        resolve.frame = NSRect(x: trailing - (narrow ? 2 : 8) - actionWidth, y: y, width: actionWidth, height: 25)
        let x: CGFloat = back.isHidden ? 16 : (narrow ? 32 : 38)
        let end = resolve.isHidden ? trailing : resolve.frame.minX
        heading.frame = NSRect(x: x, y: y + (isPopup ? 4 : 2), width: max(0, end - x - 4), height: 23)
        heading.isHidden = warningInTitle
        if warningInTitle {
            retry.frame = NSRect(x: end - 30, y: y, width: 26, height: 25)
            warning.frame = NSRect(x: x, y: y + 2, width: max(0, retry.frame.minX - x), height: 22)
        }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let narrow = !isPopup && w < Self.regularWidth
        layoutTitle(w, narrow: narrow)
        var bottom = bounds.height
        if !composer.isHidden {
            let inset: CGFloat = isPopup ? 6 : (narrow ? 8 : 14)
            let width = max(0, w - 2 * inset)
            let top = headerHeight + (warningInTitle ? 0 : warningHeight)
            let available = max(0, bottom - top - bottomInset - 6)
            let hint = composer.hintRowHeight(for: width)
            composer.fitSuggestions(in: available - hint)
            let height = isPopup ? inputHeight : composer.paneHeight(in: available, hint: hint)
            // Give up padding before the last visible line of the conversation.
            let minimum = top + min(messageLine, max(0, bottom - top - height))
            bottom -= height + bottomInset
            if !isPopup { bottom = max(minimum, bottom) }
            composer.frame = NSRect(x: inset, y: bottom, width: width, height: height)
            if !isPopup { bottom = max(minimum, bottom - 6) }
        }
        if !warning.isHidden && !warningInTitle {
            bottom -= warningHeight
            warning.frame = NSRect(x: 16, y: bottom + 4, width: w - 54, height: 22)
            retry.frame = NSRect(x: w - 38, y: bottom + 1, width: 26, height: 25)
        }
        divider.isHidden = headerHeight == 0 || (isPopup && (scroll.isHidden || composer.isHidden))
        divider.frame = isPopup ? NSRect(x: 14, y: bottom, width: w - 28, height: 1)
                               : NSRect(x: 0, y: headerHeight - 1, width: w, height: 1)
        let height = max(0, bottom - headerHeight)
        // A narrower panel can add lines to every reply. Wait for the stack to reflow before following it.
        let follow = !isPopup && !updating && !listing && atEnd &&
            (height < scroll.frame.height || w < scroll.frame.width)
        scroll.frame = NSRect(x: 0, y: headerHeight, width: w, height: height)
        if follow {
            scroll.layoutSubtreeIfNeeded()
            scrollMessages(to: nil)
        }
    }

    func show(_ title: String, listing: Bool = false, resolved: Bool?, canEdit: Bool,
              error: String?, content: [NSView], scrollToEnd: Bool = false, editing: Bool = false) {
        updating = true
        defer { updating = false }
        heading.stringValue = title
        heading.lineBreakMode = listing ? .byTruncatingHead : .byTruncatingTail
        self.listing = listing
        back.isHidden = listing || (isPopup && !editing)
        back.toolTip = editing ? "수정 취소" : "댓글 목록으로"
        back.setAccessibilityLabel(back.toolTip)
        resolve.isHidden = !canEdit || resolved == nil
        if let resolved {
            resolve.title = resolved ? " 다시 열기" : " 해결"
            resolve.toolTip = resolved ? "댓글 다시 열기" : "댓글 해결"
            resolve.setAccessibilityLabel(resolve.toolTip)
            resolve.image = NSImage(systemSymbolName: resolved ? "arrow.uturn.backward.circle" : "checkmark.circle",
                                    accessibilityDescription: nil)
            resolve.contentTintColor = resolved ? .controlAccentColor : .systemGreen
        }
        composer.isHidden = !canEdit || listing || resolved == true
        warning.isHidden = error == nil
        retry.isHidden = !canEdit || error == nil
        warning.stringValue = error ?? ""
        warning.toolTip = error
        let previous = scroll.contentView.bounds.origin
        let proposal = scrollToEnd ? CommentRows.newProposal(in: content, replacing: list.arrangedSubviews) : nil
        scroll.isHidden = content.isEmpty
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for row in content {
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor, constant: -listInsets.left * 2).isActive = true
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
        updatePopupHeight()
        if let readingDistance {
            scrollMessages(to: max(0, list.bounds.height - readingDistance))
            self.readingDistance = nil
        } else if let proposal {
            // Start a new review at its heading, even if only the buttons would fit at the end.
            let top = list.convert(proposal.bounds, from: proposal).minY
            scrollMessages(to: max(0, top - listInsets.top))
        } else {
            scrollMessages(to: scrollToEnd ? nil : previous.y)
        }
    }

    private func scrollMessages(to position: CGFloat?) {
        let end = max(0, list.bounds.height - scroll.contentSize.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(position ?? end, end)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func clearWarning() {
        retry.isHidden = true
        warning.isHidden = true
        warning.stringValue = ""
        warning.toolTip = nil
    }

    func startAtTop(limit restored: Int = 40) {
        assert(restored >= 40)
        limit = restored
        previousCount = 0
        scroll.contentView.scroll(to: .zero)
    }

    func prepareToExpand() {
        // The document panel inserts the quote above the conversation.
        readingDistance = atEnd ? nil : list.bounds.height - scroll.contentView.bounds.minY
    }

    func page(_ messages: [CommentMessage]) -> ArraySlice<CommentMessage> {
        // Don't evict earlier replies while someone is reading them.
        if !atEnd, previousCount > 0, previousCount < messages.count {
            let first = max(0, previousCount - limit)
            limit = max(limit, messages.count - first)
        }
        var target = inboxMessage
        if let hit = findHit, case .comment(_, let id) = hit.item.id.target { target = id }
        if let id = target, let index = messages.firstIndex(where: { $0.id == id }) {
            limit = max(limit, messages.count - index)
        }
        previousCount = messages.count
        return messages.suffix(limit)
    }

    func resolvedSection(count: Int) -> NSButton {
        let title = " 해결됨 " + String(count)
        let button = WorkspaceButton(title, target: self, action: #selector(toggleResolved))
        button.isBordered = false
        button.alignment = .left
        button.font = .r6Font(ofSize: 13, weight: .medium)
        button.image = NSImage(systemSymbolName: showsResolved ? "chevron.down" : "chevron.right",
                               accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.contentTintColor = .padoSecondary
        button.setAccessibilityLabel(title + (showsResolved ? " 접기" : " 펼치기"))
        return button
    }

    @objc private func toggleResolved() {
        showsResolved.toggle()
        onShowMore?()
    }

    func more(_ title: String) -> NSButton {
        WorkspaceButton(title, target: self, action: #selector(showMore))
    }

    @objc private func showMore() {
        let (next, overflow) = limit.addingReportingOverflow(40)
        guard !overflow else { return }
        limit = next
        onShowMore?()
    }
}
