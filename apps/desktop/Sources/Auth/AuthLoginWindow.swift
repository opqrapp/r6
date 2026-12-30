import AppKit

@MainActor
final class AuthLoginWindow: NSObject, NSWindowDelegate, AuthPrompt {
    var action: (() -> Void)?
    var cancel: (() -> Void)?
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 424, height: 262),
        styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
    private let button = NSButton(title: "Google로 계속하기", target: nil, action: nil)
    private let server = NSPopUpButton(frame: .zero, pullsDown: false)
    private let status = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    private var busy = false
    // Unmodified iOS light pill @2x from https://developers.google.com/static/identity/images/signin-assets.zip
    private let signInImage: NSImage? = {
        guard let url = Bundle.main.url(forResource: "GoogleSignIn", withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: 188, height: 44)
        image.isTemplate = false
        return image
    }()

    override init() {
        super.init()
        let name = AppChannel.current.name
        window.title = name + " 로그인"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        window.backgroundColor = .padoChrome
        let title = NSTextField(labelWithString: "워크스페이스에 로그인")
        title.font = .r6Font(ofSize: 21, weight: .semibold)
        title.textColor = .padoInk
        let subtitle = serverPicker(fallback: name)
        button.controlSize = .large
        button.bezelStyle = .push
        button.font = .r6Font()
        button.target = self
        button.action = #selector(performAction)
        button.keyEquivalent = "\r"
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        status.textColor = .padoSecondary
        status.alignment = .center
        status.maximumNumberOfLines = 3
        status.font = .r6Font(ofSize: 12)
        let feedback = NSStackView(views: [progress, status])
        feedback.spacing = 6
        let body = NSStackView(views: [title, subtitle, button, feedback])
        body.orientation = .vertical
        body.alignment = .centerX
        body.spacing = 7
        body.setCustomSpacing(25, after: subtitle)
        body.setCustomSpacing(15, after: button)
        body.translatesAutoresizingMaskIntoConstraints = false
        if let view = window.contentView {
            view.addSubview(body)
            NSLayoutConstraint.activate([
                body.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                body.topAnchor.constraint(equalTo: view.topAnchor, constant: 44),
                button.widthAnchor.constraint(equalToConstant: 188),
                button.heightAnchor.constraint(equalToConstant: 44),
                subtitle.widthAnchor.constraint(lessThanOrEqualToConstant: 355),
                status.widthAnchor.constraint(lessThanOrEqualToConstant: 355)
            ])
        }
        update("")
        window.center()
    }

    private func serverPicker(fallback name: String) -> NSView {
        guard SyncServer.canChoose, let current = SyncServer.current else {
            let subtitle = NSTextField.r6Label(name)
            subtitle.textColor = .padoSecondary
            subtitle.lineBreakMode = .byTruncatingMiddle
            subtitle.maximumNumberOfLines = 1
            return subtitle
        }
        server.addItems(withTitles: SyncServer.allCases.map { $0.title + " 서버" })
        server.selectItem(withTitle: current.title + " 서버")
        server.setAccessibilityLabel("계정 및 동기화 서버")
        server.target = self
        server.action = #selector(changeServer)
        return server
    }

    @objc private func changeServer() {
        guard !busy, let current = SyncServer.current,
              SyncServer.allCases.indices.contains(server.indexOfSelectedItem) else { return }
        let target = SyncServer.allCases[server.indexOfSelectedItem]
        server.selectItem(withTitle: current.title + " 서버")
        (NSApp.delegate as? WorkspaceApplication)?.switchServer(to: target)
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func hide() {
        progress.stopAnimation(nil)
        window.orderOut(nil)
    }

    func update(_ message: String, busy: Bool = false, cancellable: Bool = true, local: Bool = false) {
        self.busy = busy
        server.isEnabled = !busy
        status.stringValue = message.isEmpty ? "처음 로그인하면 ‘개인’과 ‘내 회사’ 조직이 만들어집니다." : message
        button.isEnabled = !busy || cancellable
        button.image = local || (busy && cancellable) ? nil : signInImage
        button.isBordered = button.image == nil
        button.imagePosition = button.image == nil ? .noImage : .imageOnly
        let actionTitle = local ? "로컬 개발 계정으로 계속하기" : "Google로 계속하기"
        let title = busy && cancellable ? "로그인 취소" : actionTitle
        button.title = button.image == nil ? title : ""
        button.setAccessibilityLabel(title)
        button.toolTip = title
        button.keyEquivalent = busy ? "\u{1b}" : "\r"
        if busy { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
    }

    @objc private func performAction() {
        if busy { cancel?() } else { action?() }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if busy { cancel?() } else { NSApp.terminate(nil) }
        return false
    }
}

extension AuthSession {
    convenience init() { self.init { AuthLoginWindow() } }
}
