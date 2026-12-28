import AppKit

/// A thread summary or quote is one keyboard-accessible action, including its labels.
private final class CommentTile: NSButton {
    private let activate: () -> Void
    private let quote: Bool

    init(_ content: NSView, label: String, quote: Bool, action: @escaping () -> Void) {
        self.quote = quote
        activate = action
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setAccessibilityLabel(label)
        target = self
        self.action = #selector(open)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10)
        ])
    }

    required init?(coder: NSCoder) { nil }
    @objc private func open() { activate() }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: .pointingHand)
    }

    override func draw(_ dirtyRect: NSRect) {
        let color: NSColor = quote ? .systemYellow : .secondaryLabelColor
        color.withAlphaComponent(isHighlighted ? 0.21 : (quote ? 0.12 : 0.07)).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
        if quote {
            NSColor.systemOrange.withAlphaComponent(0.75).setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 6, width: 3, height: bounds.height - 12),
                         xRadius: 1.5, yRadius: 1.5).fill()
        }
    }
}

// Only update the link. Rebuilding the conversation would disturb a reply in progress.
@MainActor
struct CommentQuote {
    let anchor: CommentAnchor
    let button: NSButton
    let status: NSTextField

    func refresh(in editor: OutlineEditor?, change: WorkspaceChange = .all) {
        if case .content(let index, _) = change, let editor,
           let id = editor.workspace?.ids[editor.outline.rows[index].id],
           !anchor.segments.contains(where: { $0.rowID == id }) { return }
        let title = editor?.hasCommentTarget(anchor) == true ? "본문으로 이동 ↗" : "원문 위치를 찾을 수 없음"
        guard status.stringValue != title else { return }
        status.stringValue = title
        button.setAccessibilityLabel(title + " · " + anchor.quote)
    }
}

@MainActor
struct CommentRows {
    let userID: String
    let members: [CommentMember]

    private func column(_ rows: [NSView]) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        for row in rows {
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return stack
    }

