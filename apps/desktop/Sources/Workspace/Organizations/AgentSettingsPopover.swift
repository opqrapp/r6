import AppKit

final class AgentSettingsPopover: NSPopover, NSPopoverDelegate {
    let form: OrganizationAgentForm
    var onClose: (() -> Void)?

    init(form: OrganizationAgentForm) {
        self.form = form
        super.init()
        behavior = .transient
        animates = false
        delegate = self
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = form
        let controller = NSViewController()
        controller.view = scroll
        contentViewController = controller
        resize()
    }

    required init?(coder: NSCoder) { nil }

    func resize() {
        let width: CGFloat = 392
        let height = form.height(for: width)
        form.frame.size = NSSize(width: width, height: height)
        contentSize = NSSize(width: width, height: min(540, height))
    }

    func popoverShouldClose(_ popover: NSPopover) -> Bool { !form.isBusy }

    func popoverDidClose(_ notification: Notification) {
        onClose?()
    }

    func dismiss() {
        onClose = nil
        if isShown { close() }
        form.clearToken()
    }

    override func cancelOperation(_ sender: Any?) {
        guard isShown, (form.window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
        form.cancelOperation(sender)
    }
}
