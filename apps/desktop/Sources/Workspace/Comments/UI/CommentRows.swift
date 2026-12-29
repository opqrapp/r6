import AppKit

@MainActor
struct CommentRows {
    let userID: String
    let members: [CommentMember]

    private func column(_ rows: [NSView], inset: CGFloat = 0) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.edgeInsets.left = inset
        for row in rows {
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -inset).isActive = true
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
        let heading = text(title, size: 14, weight: .semibold)
        if explanation.isEmpty { return heading }
        return column([heading, text(explanation, color: .secondaryLabelColor)])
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
        let title = editing ? "삭제된 댓글의 수정 초안" : "삭제된 토의의 초안"
        return copyableDraft(body, title: title)
    }

    func copyableDraft(_ body: String, title: String = "초안") -> NSView {
        let draft = text(body, size: 14)
        draft.isSelectable = true
        return column([text(title + " · 창을 닫기 전에 복사하세요", size: 12, color: .secondaryLabelColor), draft])
    }

    private func quotation(_ anchor: CommentAnchor, lines: Int) -> NSView {
        let line = NSBox()
        line.boxType = .custom
        line.titlePosition = .noTitle
        line.contentViewMargins = .zero
        line.borderWidth = 0
        line.fillColor = .systemOrange.withAlphaComponent(0.75)
        line.widthAnchor.constraint(equalToConstant: 2).isActive = true
        let single = lines == 1
        let excerpt = single ? anchor.quote.replacingOccurrences(of: "\n", with: " ") : anchor.quote
        let label = text(excerpt, size: single ? 13 : 12, color: .secondaryLabelColor, lines: lines)
        if single { label.lineBreakMode = .byTruncatingTail }
        let row = NSStackView(views: [line, label])
        row.spacing = single ? 10 : 7
        line.heightAnchor.constraint(equalTo: label.heightAnchor).isActive = true
        return row
    }

    func quote(_ anchor: CommentAnchor, action: @escaping () -> Void) -> CommentQuote {
        makeQuote(anchor, lines: 4, resolve: nil, action: action)
    }

    func discussionHeader(_ anchor: CommentAnchor, resolve: CommentResolveButton?,
                          action: @escaping () -> Void) -> CommentQuote {
        makeQuote(anchor, lines: 1, resolve: resolve, action: action)
    }

    private func makeQuote(_ anchor: CommentAnchor, lines: Int, resolve: CommentResolveButton?,
                           action: @escaping () -> Void) -> CommentQuote {
        let status = text("", size: 11, color: .secondaryLabelColor)
        let content = column([quotation(anchor, lines: lines), status])
        status.isHidden = true
        let tile = CommentTile(content, label: anchor.quote, action: action)
        guard lines == 1 else { return CommentQuote(anchor: anchor, button: tile, status: status, row: tile) }

        // The source and the resolve control need separate hit targets and keyboard stops.
        let row = NSStackView(views: [tile])
        row.alignment = .centerY
        row.spacing = 8
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        tile.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tile.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if let resolve {
            row.addArrangedSubview(resolve)
            if !resolve.reopens { resolve.revealOnHover(in: row) }
        }
        return CommentQuote(anchor: anchor, button: tile, status: status, row: row)
    }

    func draft(_ anchor: CommentAnchor, body: String, action: @escaping () -> Void) -> NSView {
        let title = text("초안", size: 12, color: .systemOrange, weight: .semibold)
        let content = column([title, quotation(anchor, lines: 2), text(body, size: 14, lines: 3)])
        return CommentTile(content, label: "초안 이어 쓰기 · " + anchor.quote + " · " + body, action: action)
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
        if message.isAgent {
            let person = NSImageView()
            person.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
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
        who.widthAnchor.constraint(greaterThanOrEqualToConstant: 14).isActive = true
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
        when.lineBreakMode = .byTruncatingTail
        when.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        when.toolTip = status + " · " + message.createdAt.formatted(date: .long, time: .standard)
        let row = NSStackView(views: [avatar, who, when, NSView()])
        row.spacing = 6
        return row
    }

    func message(_ message: CommentMessage, choose: ((CommentAction) -> Void)?, ranges: [NSRange] = [],
                 maximumLines: Int = 0, quote: NSView? = nil, popupActions: Bool = false) -> NSView {
        let header = byline(message)
        if popupActions { header.edgeInsets.right = 55 }
        let field = messageBody(message, ranges: ranges, lines: maximumLines)
        var content = [NSView]()
        if let quote { content.append(quote) }
        content.append(field)
        let options: CommentOptions?
        if message.authorID == userID, !message.deleted, let choose,
           message.delivery == .sent || message.discardID != nil {
            options = CommentOptions(choose, discard: message.discardID != nil)
        } else { options = nil }
        if message.discardID != nil && maximumLines == 0 {
            let recovery = NSStackView(views: [CopyCommentButton(message.body)])
            if let options { recovery.addArrangedSubview(options) }
            recovery.addArrangedSubview(NSView())
            content.append(recovery)
        }
        let row = column([header, column(content, inset: 28)])
        if let options, message.discardID == nil {
            header.addArrangedSubview(options)
            options.revealOnHover(in: row)
        }
        return row
    }

    private func messageBody(_ message: CommentMessage, ranges: [NSRange], lines: Int) -> NSTextField {
        let body = message.deleted ? "삭제된 댓글" : message.body
        let field = text(body, size: 14, color: message.deleted ? .secondaryLabelColor : .labelColor, lines: lines)
        field.isSelectable = lines == 0
        guard !message.mentions.isEmpty || !ranges.isEmpty else { return field }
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
        return field
    }

    private func disclosure(_ caption: String, symbol: String) -> NSStackView {
        let arrow = NSImageView()
        arrow.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        arrow.contentTintColor = .secondaryLabelColor
        arrow.symbolConfiguration = .init(pointSize: 9, weight: .medium)
        let label = text(caption, size: 12, color: .secondaryLabelColor, lines: 1)
        label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let row = NSStackView(views: [arrow, label])
        row.spacing = 6
        row.edgeInsets.left = 28
        return row
    }

    func marginReplyCount(_ thread: CommentThread) -> NSView? {
        let count = thread.messages.dropFirst().count { !$0.deleted && !$0.detachedEdit }
        guard count > 1 else { return nil }
        return disclosure("답글 \(count)개", symbol: "chevron.right")
    }

    func moreComments(shown: Int, total: Int, action: @escaping () -> Void) -> NSButton {
        precondition(shown >= 0 && shown < total)
        let row = disclosure("더보기", symbol: "chevron.down")
        let count = text("\(shown) / \(total)", size: 12, color: .secondaryLabelColor, lines: 1)
        count.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        count.lineBreakMode = .byTruncatingMiddle
        row.addArrangedSubview(count)
        row.addArrangedSubview(NSView())
        row.alignment = .centerY
        row.heightAnchor.constraint(equalToConstant: 28).isActive = true
        let label = "다음 댓글 \(min(DiscussionReading.batch, total - shown))개 더보기"
        let tile = CommentTile(row, label: label, action: action)
        tile.toolTip = label
        tile.setAccessibilityHelp("댓글 \(total)개 중 \(shown)개 표시")
        return tile
    }

    func reply(draft: String?, action: @escaping () -> Void) -> NSButton {
        CommentReplyButton(draft: draft, action: action)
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
                           action: action)
    }
}
