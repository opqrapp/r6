import AppKit

@MainActor
final class OrganizationAgentForm {
    let alert = NSAlert()
    private let agent: OrganizationAgent?
    private let name = NSTextField()
    private let address = NSTextField()
    private let model = NSTextField()
    private let token = NSSecureTextField()
    private let prompt = NSTextView()

    init(group: String, agent: OrganizationAgent?) {
        self.agent = agent
        alert.messageText = agent == nil ? "‘\(group)’에 에이전트 추가" : "‘\(group)’ 에이전트 설정"
        alert.informativeText = """
        조직원이 댓글에서 멘션하면 대화와 선택한 부분이 설정한 API로 전송됩니다. 선택한 부분이 없으면 모델이 이 문서의 본문과 직접 첨부한 텍스트 파일을 읽을 수 있습니다. 답글은 이 문서를 공유받은 사람도 볼 수 있습니다.
        """
        name.stringValue = agent?.name ?? ""
        address.stringValue = agent?.baseURL ?? ""
        model.stringValue = agent?.model ?? ""
        prompt.string = agent?.prompt ?? ""
        name.placeholderString = "문장 검토자"
        address.placeholderString = "https://api.openai.com/v1"
        model.placeholderString = "API에서 사용하는 모델 ID"
        token.placeholderString = agent == nil ? "API 토큰" : "기존 토큰을 유지하려면 비워 두세요"
        token.toolTip = "API 기본 주소를 변경하면 토큰을 다시 입력해야 합니다."
        let fields = [("표시 이름", name), ("API 기본 주소", address), ("모델 ID", model), ("API 토큰", token)]
        var rows: [[NSView]] = []
        for (label, field) in fields {
            field.setAccessibilityLabel(label)
            field.usesSingleLineMode = true
            field.lineBreakMode = .byClipping
            rows.append([NSTextField(labelWithString: label), field])
        }
        let instructions = agentTextBox(prompt, label: "시스템 프롬프트", width: 322, height: 104)
        rows.append([NSTextField(labelWithString: "지침 (선택)"), instructions])
        let grid = NSGridView(views: rows)
        grid.column(at: 1).width = 322
        grid.column(at: 1).xPlacement = .fill
        grid.rowSpacing = 10
        grid.row(at: rows.count - 1).yPlacement = .top
        grid.frame.size = grid.fittingSize
        alert.accessoryView = grid
        alert.addButton(withTitle: agent == nil ? "추가" : "저장")
        alert.addButton(withTitle: "취소")
        alert.window.initialFirstResponder = name
    }

    func input() throws -> OrganizationAgentInput {
        try OrganizationAgentInput(name: name.stringValue, baseURL: address.stringValue,
                                   model: model.stringValue, prompt: prompt.string,
                                   token: token.stringValue, replacing: agent)
    }
}

@MainActor
final class OrganizationAgentTest: NSObject {
    private let alert = NSAlert()
    private let message = NSTextView()
    private let response = NSTextView()
    private let run = WorkspaceButton(title: "테스트 보내기", target: nil, action: nil)
    private var task: Task<Void, Never>?
    private var request: ((String) async throws -> String)?

    init(agent: OrganizationAgent) {
        super.init()
        alert.messageText = "‘\(agent.name)’ 비공개 테스트"
        alert.informativeText = "저장한 지침과 입력한 메시지를 모델에 보냅니다. 조직에 댓글이 남지 않으며 API 사용료가 발생할 수 있습니다."
        message.string = "어떤 도움을 줄 수 있나요?"
        response.isEditable = false
        run.target = self
        run.action = #selector(send)
        let input = agentTextBox(message, label: "테스트 메시지", width: 340, height: 70)
        let output = agentTextBox(response, label: "모델 답변", width: 340, height: 142)
        let grid = NSGridView(views: [[NSTextField(labelWithString: "메시지"), input],
                                      [NSGridCell.emptyContentView, run],
                                      [NSTextField(labelWithString: "답변"), output]])
        grid.column(at: 1).width = 340
        grid.column(at: 1).xPlacement = .fill
        grid.rowSpacing = 8
        grid.row(at: 0).yPlacement = .top
        grid.row(at: 2).yPlacement = .top
        grid.cell(atColumnIndex: 1, rowIndex: 1).xPlacement = .trailing
        grid.frame.size = grid.fittingSize
        alert.accessoryView = grid
        alert.addButton(withTitle: "닫기").keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = message
        message.selectAll(nil)
    }

    func present(in window: NSWindow, request: @escaping (String) async throws -> String) {
        self.request = request
        alert.beginSheetModal(for: window) { [self] _ in
            task?.cancel()
            self.request = nil
        }
    }

    @objc private func send() {
        guard task == nil, let request else { return }
        let text = message.string
        run.isEnabled = false
        message.isEditable = false
        response.textColor = .secondaryLabelColor
        response.string = "응답을 기다리는 중…"
        task = Task { [weak self] in
            let result: String
            let color: NSColor
            do {
                result = try await request(text)
                color = .labelColor
            } catch {
                result = error.localizedDescription
                color = .systemRed
            }
            guard let self, !Task.isCancelled else { return }
            response.string = result
            response.textColor = color
            response.scrollRangeToVisible(NSRange(location: 0, length: 0))
            run.isEnabled = true
            message.isEditable = true
            task = nil
        }
    }
}

@MainActor
private func agentTextBox(_ view: NSTextView, label: String, width: CGFloat, height: CGFloat) -> NSScrollView {
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    scroll.borderType = .bezelBorder
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.widthAnchor.constraint(equalToConstant: width).isActive = true
    scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
    view.minSize = NSSize(width: 0, height: scroll.contentSize.height)
    view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    view.frame.size = scroll.contentSize
    view.isRichText = false
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.isAutomaticTextReplacementEnabled = false
    view.allowsUndo = view.isEditable
    view.font = .systemFont(ofSize: 13)
    view.textContainerInset = NSSize(width: 1, height: 4)
    view.textContainer?.widthTracksTextView = true
    view.isHorizontallyResizable = false
    view.isVerticallyResizable = true
    view.autoresizingMask = [.width]
    view.setAccessibilityLabel(label)
    scroll.documentView = view
    return scroll
}
