import AppKit

/// Reuse the controls as people come and go so mouse tracking and keyboard focus survive.
final class PresenceAvatars: NSView {
    weak var presence: WorkspacePresence?
    private let buttons = (0..<PresenceAvatarLayout.capacity).map { _ in PresenceAvatar() }
    private let overflow = PresenceAvatar()
    private let more = WorkspaceButton()
    private let hint = PresenceAvatarHint()
    private var highlighted: PresenceAvatar?
    private var monitor: Any?
    private var expanded = false
    private var start = 0
    private var plan = PresenceAvatarLayout(count: 0, following: false, width: 26, reserve: 0, expanded: false)

    init() {
        super.init(frame: .zero)
        for button in buttons { addSubview(button) }
        addSubview(overflow)
        more.isBordered = false
        more.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        more.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        more.imagePosition = .imageOnly
        more.target = self
        more.action = #selector(showMenu(_:))
        addSubview(more)
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect]
        addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    func refresh() {
        guard let presence else { return }
        var users = Set(presence.peers.map(\.userID))
        if let account = presence.account { users.insert(account.userID) }
        more.toolTip = "참여자 \(users.count)명 보기"
        more.setAccessibilityLabel(more.toolTip)
        if presence.badges.isEmpty || presence.followingID != nil { dismiss() }
        superview?.needsLayout = true
        needsLayout = true
    }

    func width(in row: CGFloat, reserving reserve: CGFloat) -> CGFloat {
        guard let presence else { return 0 }
        let next = PresenceAvatarLayout(count: presence.badges.count, following: presence.followingID != nil,
                                        width: row, reserve: reserve, expanded: expanded)
        if plan != next {
            plan = next
            if plan.overflow == 0 { expanded = false; start = 0 }
            needsLayout = true
        }
        return plan.width
    }

    override func layout() {
        super.layout()
        guard let presence, presence.account != nil, !isHidden, !bounds.isEmpty else { return }
        let people = presence.badges
        let width = people.isEmpty ? bounds.width : (plan.compressed ? 14 : 17)
        let (menu, faces) = bounds.divided(atDistance: width, from: .maxXEdge)
        more.frame = menu
        if let peer = presence.peers.first(where: { $0.clientID == presence.followingID }) {
            let title = presence.name(for: peer) + " 따라가는 중"
            let compact = bounds.width <= PresenceAvatarLayout.compactWidth
            let label = compact ? peer.person.initial + "×" : title
            buttons[0].show(peer.person, color: presence.color(for: peer.clientID),
                            text: label, help: title + " · " + peer.email + " · 중단 (Esc)", live: true, following: true)
            buttons[0].frame = faces
            for button in buttons.dropFirst() { button.isHidden = true }
            overflow.isHidden = true
            return
        }

        if start >= people.count { start = 0 }
        let count = min(plan.visible, people.count - start)
        let diameter = plan.compressed ? CGFloat(18) : bounds.height
        let y = bounds.midY - diameter / 2
        let last = max(0, faces.maxX - diameter - 1)
        let steps = max(0, count - (plan.overflow == 0 ? 1 : 0))
        let step = min(18, floor(last / CGFloat(max(1, steps))))
        for (index, button) in buttons.enumerated() {
            guard index < count else { button.isHidden = true; continue }
            button.tag = start + index
            let badge = people[button.tag]
            if highlighted === button && button.person != badge.person { leave(button) }
            let x = last - CGFloat(steps - index) * step
            button.frame = NSRect(x: x, y: y, width: diameter, height: diameter)
            let color = badge.clientID.map { presence.color(for: $0) } ?? badge.person.color
            button.show(badge.person, color: color, text: badge.person.initial,
                        help: presence.tooltip(for: badge), live: badge.live)
        }
        overflow.isHidden = plan.overflow == 0
        if plan.overflow > 0 {
            let pages = expanded && people.count > plan.visible
            let help = pages ? "클릭하여 다음 사람 보기" : "\(plan.overflow)명 더 보기"
            overflow.frame = NSRect(x: last, y: y, width: diameter, height: diameter)
            overflow.show(nil, color: .padoSelection, text: "+\(plan.overflow)", help: help)
            overflow.setAccessibilityExpanded(expanded)
        }
        if let highlighted { showHint(for: highlighted) }
    }

