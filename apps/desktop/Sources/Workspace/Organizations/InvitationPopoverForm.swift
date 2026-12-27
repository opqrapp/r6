import AppKit

/// The middle of the invitation can scroll independently of the actions in short windows.
final class InvitationPopoverForm: NSView {
    let email = InlineTextField(placeholder: "Google 로그인 이메일")
    let message = QuickMoveEditor(frame: .zero)
    let error = NSTextField(wrappingLabelWithString: "")
    var messageError = false
    private let messageBox: NSScrollView
    private let title = NSTextField.r6Label("")
    private let inviter = NSTextField.r6Label("")
    private let recipient = NSTextField.r6Label("받는 사람")
    private let note = NSTextField.r6Label("초대 메시지")
    private let optional = NSTextField.r6Label("선택")
    private let privacy = NSTextField(wrappingLabelWithString: "초대 메일과 앱에 내 이메일과 메시지가 표시됩니다.")
    private let permission = NSTextField.r6Label("참여 후 권한")
    private let rights = NSTextField(wrappingLabelWithString: "이 조직의 모든 문서를 편집하고 과거 기록을 볼 수 있습니다.")
    private let person = NSImageView()
    private let key = NSImageView()
    private let envelope = NSImageView()
    private var addressRect = NSRect.zero
    private var messageRect = NSRect.zero
    private var rightsRect = NSRect.zero

    var messageHelp: String { privacy.stringValue + " 최대 240자" }
    override var isFlipped: Bool { true }

    init() {
        messageBox = agentTextBox(message, label: "초대 메시지 (선택)", height: 50)
        super.init(frame: .zero)
        title.font = .r6Font(ofSize: 17, weight: .semibold)
        for label in [title, inviter] { label.lineBreakMode = .byTruncatingMiddle }
        for label in [recipient, note, permission] { label.font = .r6Font(ofSize: 13, weight: .semibold) }
        for label in [inviter, optional, privacy, rights, error] {
            label.textColor = .secondaryLabelColor
            label.font = .r6Font(ofSize: 12)
        }
        rights.font = .r6Font(ofSize: 13)
        error.textColor = .systemRed
        error.isHidden = true
        email.setAccessibilityLabel(recipient.stringValue)
        email.isBezeled = false
        email.drawsBackground = false
        email.focusRingType = .none
        email.font = .r6Font(ofSize: 14)
        messageBox.borderType = .noBorder
        messageBox.drawsBackground = false
        messageBox.scrollerStyle = .overlay
        message.drawsBackground = false
        message.focusRingType = .none
        message.textContainerInset = NSSize(width: 4, height: 6)
        message.font = .r6Font(ofSize: 14)
        message.setAccessibilityHelp(messageHelp)
        message.minSize = .zero
        for (icon, symbol, size) in [(person, "person.badge.plus", 19), (key, "key", 13), (envelope, "envelope", 13)] {
            icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            icon.symbolConfiguration = .init(pointSize: CGFloat(size), weight: .medium)
            icon.contentTintColor = icon === person ? .controlAccentColor : .secondaryLabelColor
            icon.setAccessibilityElement(false)
        }
        for view in [person, title, inviter, recipient, envelope, email, error, note, optional, messageBox,
                     privacy, key, permission, rights] {
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) { nil }

    func configure(organization: String, inviter: String) {
        title.stringValue = organization + "에 멤버 초대"
        title.toolTip = title.stringValue
        self.inviter.stringValue = "초대자  " + inviter
        self.inviter.toolTip = self.inviter.stringValue
        setAccessibilityLabel(title.stringValue)
    }

    func arrange(width: CGFloat) {
        let inset: CGFloat = 20
        let w = max(1, width - 2 * inset)
        let size: CGFloat = 42
        var y: CGFloat = 19
        func line(_ label: NSTextField) {
            let box = NSRect(x: 0, y: 0, width: w, height: .greatestFiniteMagnitude)
            let height = ceil(label.cell?.cellSize(forBounds: box).height ?? 16)
            label.frame = NSRect(x: inset, y: y, width: w, height: height)
            y += height
        }

        person.frame = NSRect(x: inset, y: y, width: size, height: size)
        let left = person.frame.maxX + 11
        let textWidth = max(1, width - inset - left)
        title.frame = NSRect(x: left, y: y, width: textWidth, height: 22)
        inviter.frame = NSRect(x: left, y: y + 23, width: textWidth, height: 17)
        y += size + 19
        recipient.frame = NSRect(x: inset, y: y, width: w, height: 17)
        y += 23
        addressRect = NSRect(x: inset, y: y, width: w, height: 36)
        envelope.frame = NSRect(x: inset + 10, y: addressRect.midY - 9, width: 18, height: 18)
        email.frame = NSRect(x: inset + 33, y: addressRect.midY - 10, width: max(1, w - 42), height: 21)
        y = addressRect.maxY
        if !error.isHidden && !messageError {
            y += 6
            line(error)
        }

        y += 14
        note.frame = NSRect(x: inset, y: y, width: ceil(note.intrinsicContentSize.width) + 4, height: 17)
        optional.frame = NSRect(x: note.frame.maxX + 3, y: y, width: 40, height: 17)
        y += 23
        messageRect = NSRect(x: inset, y: y, width: w, height: 59)
        messageBox.frame = messageRect.insetBy(dx: 2, dy: 2)
        message.minSize = NSSize(width: 0, height: messageBox.contentSize.height)
        y = messageRect.maxY + 7
        if !error.isHidden && messageError {
            line(error)
            y += 4
        }
        line(privacy)

        y += 16
        let padding: CGFloat = 11
        key.frame = NSRect(x: inset + padding, y: y + padding, width: 17, height: 17)
        let x = key.frame.maxX + 8
        let area = NSRect(x: 0, y: 0, width: max(1, width - x - inset - padding), height: .greatestFiniteMagnitude)
        permission.frame = NSRect(x: x, y: y + padding, width: area.width, height: 17)
        let height = ceil(rights.cell?.cellSize(forBounds: area).height ?? 32)
        rights.frame = NSRect(x: x, y: permission.frame.maxY + 2, width: area.width, height: height)
        rightsRect = NSRect(x: inset, y: y, width: w, height: rights.frame.maxY + padding - y)
        frame.size = NSSize(width: width, height: rightsRect.maxY)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.controlAccentColor.withAlphaComponent(0.13).setFill()
        NSBezierPath(roundedRect: person.frame, xRadius: 12, yRadius: 12).fill()
        NSColor.labelColor.withAlphaComponent(0.055).setFill()
        NSBezierPath(roundedRect: rightsRect, xRadius: 9, yRadius: 9).fill()
        for (rect, focused) in [(addressRect, email.currentEditor() != nil), (messageRect, window?.firstResponder === message)] {
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
            NSColor.textBackgroundColor.setFill()
            path.fill()
            if focused {
                NSColor.controlAccentColor.withAlphaComponent(0.22).setStroke()
                path.lineWidth = 5
                path.stroke()
            }
            (focused ? NSColor.controlAccentColor : .labelColor.withAlphaComponent(0.22)).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
        if message.string.isEmpty {
            let placeholder = "다음 주 워크숍을 함께 준비해요."
            placeholder.draw(in: messageRect.insetBy(dx: 11, dy: 8), withAttributes: [
                .foregroundColor: NSColor.placeholderTextColor, .font: NSFont.r6Font(ofSize: 14)
            ])
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard email.isEnabled, addressRect.contains(convert(event.locationInWindow, from: nil)) else { return }
        window?.makeFirstResponder(email)
    }
}