    private func text(_ value: String, size: CGFloat = 13, color: NSColor = .labelColor,
                      weight: NSFont.Weight = .regular, lines: Int = 0) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: value)
        field.font = .r6Font(ofSize: size, weight: weight)
        field.textColor = color
        field.maximumNumberOfLines = lines
        if lines != 0 { field.cell?.truncatesLastVisibleLine = true }
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        return field
    }

    func note(_ title: String, _ explanation: String) -> NSView {
        column([text(title, size: 14, weight: .semibold), text(explanation, color: .secondaryLabelColor)])
    }

    private static let proposalPrefix = "comment-proposal-"

    static func newProposal(in rows: [NSView], replacing previous: [NSView]) -> NSView? {
        let shown = Set(previous.compactMap(\.identifier))
        return rows.first { row in
            guard let id = row.identifier else { return false }
            return id.rawValue.hasPrefix(proposalPrefix) && !shown.contains(id)
        }
    }

    func proposal(_ proposal: CommentAgentProposal, controls: NSView, issue: String?) -> NSView {
        let title = text("AI · \(proposal.name)의 변경 제안", weight: .semibold)
        let preview = text(proposal.preview)
        preview.isSelectable = true
        let impact = proposal.destructive ? "행 삭제 또는 파일 교체가 포함됩니다. 대상과 내용을 확인하세요."
                                          : "적용하면 기존 공유 범위에 따라 동기화됩니다."
        let caption = text(impact, size: 12, color: proposal.destructive ? .systemRed : .secondaryLabelColor)
        var content: [NSView] = [title, preview, caption]
        if let issue { content.append(text(issue, size: 12, color: .systemOrange)) }
        content.append(controls)
        let stack = column(content)
        stack.identifier = NSUserInterfaceItemIdentifier(Self.proposalPrefix + proposal.id)
        return stack
    }

    func unsentDraft(_ body: String, editing: Bool = false) -> NSView {
        let title = editing ? "삭제된 댓글의 수정 초안" : "삭제된 대화의 초안"
        let draft = text(body, size: 14)
        draft.isSelectable = true
        return column([text(title + " · 창을 닫기 전에 복사하세요", size: 12, color: .secondaryLabelColor), draft])
    }

    func quote(_ anchor: CommentAnchor, action: @escaping () -> Void) -> CommentQuote {
        let label = text(anchor.quote, size: 14, lines: 4)
        let status = text("", size: 11, color: .secondaryLabelColor)
        let tile = CommentTile(column([label, status]), label: anchor.quote, quote: true, action: action)
        tile.toolTip = anchor.quote
        return CommentQuote(anchor: anchor, button: tile, status: status)
    }

    func draft(_ anchor: CommentAnchor, body: String, action: @escaping () -> Void) -> NSView {
        let title = "작성 중 · 이어 쓰기"
        let content = column([text(title, size: 12, color: .controlAccentColor),
                              text("“\(anchor.quote)”", color: .secondaryLabelColor, lines: 2),
                              text(body, size: 14, lines: 3)])
        return CommentTile(content, label: title + " · " + body, quote: false, action: action)
    }

    private func author(_ message: CommentMessage) -> String {
        if message.isAgent { return "AI · " + message.authorEmail }
        if message.authorID == userID { return "나" }
        guard !message.authorEmail.isEmpty else { return "멤버" }
        let person = CommentMember(userID: message.authorID, email: message.authorEmail)
        return person.accountLabel(in: members)
    }

    private func byline(_ message: CommentMessage) -> NSStackView {
        let name = author(message)
        let initial: NSView
        if message.isAgent || message.authorID == userID {
            let person = NSImageView()
            let icon = message.isAgent ? "sparkles" : "person.fill"
            person.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            person.symbolConfiguration = .init(pointSize: 11, weight: .medium)
            person.contentTintColor = .white
            initial = person
        } else {
            initial = text(String(name.prefix(1)).uppercased(), size: 11, color: .white, weight: .semibold)
        }
        initial.setAccessibilityElement(false)
        let avatar = NSView()
        avatar.wantsLayer = true
        let colors: [NSColor] = [.systemIndigo, .systemTeal, .systemPurple, .systemBlue, .systemBrown]
        let color = colors[Int(message.authorID.utf8.first ?? 0) % colors.count]
        avatar.layer?.backgroundColor = color.cgColor
        avatar.layer?.cornerRadius = 11
        initial.translatesAutoresizingMaskIntoConstraints = false
        avatar.addSubview(initial)
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 22),
            avatar.heightAnchor.constraint(equalToConstant: 22),
            initial.centerXAnchor.constraint(equalTo: avatar.centerXAnchor),
            initial.centerYAnchor.constraint(equalTo: avatar.centerYAnchor)
        ])
        let who = text(name, weight: .semibold, lines: 1)
        who.toolTip = message.authorID == userID ? message.authorEmail : name
        who.lineBreakMode = .byTruncatingMiddle
        let time = message.createdAt.timeIntervalSinceNow > -60 ? "방금" :
            message.createdAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)
            .locale(Locale(identifier: "ko_KR")))
        let status = switch message.delivery {
        case .sent: message.edited ? time + " · 수정됨" : time
        case .pending: "전송 대기 중"
        case .failed: message.detachedEdit ? "삭제된 댓글의 수정 초안" : "전송 실패"
        }
        let when = NSTextField(labelWithString: status)
        when.font = .r6Font(ofSize: 11)
        when.textColor = message.delivery == .failed ? .systemRed : .secondaryLabelColor
        when.toolTip = message.createdAt.formatted(date: .long, time: .standard)
        let row = NSStackView(views: [avatar, who, when])
        row.spacing = 7
        return row
    }

    func message(_ message: CommentMessage, choose: ((CommentAction) -> Void)?, ranges: [NSRange] = []) -> NSView {
        let header = byline(message)
        if message.authorID == userID, !message.deleted,
           message.delivery == .sent || message.discardID != nil, let choose {
            header.addArrangedSubview(NSView())
            header.addArrangedSubview(CommentOptions(choose, discard: message.discardID != nil))
        }
        let field = text(message.body, size: 14, color: message.deleted ? .secondaryLabelColor : .labelColor)
        field.isSelectable = true
        guard !message.mentions.isEmpty || !ranges.isEmpty else { return column([header, field]) }
        let content = NSMutableAttributedString(attributedString: field.attributedStringValue)
        for range in ranges where NSMaxRange(range) <= content.length {
            content.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.55), range: range)
        }
        let draft = CommentDraft(message: message, members: members)
        for mark in draft.marks {
            let color: NSColor = mark.revision == nil ? .controlAccentColor : .systemPurple
            content.addAttributes([.foregroundColor: color,
                                   .font: NSFont.r6Font(ofSize: 14, weight: .medium)], range: mark.range)
        }
        field.attributedStringValue = content
        return column([header, field])
    }

    func summary(_ thread: CommentThread, draft: Bool,
                 action: @escaping () -> Void) -> NSView {
        guard let last = thread.lastVisibleMessage else { return NSView() }
        var rows = [NSView]()
        let quote = text("“\(thread.anchor.quote)”", color: .secondaryLabelColor, lines: 2)
        let body = text(last.body, size: 14, lines: 3)
        rows.append(contentsOf: [quote, byline(last), body])
        var status = [String]()
        if thread.unread { status.append("● 읽지 않음") }
        if draft { status.append("답글 작성 중") }
        let replies = thread.messages.dropFirst().count { !$0.deleted && !$0.detachedEdit }
        if replies > 0 { status.append("답글 \(replies)개") }
        if thread.deleted { status.append("삭제된 대화") }
        else if thread.resolved { status.append("해결됨") }
        let caption = status.joined(separator: "  ·  ")
        if !caption.isEmpty { rows.append(text(caption, size: 12, color: .controlAccentColor)) }
        return CommentTile(column(rows), label: "\(quote.stringValue) · \(author(last)) · \(last.body) \(caption)",
                           quote: false, action: action)
    }
}
