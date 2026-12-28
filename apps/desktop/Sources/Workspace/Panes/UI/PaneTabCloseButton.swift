import AppKit

final class PaneTabCloseButton: PaneButton {
    private var hovered = false {
        didSet {
            contentTintColor = hovered ? .padoInk : .padoSecondary
            needsDisplay = true
        }
    }

    init(action: @escaping @MainActor () -> Void) {
        super.init("xmark", "탭 닫기", action: action)
        contentTintColor = .padoSecondary
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect]
        addTrackingArea(NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func viewDidHide() {
        hovered = false
        super.viewDidHide()
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovered {
            NSColor.padoTabCloseHover.setFill()
            let rect = bounds.insetBy(dx: 2.5, dy: 2.5)
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
        }
        super.draw(dirtyRect)
    }
}
