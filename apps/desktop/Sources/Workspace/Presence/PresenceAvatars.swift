import AppKit

/// Keep a small fixed set of buttons so cursor updates never replace a focused control.
final class PresenceAvatars: NSView {
    weak var presence: WorkspacePresence?
    private let buttons = (0..<4).map { _ in PresenceAvatar() }
    private let more = WorkspaceButton()
    private lazy var minimumWidth = widthAnchor.constraint(greaterThanOrEqualToConstant: 26)
    private var preferredWidth: CGFloat = 0

    init() {
        super.init(frame: .zero)
        setContentCompressionResistancePriority(.init(rawValue: 380), for: .horizontal)
        minimumWidth.isActive = true
        for button in buttons {
            button.isBordered = false
            button.target = self
            button.action = #selector(activate(_:))
            addSubview(button)
        }
        more.isBordered = false
        more.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        more.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        more.imagePosition = .imageOnly
        more.target = self
        more.action = #selector(showMenu(_:))
        addSubview(more)
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        guard let presence else { return .zero }
        // The account button represents this window. Other windows of the same user are still peers.
        if presence.peers.isEmpty { return NSSize(width: 26, height: 30) }
        let slots = min(buttons.count, presence.peers.count)
        let width = presence.followingID == nil ? CGFloat(slots) * 23 + 22 : 156
        return NSSize(width: width, height: 30)
    }

    func refresh() {
        let count = (presence?.peers.count ?? 0) + 1
        more.toolTip = "참여자 \(count)명 보기"
        more.setAccessibilityLabel(more.toolTip)
        if preferredWidth != intrinsicContentSize.width {
            preferredWidth = intrinsicContentSize.width
            minimumWidth.constant = min(45, preferredWidth)
            invalidateIntrinsicContentSize()
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let presence, presence.account != nil else { return }
        let y = bounds.midY - 14
        let peers = presence.peers
        let menuWidth = peers.isEmpty ? bounds.width : 17
        more.frame = NSRect(x: bounds.maxX - menuWidth, y: y, width: menuWidth, height: 28)
        if let peer = peers.first(where: { $0.clientID == presence.followingID }) {
            let title = presence.name(for: peer) + " 따라가는 중"
            let button = buttons[0]
            button.show(peer.person, color: presence.color(for: peer.clientID),
                        text: title, help: title + " · " + peer.email + " · 중단 (Esc)", following: true)
            button.frame = NSRect(x: 0, y: y, width: max(28, more.frame.minX), height: 28)
            for button in buttons.dropFirst() { button.isHidden = true }
            return
        }

        let count = min(buttons.count, peers.count, max(1, Int((bounds.width - 22) / 23)))
        for (index, button) in buttons.enumerated() {
            guard index < count else { button.isHidden = true; continue }
            button.frame = NSRect(x: CGFloat(index) * 23, y: y, width: 28, height: 28)
            if index == count - 1, count < peers.count {
                let hidden = peers.count - index
                let title = index == 0 ? String(hidden) : "+\(hidden)"
                let help = index == 0 ? "참여자 \(hidden)명 보기" : "나머지 참여자 \(hidden)명 보기"
                button.show(nil, color: .darkGray, text: title, help: help)
            } else {
                let peer = peers[index]
                let help = presence.description(for: peer) + " · 클릭하여 따라가기"
                button.show(peer.person, color: presence.color(for: peer.clientID),
                            text: peer.person.initial, help: help, activity: peer.location.activity)
            }
        }
    }

    @objc private func activate(_ button: PresenceAvatar) {
        guard let client = button.clientID, client != presence?.clientID else { showMenu(button); return }
        presence?.toggleFollowing(client)
    }

    @objc private func showMenu(_ sender: NSButton) {
        participantMenu()?.popUp(positioning: nil, at: NSPoint(x: 0, y: -3), in: sender)
    }

    func participantMenu() -> NSMenu? {
        guard let presence, let account = presence.account else { return nil }
        let menu = NSMenu.r6Menu()
        menu.autoenablesItems = false
        let me = "\(account.email) · 나 · \(account.roleTitle)"
        menu.addItem(withTitle: me, action: nil, keyEquivalent: "").isEnabled = false
        if !presence.peers.isEmpty { menu.addItem(.separator()) }
        for peer in presence.peers {
            let following = presence.followingID == peer.clientID
            let title = presence.description(for: peer) + (following ? " · 따라가기 중단" : " · 따라가기")
            let item = menu.addItem(withTitle: title, action: #selector(selectPeer(_:)), keyEquivalent: "")
            item.state = following ? .on : .off
            item.target = self
            item.representedObject = peer.clientID
            let color = presence.color(for: peer.clientID)
            item.image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
                color.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2)).fill()
                return true
            }
        }
        return menu
    }

    @objc private func selectPeer(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        presence?.toggleFollowing(id)
    }
}

private final class PresenceAvatar: NSButton {
    private(set) var clientID: String?
    private var color = NSColor.secondaryLabelColor
    private var activity: PresenceActivity?
    private var following = false

    func show(_ person: PresencePerson?, color: NSColor, text: String, help: String,
              activity: PresenceActivity? = nil, following: Bool = false) {
        isHidden = false
        clientID = person?.clientID
        self.color = color
        self.activity = activity
        self.following = following
        title = text
        toolTip = help
        setAccessibilityLabel(help)
        needsDisplay = true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(visibleRect, cursor: .pointingHand)
    }

    override func draw(_ dirtyRect: NSRect) {
        let capsule = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 13, yRadius: 13)
        NSColor.windowBackgroundColor.setStroke()
        capsule.lineWidth = 2
        capsule.stroke()
        (isHighlighted ? color.highlight(withLevel: 0.24) ?? color : color).setFill()
        capsule.fill()
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let font = NSFont.r6Font(ofSize: clientID == nil && title.count > 2 ? 9 : (following ? 10 : 12),
                                     weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white,
                                                  .paragraphStyle: paragraph]
        var rect = bounds.insetBy(dx: clientID == nil ? 1 : 3, dy: 0)
        if following {
            let x = NSRect(x: bounds.maxX - 21, y: bounds.midY - 7, width: 16, height: 15)
            "×".draw(in: x, withAttributes: attrs)
            rect.origin.x += 5
            rect.size.width = max(0, rect.width - 22)
        }
        let size = title.size(withAttributes: attrs)
        if rect.width >= 8 {
            rect.origin.y = bounds.midY - size.height / 2
            rect.size.height = ceil(size.height)
            title.draw(in: rect, withAttributes: attrs)
        }
        if activity == .idle || activity == .editing {
            let dot = NSBezierPath(ovalIn: NSRect(x: bounds.maxX - 8, y: bounds.maxY - 8, width: 7, height: 7))
            NSColor.windowBackgroundColor.setStroke()
            dot.lineWidth = 2
            dot.stroke()
            (activity == .editing ? NSColor.systemGreen : NSColor.systemGray).setFill()
            dot.fill()
        }
    }
}