    private func showHint(for button: PresenceAvatar) {
        guard let presence, !button.isHiddenOrHasHiddenAncestor,
              presence.badges.indices.contains(button.tag),
              presence.badges[button.tag].person == button.person else { leave(button); return }
        let text = presence.tooltip(for: presence.badges[button.tag])
        button.setAccessibilityLabel(text)
        hint.show(text, below: button)
    }

    // Overlapping tracking areas must agree with the button a click would hit.
    func point(at event: NSEvent) {
        guard let superview else { return }
        let point = superview.convert(event.locationInWindow, from: nil)
        if let button = hitTest(point) as? PresenceAvatar {
            if highlighted !== button { enter(button) }
        } else if let highlighted {
            leave(highlighted)
        }
    }

    func enter(_ button: PresenceAvatar) {
        guard let presence, presence.followingID == nil, !button.isHiddenOrHasHiddenAncestor else { return }
        if let highlighted { leave(highlighted) }
        if button === overflow {
            if !expanded { expanded = true; superview?.needsLayout = true }
        } else {
            highlighted = button
            button.isEmphasized = true
            showHint(for: button)
        }
        guard monitor == nil else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(dismiss),
                                               name: NSWindow.didResignKeyNotification, object: window)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === window, event.keyCode == 53,
                  (window?.firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return event }
            if expanded, window?.firstResponder is PresenceAvatar { window?.makeFirstResponder(overflow) }
            let handled = expanded || highlighted != nil
            dismiss()
            return handled ? nil : event
        }
    }

    func leave(_ button: PresenceAvatar) {
        guard button === highlighted else { return }
        button.isEmphasized = false
        highlighted = nil
        hint.removeFromSuperview()
    }

    func checkFocus() {
        if (window?.firstResponder as? NSView)?.superview !== self { dismiss() }
    }

    override func mouseExited(with event: NSEvent) {
        if !bounds.contains(convert(event.locationInWindow, from: nil)) { dismiss() }
    }

    @objc private func dismiss() {
        if let highlighted { leave(highlighted) }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        if expanded {
            expanded = false
            start = 0
            superview?.needsLayout = true
        }
    }

    override func viewDidHide() {
        dismiss()
        super.viewDidHide()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if window !== newWindow { dismiss() }
        super.viewWillMove(toWindow: newWindow)
    }

    func move(from button: PresenceAvatar, right: Bool) {
        guard let presence, presence.followingID == nil, !presence.badges.isEmpty else { return }
        let count = presence.badges.count
        let index = button === overflow ? (right ? -1 : 0) : button.tag
        let next = (index + (right ? 1 : count - 1)) % count
        if !overflow.isHidden && !expanded {
            enter(overflow)
            superview?.layoutSubtreeIfNeeded()
        }
        guard plan.visible > 0 else { return }
        start = next - next % plan.visible
        needsLayout = true
        layoutSubtreeIfNeeded()
        let target = buttons[next - start]
        if window?.firstResponder === target { enter(target) }
        else { window?.makeFirstResponder(target) }
    }

    func activate(_ button: PresenceAvatar) {
        guard let presence else { return }
        if button === overflow {
            if !expanded { enter(button); return }
            guard plan.visible > 0, presence.badges.count > plan.visible else { return }
            start += plan.visible
            if start >= presence.badges.count { start = 0 }
            needsLayout = true
        } else if button.live, let person = button.person,
                  presence.peers.contains(where: { $0.person == person }) {
            presence.toggleFollowing(person.clientID)
        }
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
