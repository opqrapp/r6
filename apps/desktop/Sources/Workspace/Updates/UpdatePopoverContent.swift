import AppKit

/// Also used in the update panel when there is no workspace to anchor a popover.
final class UpdatePopoverContent: NSViewController {
    private let session: UpdateSession
    private let inPanel: Bool
    private let icon = NSImageView()
    private let heading = NSTextField.r6Label("")
    private let version = NSTextField.r6Label("")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let bytes = NSTextField.r6Label("")
    let progress = NSProgressIndicator()
    let cancel = WorkspaceButton("다운로드 취소")
    let skip = WorkspaceButton("")
    let later = WorkspaceButton("나중에")
    let download = WorkspaceButton("다운로드")
    let restart = WorkspaceButton("다시 시작하기")
    var onDismiss: (() -> Void)?

    init(session: UpdateSession, inPanel: Bool = false) {
        self.session = session
        self.inPanel = inPanel
        super.init(nibName: nil, bundle: nil)
        view = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 210))
        view.setAccessibilityLabel("앱 업데이트")
        configureHeader()
        configureActions()
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: UpdateSession.changed, object: session)
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    private func configureHeader() {
        icon.frame = NSRect(x: 16, y: 155, width: 36, height: 40)
        icon.symbolConfiguration = .init(pointSize: 28, weight: .regular)
        icon.setAccessibilityElement(false)
        heading.frame = NSRect(x: 62, y: 176, width: 262, height: 20)
        heading.font = .r6Font(ofSize: 14, weight: .semibold)
        version.frame = NSRect(x: 62, y: 155, width: 262, height: 18)
        version.font = .r6Font(ofSize: 12)
        version.lineBreakMode = .byTruncatingMiddle
        version.textColor = .secondaryLabelColor
        detail.font = .r6Font(ofSize: 13)
        progress.frame = NSRect(x: 16, y: 125, width: 308, height: 16)
        progress.style = .bar
        progress.maxValue = 1
        progress.setAccessibilityLabel("업데이트 다운로드")
        bytes.frame = NSRect(x: 16, y: 98, width: 205, height: 18)
        bytes.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        bytes.textColor = .secondaryLabelColor
        bytes.lineBreakMode = .byTruncatingMiddle
        for child in [icon, heading, version, detail, progress, bytes] { view.addSubview(child) }
    }

    private func configureActions() {
        cancel.frame = NSRect(x: 224, y: 95, width: 100, height: 24)
        skip.frame = NSRect(x: 16, y: 53, width: 148, height: 24)
        skip.alignment = .left
        for link in [skip, cancel] {
            link.isBordered = false
            link.contentTintColor = .controlAccentColor
            link.font = .r6Font(ofSize: 12)
        }
        later.frame = NSRect(x: 12, y: 12, width: 84, height: 32)
        later.keyEquivalent = "\u{1b}"
        later.keyEquivalentModifierMask = []
        download.frame = NSRect(x: 210, y: 12, width: 118, height: 32)
        restart.frame = NSRect(x: 202, y: 12, width: 126, height: 32)
        for button in [download, restart] { button.bezelColor = .controlAccentColor }
        for button in [later, cancel, skip, download, restart] {
            button.target = self
            button.action = #selector(activate(_:))
            view.addSubview(button)
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if !later.isHidden { view.window?.makeFirstResponder(later) }
    }

    @objc private func refresh() {
        let phase = session.phase
        if phase == .idle { onDismiss?(); return }

        let transferring = phase == .downloading
        cancel.isHidden = !session.canCancel
        skip.title = session.skipTitle
        skip.isHidden = !session.canSkip
        download.isHidden = ![.available, .downloaded, .failed].contains(phase)
        restart.isHidden = ![.ready, .scheduled, .blocked].contains(phase)
        later.isHidden = phase == .restarting
        assert(download.isHidden || restart.isHidden)
        if let focus = view.window?.firstResponder as? NSButton, focus.isHidden {
            view.window?.makeFirstResponder(later.isHidden ? nil : later)
        }
        icon.image = NSImage(systemSymbolName: phase.updateSymbol, accessibilityDescription: nil)
        icon.contentTintColor = phase.updateTint
        version.stringValue = session.versionLabel
        version.toolTip = session.versionLabel
        let bottom: CGFloat = session.canSkip ? 79 : 48
        let top: CGFloat = transferring ? 88 : 138
        detail.frame = NSRect(x: 16, y: bottom, width: 308, height: top - bottom)
        describe(phase)
        showProgress(transferring)
    }

    private func describe(_ phase: UpdateSession.Phase) {
        let text: (heading: String, body: String, later: String)
        switch phase {
        case .idle: return
        case .available:
            text = ("업데이트를 다운로드할까요?", "설치 준비가 끝나면 앱을 다시 시작할지 묻습니다.", "나중에")
            download.title = "다운로드"
        case .checking:
            text = ("버전 확인 중…", "받을 수 있는 업데이트를 확인하고 있습니다.", "숨기기")
        case .downloading:
            let hint = inPanel ? "‘업데이트 확인…’으로 다시 열 수 있습니다." : "준비가 끝나면 상태바에 표시됩니다."
            text = ("다운로드 중", "숨겨도 다운로드는 계속됩니다. " + hint, "숨기기")
        case .preparing:
            text = ("설치 준비 중…", "다운로드한 업데이트 파일을 확인하고 있습니다.", "숨기기")
        case .downloaded:
            text = ("이미 다운로드한 버전입니다", "받아 둔 파일을 확인한 뒤 앱을 다시 시작할지 묻습니다.", "나중에")
            download.title = "설치 준비"
        case .ready:
            text = ("업데이트 준비 완료", "열린 문서를 저장하고 스페이서를 다시 시작해 업데이트를 적용할까요?", "나중에")
        case .scheduled:
            text = ("종료 시 설치 예정", "앱을 종료할 때 설치됩니다. 지금 다시 시작해 적용할까요?", "나중에")
        case .restarting:
            text = ("다시 시작하는 중…", "열린 문서를 저장한 뒤 앱을 다시 시작합니다.", "")
        case .failed:
            text = ("업데이트하지 못했습니다", "", "닫기")
            download.title = session.versionLabel.isEmpty ? "다시 확인" : "다시 다운로드"
        case .blocked:
            text = ("재시작을 보류했습니다", "", "닫기")
        }
        heading.stringValue = text.heading
        later.title = text.later
        detail.stringValue = [session.message, text.body].filter { !$0.isEmpty }.joined(separator: " ")
        detail.toolTip = detail.stringValue
    }

    private func showProgress(_ transferring: Bool) {
        progress.isHidden = !transferring
        bytes.isHidden = !transferring
        guard transferring else { progress.stopAnimation(nil); return }
        if let fraction = session.progress {
            progress.stopAnimation(nil)
            progress.isIndeterminate = false
            progress.doubleValue = fraction
        } else {
            progress.isIndeterminate = true
            progress.startAnimation(nil)
        }
        bytes.stringValue = [session.byteLabel, session.percentLabel].compactMap { $0 }.joined(separator: " · ")
        bytes.toolTip = bytes.stringValue
    }

    override func cancelOperation(_ sender: Any?) {
        guard !later.isHidden, !composing else { return }
        onDismiss?()
    }

    private var composing: Bool {
        (view.window?.firstResponder as? NSTextInputClient)?.hasMarkedText() == true
    }

    @objc private func activate(_ sender: NSButton) {
        guard !sender.isHidden, sender.isEnabled, !composing, version.stringValue == session.versionLabel else { return }
        if sender === later { cancelOperation(sender); return }
        if sender === cancel {
            session.cancelDownload()
            onDismiss?()
            return
        }
        // A second click on a fast download must never approve a restart.
        if let event = NSApp.currentEvent {
            if (event.type == .leftMouseDown || event.type == .leftMouseUp) && event.clickCount > 1 { return }
            if event.type == .keyDown && event.isARepeat { return }
        }
        if sender === skip { session.skip(); return }
        if sender === restart || sender === download {
            view.window?.makeFirstResponder(later)
            session.performPrimary()
        }
    }
}
