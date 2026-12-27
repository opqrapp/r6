import AppKit

final class OrganizationAgentForm: NSView, OrganizationEditor, NSTextFieldDelegate, NSTextViewDelegate {
    private let agent: OrganizationAgent?
    private let title = NSTextField(labelWithString: "")
    private let name = NSTextField()
    private let address = NSTextField()
    private let model = NSTextField()
    private let token = NSSecureTextField()
    private let prompt = NSTextView()
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let error = NSTextField(wrappingLabelWithString: "")
    private let cancel = WorkspaceButton("취소")
    let confirm = WorkspaceButton()
    private var rows: [(NSTextField, NSView)] = []
    var onSubmit: (() -> Void)?
    var onCancel: (() -> Void)?
    var onHeightChange: (() -> Void)?

    override var isFlipped: Bool { true }
    var isBusy = false {
        didSet {
            for field in [name, address, model, token] { field.isEnabled = !isBusy }
            prompt.isEditable = !isBusy
            confirm.isEnabled = !isBusy
            cancel.isEnabled = !isBusy
        }
    }

    init(group: String, agent: OrganizationAgent?) {
        self.agent = agent
        super.init(frame: .zero)
        title.stringValue = agent == nil ? "‘\(group)’에 에이전트 추가" : "‘\(group)’ 에이전트 설정"
        title.lineBreakMode = .byTruncatingMiddle
        title.font = .r6Font(ofSize: 12, weight: .semibold)
        title.toolTip = title.stringValue
        setAccessibilityLabel(title.stringValue)
        detail.stringValue = """
        댓글에서 멘션하면 대화와 선택한 부분을 이 API로 보냅니다. 선택한 부분이 없으면 모델이 문서 본문과 직접 첨부한 텍스트 파일을 읽을 수 있습니다. 문서를 공유받은 사람도 답글을 볼 수 있습니다.
        """
        detail.font = .r6Font(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        error.font = .r6Font(ofSize: 12)
        error.textColor = .systemRed
        name.stringValue = agent?.name ?? ""
        address.stringValue = agent?.baseURL ?? ""
        model.stringValue = agent?.model ?? ""
        prompt.string = agent?.prompt ?? ""
        name.placeholderString = "문장 검토자"
        address.placeholderString = "https://api.openai.com/v1"
        model.placeholderString = "API에서 사용하는 모델 ID"
        token.placeholderString = agent == nil ? "API 토큰" : "비워 두면 기존 토큰 유지"
        token.toolTip = "API 기본 주소를 변경하면 토큰을 다시 입력해야 합니다."
        addSubview(title)
        for (label, field) in [("표시 이름", name), ("API 기본 주소", address), ("모델 ID", model), ("API 토큰", token)] {
            field.font = .r6Font()
            field.setAccessibilityLabel(label)
            field.usesSingleLineMode = true
            field.lineBreakMode = .byClipping
            field.delegate = self
            addRow(label, field)
        }
        let instructions = agentTextBox(prompt, label: "시스템 프롬프트", height: 72)
        prompt.delegate = self
        addRow("지침 (선택)", instructions)
        confirm.title = agent == nil ? "추가" : "저장"
        confirm.font = .r6Font()
        confirm.bezelStyle = .rounded
        confirm.target = self
        confirm.action = #selector(submit)
        cancel.target = self
        cancel.action = #selector(cancelOperation(_:))
        for view in [detail, error, cancel, confirm] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }

    private func addRow(_ label: String, _ control: NSView) {
        let heading = NSTextField(labelWithString: label)
        heading.font = .r6Font(ofSize: 11)
        heading.textColor = .secondaryLabelColor
        rows.append((heading, control))
        addSubview(heading)
        addSubview(control)
    }

    func height(for width: CGFloat) -> CGFloat {
        arrange(width, apply: false)
    }

    override func layout() {
        super.layout()
        _ = arrange(bounds.width, apply: true)
    }

    private func arrange(_ width: CGFloat, apply: Bool) -> CGFloat {
        let w = max(1, width - 4)
        var y: CGFloat = 5
        func line(_ view: NSView, height: CGFloat, gap: CGFloat) {
            if apply { view.frame = NSRect(x: 2, y: y, width: w, height: height) }
            y += height + gap
        }
        line(title, height: 18, gap: 4)
        for (label, field) in rows {
            line(label, height: 16, gap: 1)
            line(field, height: field is NSScrollView ? 72 : 23, gap: 5)
        }
        for label in [detail, error] where !label.stringValue.isEmpty {
            let box = NSRect(x: 0, y: 0, width: w, height: .greatestFiniteMagnitude)
            line(label, height: ceil(label.cell?.cellSize(forBounds: box).height ?? 16), gap: 5)
        }
        if apply {
            let button = min(64, max(1, (w - 6) / 2))
            confirm.frame = NSRect(x: w - button, y: y, width: button, height: 28)
            cancel.frame = NSRect(x: confirm.frame.minX - 6 - button, y: y, width: button, height: 28)
        }
        return y + 34
    }

    func clearToken() {
        token.stringValue = ""
    }

    func focus() {
        guard !isBusy else { return }
        name.scrollToVisible(name.bounds)
        window?.makeFirstResponder(name)
    }

    func showError(_ message: String) {
        error.stringValue = message
        needsLayout = true
        onHeightChange?()
        layoutSubtreeIfNeeded()
        error.scrollToVisible(error.bounds)
    }

    @objc private func submit() {
        guard !isBusy else { return }
        onSubmit?()
    }

    override func cancelOperation(_ sender: Any?) {
        guard !isBusy else { return }
        onCancel?()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        if command == #selector(cancelOperation(_:)) {
            cancelOperation(nil)
            return true
        }
        guard command == #selector(insertNewline(_:)) || command == #selector(insertTab(_:)) else { return false }
        let fields: [NSView] = [name, address, model, token, prompt]
        guard let next = fields.drop(while: { $0 !== control }).dropFirst().first else { return false }
        next.scrollToVisible(next.bounds)
        return window?.makeFirstResponder(next) == true
    }

    func textView(_ textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText(), command == #selector(cancelOperation(_:)) else { return false }
        cancelOperation(nil)
        return true
    }

    func input() throws -> OrganizationAgentInput {
        try OrganizationAgentInput(name: name.stringValue, baseURL: address.stringValue,
                                   model: model.stringValue, prompt: prompt.string,
                                   token: token.stringValue, replacing: agent)
    }
}
