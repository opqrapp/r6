import AppKit

final class CommentPanel: NSView {
    static let minimumWidth: CGFloat = 180
    static let regularWidth: CGFloat = 250
    static let width: CGFloat = 334
    var quote: CommentQuote?
    var quotes = [CommentQuote]()
    var findHit: FindHit?
    weak var matchedRow: NSView?

    func scrollToFindHit() {
        guard let matchedRow else { return }
        layoutSubtreeIfNeeded()
        matchedRow.scrollToVisible(matchedRow.bounds)
    }
    let composer = CommentComposer()
    let back = WorkspaceButton()
    let expand = CommentHoverButton()
    let close = WorkspaceButton()
    let resolve = CommentHoverButton()
    let retry = WorkspaceButton()
    var inboxMessage: String?
    var showsResolved = false
    private var listing = false
    private var editing = false
    var showsPopupQuote = false
    weak var selectedRow: NSView?
    var inlineReply: NSView { list.reply }
    private var useInline: Bool {
        list.hasReply && !isPopup && !composer.isHidden && warning.isHidden && bounds.height >= 210
    }
    private let heading = NSTextField(labelWithString: "")
    private let scroll = AppScrollView(frame: NSRect(x: 0, y: 0, width: CommentPanel.width, height: 1))
    let list = CommentStack()
    private let warning = NSTextField(labelWithString: "")
    private let divider = NSBox()
    var onRead: (() -> Void)?
    var onCollapseResolved: (() -> Void)?
    var onShowMore: (() -> Void)?
    var onPopupHeightChange: (() -> Void)?
    var isPopup = false {
        didSet {
            guard isPopup != oldValue else { return }
            if isPopup { endReading() }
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
            setAccessibilityLabel(isPopup ? "댓글 팝업" : "토의 패널")
            needsLayout = true
            needsDisplay = true
        }
    }
    var pages = CommentPages()
    private var updating = false
    private var lastPopupHeight: CGFloat?
    private var lastCompactHeight: CGFloat?
    private var listInsets: NSEdgeInsets {
        let margin: CGFloat = isPopup ? 16 : 12
        return NSEdgeInsets(top: 10, left: margin, bottom: isPopup ? 6 : 14, right: margin)
    }
    private var headerHeight: CGFloat { isPopup && !editing && composer.agent == nil ? 0 : 34 }
    var readingPosition: CGFloat { scroll.contentView.bounds.minY }

    func restorePosition(_ position: CGFloat) {
        layoutSubtreeIfNeeded()
        scrollMessages(to: position)
    }

    private var warningHeight: CGFloat { warning.isHidden ? 0 : 32 }
    private var bottomInset: CGFloat {
        if isPopup { return scroll.isHidden ? 0 : 6 }
        return bounds.height < 260 ? 8 : 14
    }
    var preferredPopupHeight: CGFloat {
        let messages = scroll.isHidden ? 0 : list.bounds.height
        let input = composer.isHidden ? 0 : composer.preferredHeight + bottomInset
        return ceil(headerHeight + messages + warningHeight + input)
    }
    private var minimumMessages: CGFloat { scroll.isHidden ? 0 : min(40, list.bounds.height) }
    func promptHeight(for width: CGFloat) -> CGFloat {
        ceil(headerHeight + warningHeight + composer.preferredHeight(for: width))
    }

    var compactPopupHeight: CGFloat? {
        if isPopup && composer.agent != nil { return headerHeight + warningHeight + composer.compactPaneHeight }
        guard isPopup, warning.isHidden, !composer.isHidden, let input = composer.compactPopupHeight else { return nil }
        return ceil(headerHeight + minimumMessages + input + bottomInset)
    }
    private var inputHeight: CGFloat {
        if composer.agent != nil {
            // Keep the header and any error in place while a long instruction scrolls inside its field.
            return max(0, bounds.height - headerHeight - warningHeight)
        }
        if isPopup, warning.isHidden, let compact = composer.compactPopupHeight,
           bounds.height < headerHeight + minimumMessages + composer.preferredHeight + bottomInset {
            let room = bounds.height - headerHeight - bottomInset - minimumMessages
            if room >= 68 { return room }
            return compact
        }
        return composer.preferredHeight
    }
    var atEnd: Bool {
        if useInline {
            let reply = list.convert(inlineReply.bounds, from: inlineReply)
            return scroll.contentView.bounds.intersects(reply)
        }
        return scroll.contentView.bounds.maxY >= list.bounds.height - 1
    }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 500))
        wantsLayer = true
        clipsToBounds = true
        isHidden = true
        setAccessibilityLabel("토의 패널")
        heading.font = .r6Font(ofSize: 15, weight: .semibold)
        divider.boxType = .separator
        warning.font = .r6Font(ofSize: 12)
        warning.textColor = .systemOrange
        warning.lineBreakMode = .byTruncatingTail
        warning.isHidden = true
        retry.isHidden = true
        expand.isHidden = true
        configureHeader()
        for item in [scroll, divider, heading, back, expand, close, resolve, warning, retry, composer] {
            addSubview(item)
        }
        composer.onHeightChange = { [weak self] in
            guard let self else { return }
            needsLayout = true
            updatePopupHeight()
            if useInline && window?.firstResponder === composer.input {
                DispatchQueue.main.async { [weak self] in self?.scrollToReply() }
            }
        }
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
        if isPopup && !editing { popupActions() }
        guard !updating && !isHidden else { return }
        list.scheduleSave(self)
        if atEnd { onRead?() }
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

    private func popupActions() {
        // Only overlay the unused end of the first byline, never the text of a reply.
        let top = readingPosition <= 1 && !scroll.isHidden
        expand.isHidden = !top
        resolve.isHidden = !top || composer.isHidden
    }

    private func layoutTitle(_ width: CGFloat) {
        if isPopup && !editing { popupActions() }
        else { expand.isHidden = !isPopup }
        let (x, end) = placeHeader(heading, width: width)
        heading.isHidden = headerHeight == 0 || warningInTitle
        if warningInTitle {
            retry.frame = NSRect(x: end - 30, y: 5, width: 26, height: 25)
            warning.frame = NSRect(x: x, y: 7, width: max(0, retry.frame.minX - x), height: 22)
        }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let narrow = !isPopup && w < Self.regularWidth
        layoutTitle(w)
        var bottom = bounds.height
        let inline = useInline
        if inline { composer.fitSuggestions(in: max(0, bounds.height - headerHeight - 12)) }
        list.place(composer, in: self, inline: inline)
        if !composer.isHidden && !inline {
            composer.autoresizingMask = []
            let inset: CGFloat = isPopup ? (scroll.isHidden ? 0 : 10) : (narrow ? 8 : 14)
            let width = max(0, w - 2 * inset)
            let top = headerHeight + (warningInTitle ? 0 : warningHeight)
            let available = max(0, bottom - top - max(bottomInset + 6, messageLine))
            let hint = composer.hintRowHeight(for: width)
            composer.fitSuggestions(in: available - hint)
            let height = isPopup ? inputHeight : composer.paneHeight(in: available, hint: hint, width: width)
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
            if inline { inlineReply.scrollToVisible(inlineReply.bounds) }
            else { scrollMessages(to: nil) }
        }
    }

    func show(_ title: String, listing: Bool = false, resolved: Bool?, canEdit: Bool,
              error: String?, content: [NSView], scrollToEnd: Bool = false, editing: Bool = false) {
        updating = true
        defer { updating = false }
        heading.stringValue = selectedRow != nil && !editing ? "토의" : title
        heading.toolTip = composer.agent == nil ? nil : title
        heading.lineBreakMode = listing ? .byTruncatingHead : .byTruncatingTail
        self.listing = listing
        self.editing = editing
        pages.resolved = resolved == true
        setHeader(listing: listing, editing: editing, canEdit: canEdit, resolved: resolved)
        let hideComposer = !canEdit || listing || resolved == true
        if hideComposer && window?.firstResponder === composer.input { window?.makeFirstResponder(self) }
        composer.isHidden = hideComposer
        warning.isHidden = error == nil
        retry.isHidden = !canEdit || error == nil
        warning.stringValue = error ?? ""
        warning.toolTip = error
        let previous = readingPosition
        let mark = list.readingMark(self)
        let proposal = scrollToEnd ? CommentRows.newProposal(in: content, replacing: list.arrangedSubviews) : nil
        scroll.isHidden = content.isEmpty
        list.replace(with: content)
        needsLayout = true
        layoutSubtreeIfNeeded()
        updatePopupHeight()
        if let proposal {
            // Start a new review at its heading, even if only the buttons would fit at the end.
            let top = list.convert(proposal.bounds, from: proposal).minY
            scrollMessages(to: max(0, top - listInsets.top))
        } else if scrollToEnd && useInline {
            scrollToReply()
        } else if scrollToEnd {
            scrollMessages(to: nil)
        } else {
            scrollMessages(to: list.offset(for: mark) ?? previous)
        }
    }

    func scrollToReply() {
        guard useInline else { return }
        layoutSubtreeIfNeeded()
        inlineReply.scrollToVisible(inlineReply.bounds.insetBy(dx: 0, dy: -8))
    }

    func scrollToSelected() {
        guard let row = selectedRow else { return }
        layoutSubtreeIfNeeded()
        let top = list.convert(row.bounds, from: row).minY
        if top < readingPosition || top + 60 > scroll.contentView.bounds.maxY {
            scrollMessages(to: max(0, top - listInsets.top))
        }
    }

    override var acceptsFirstResponder: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        if listing || (!isPopup && back.isHidden) { close.performClick(nil) }
        else { back.performClick(nil) }
    }

    private func scrollMessages(to position: CGFloat?) {
        let end = max(0, list.bounds.height - scroll.contentSize.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, min(position ?? end, end))))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func clearWarning() {
        retry.isHidden = true
        warning.isHidden = true
        warning.stringValue = ""
        warning.toolTip = nil
    }

    func startAtTop() {
        pages.resetPopup()
        scroll.contentView.scroll(to: .zero)
    }

    func endReading() {
        list.end(self)
        pages.sent.removeAll()
        pages.transferred = nil
    }

}
