import AppKit

final class CommentComposer: NSView, NSTextViewDelegate {
    let input = CommentInput(frame: .zero)
    private let scroll = AppScrollView()
    private let placeholder = NSTextField(labelWithString: "")
    private let mention = WorkspaceButton()
    private let scope = NSTextField(labelWithString: "문서와 동일")
    private let replyButton = CommentReplyButton()
    let send = WorkspaceButton()
    private let hint = NSTextField(wrappingLabelWithString: "")
    private var suggestions: [WorkspaceButton] = []
    private let suggestionRowHeight: CGFloat = 25
    private var people = [CommentMention]()
    private var matches = [CommentMention]()
    private var suggestionLimit = 2
    private var chosen = [CommentMention]()
    private var index = 0
    private var query: NSRange?
    private var local = false
    private var focused = false
    private var replying = false
    private var textWidth: CGFloat = 0
    private var lastHeight: CGFloat = 0
    private var lastCompact: CGFloat?
    private var editing = false
    private(set) var agent: CommentMention?
    private var directory: [CommentMember]?
    private var userID = ""
    var onSubmit: (() -> Void)?
    var onCancel: (() -> Void)?
    var onMention: (() -> Void)?
    var onHeightChange: (() -> Void)?
    var isPopup = false { didSet { needsDisplay = true } }
    var hasSuggestions: Bool { !matches.isEmpty }
    var draft: CommentDraft {
        CommentDraft(body: input.string, recipients: chosen, storage: input.textStorage)
    }
    private var preview: Bool { replying && !focused && query == nil }
    private func sizing(_ width: CGFloat) -> CommentComposerLayout {
        let hintWidth = hint.stringValue.isEmpty ? 0 : hint.fittingSize.width
        let height = !preview && textWidth + 24 > width ? input.wrappedHeight(width: width) : 47
        return CommentComposerLayout(width: width, local: local, preview: preview, textWidth: textWidth,
                                     hintWidth: hintWidth, choices: suggestions.count, wrappedHeight: height)
    }

    var preferredHeight: CGFloat { preferredHeight(for: bounds.width) }
    func preferredHeight(for width: CGFloat) -> CGFloat {
        sizing(width > 0 ? width : CommentPanel.width).preferredHeight
    }
    var compactPopupHeight: CGFloat? { preview || (hint.stringValue.isEmpty && !hasSuggestions) ? 44 : nil }
    var compactPaneHeight: CGFloat { compactPopupHeight == nil ? 54 : 34 }

    func paneHeight(in room: CGFloat, hint _: CGFloat, width: CGFloat? = nil) -> CGFloat {
        let height = sizing(width ?? bounds.width).preferredHeight
        return max(compactPaneHeight, min(room, height))
    }

    override var isFlipped: Bool { true }

    func hintRowHeight(for width: CGFloat) -> CGFloat { sizing(width).hintHeight }

    init() {
        super.init(frame: .zero)
        input.composer = self
        input.delegate = self
        input.textStorage?.delegate = input
        input.isRichText = false
        input.importsGraphics = false
        input.drawsBackground = false
        input.font = .r6Font(ofSize: 14)
        input.textColor = .labelColor
        input.allowsUndo = true
        // The private undo manager restores text without notifying the text view delegate.
        if let history = input.undoManager {
            for change in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(self, selector: #selector(textDidChange(_:)),
                                                       name: change, object: history)
            }
        }
        input.isVerticallyResizable = true
        input.autoresizingMask = [.width]
        input.textContainer?.widthTracksTextView = true
        input.textContainerInset = .init(width: 6, height: 4)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = input
        placeholder.textColor = .placeholderTextColor
        placeholder.font = input.font
        hint.font = .r6Font(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.maximumNumberOfLines = 2
        scope.font = .r6Font(ofSize: 11)
        scope.textColor = .secondaryLabelColor
        scope.alignment = .right
        replyButton.isHidden = true
        replyButton.onCancel = { [weak self] in self?.onCancel?() }
        replyButton.target = self
        replyButton.action = #selector(startReply)
        for view in [placeholder, scroll, mention, hint, scope, send, replyButton] { addSubview(view) }
        for (button, symbol, title, action) in [
            (mention, "at", "멤버 멘션", #selector(showPeople)),
            (send, "arrow.up.circle.fill", "전송 (Return)", #selector(submit))
        ] {
            // A click must not collapse the composer before the button's action runs.
            button.refusesFirstResponder = true
            button.isBordered = false
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            button.imagePosition = .imageOnly
            button.symbolConfiguration = .init(pointSize: button === send ? 20 : 14, weight: .medium)
            button.toolTip = title
            button.setAccessibilityLabel(title)
            button.target = self
            button.action = action
        }
        send.contentTintColor = .controlAccentColor
    }

    required init?(coder: NSCoder) { nil }

    func setFocused(_ focused: Bool) {
        guard self.focused != focused else { return }
        self.focused = focused
        if !focused { dismissSuggestions() }
        refreshLayout()
    }

    @discardableResult
    func focusReply() -> Bool {
        guard !replyButton.isHiddenOrHasHiddenAncestor else { return false }
        return window?.makeFirstResponder(replyButton) == true
    }

    @objc private func startReply() {
        window?.makeFirstResponder(input)
    }

    private func refreshLayout() {
        if preview { replyButton.show(input.string) }
        if replyButton.isHidden == preview {
            // Keep the same editor in the key loop and preserve selection and undo.
            replyButton.isHidden = !preview
            scroll.alphaValue = preview ? 0 : 1
            input.setAccessibilityElement(!preview)
        }
        placeholder.isHidden = preview || !input.string.isEmpty
        scope.isHidden = !focused
        send.isHidden = !focused
        mention.isHidden = !focused || local || agent != nil
        needsDisplay = true
        needsLayout = true
        let height = preferredHeight
        // An AI or validation warning can disallow compact mode without adding a line.
        if height != lastHeight || lastCompact != compactPopupHeight {
            lastHeight = height
            lastCompact = compactPopupHeight
            onHeightChange?()
        }
    }

    override func layout() {
        super.layout()
        let layout = sizing(bounds.width)
        lastHeight = layout.preferredHeight
        let frames = layout.frames(height: bounds.height)
        replyButton.frame = bounds
        mention.frame = frames.mention
        send.frame = frames.send
        scope.frame = frames.scope
        hint.frame = frames.hint
        hint.isHidden = preview || frames.hint.isEmpty || hint.stringValue.isEmpty
        input.toolTip = hasSuggestions ? "↑↓ 선택 · Return 확정" : "⇧Return 줄바꿈"
        if !hint.stringValue.isEmpty && hint.isHidden { input.toolTip = hint.stringValue }
        input.setAccessibilityHelp(input.toolTip)
        for (row, button) in suggestions.enumerated() {
            let offset = CGFloat(row) * (suggestionRowHeight + 1)
            button.frame = NSRect(x: 6, y: offset, width: max(0, bounds.width - 12), height: suggestionRowHeight)
        }
        let changed = scroll.frame.size != frames.input.size
        let multiline = frames.input.height > 30
        if multiline != scroll.hasVerticalScroller { scroll.hasVerticalScroller = multiline }
        scroll.frame = frames.input
        placeholder.frame = NSRect(x: scroll.frame.minX + 9, y: scroll.frame.minY + 4,
                                   width: max(0, scroll.frame.width - 20), height: 20)
        if changed && !input.hasMarkedText() { input.scrollRangeToVisible(input.selectedRange()) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !isPopup, !preview else { return }
        let y = max(0, scroll.frame.minY - 5)
        let rect = NSRect(x: 0, y: y, width: bounds.width, height: bounds.height - y)
        let outline = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 11, yRadius: 11)
        NSColor.separatorColor.setStroke()
        outline.stroke()
    }

    func restore(_ draft: CommentDraft, reply: Bool, editing: Bool = false, agent: CommentMention? = nil) {
        if input.hasMarkedText() { input.unmarkText() }
        self.agent = agent
        self.editing = editing
        replying = reply && !editing
        input.string = draft.body
        // Replacing the string can copy the first character's attributes to the entire draft.
        if let storage = input.textStorage {
            storage.removeAttribute(CommentDraft.mention, range: NSRange(location: 0, length: storage.length))
            for mark in draft.marks {
                CommentDraft.mark(mark.range, for: mark.id, revision: mark.revision, in: storage)
            }
        }
        input.undoManager?.removeAllActions()
        input.setSelectedRange(NSRange(location: input.string.utf16.count, length: 0))
        input.typingAttributes.removeValue(forKey: CommentDraft.mention)
        input.scrollRangeToVisible(input.selectedRange())
        chosen = draft.recipients
        placeholder.stringValue = editing ? "댓글 수정…" : "댓글…"
        input.setAccessibilityLabel(editing ? "댓글 수정" : (reply ? "토의에 댓글 남기기" : "새 댓글"))
        send.toolTip = editing ? "수정 저장 (Return)" : "전송 (Return)"
        if let agent {
            placeholder.stringValue = "지시문 입력…"
            input.setAccessibilityLabel("\(agent.token)에게 요청할 내용")
            send.toolTip = "요청 보내기 (Return)"
        }
        send.image = NSImage(systemSymbolName: editing ? "checkmark.circle.fill" : "arrow.up.circle.fill",
                             accessibilityDescription: nil)
        send.setAccessibilityLabel(send.toolTip)
        dismissSuggestions()
        updateButtons()
    }

    func setMembers(_ members: [CommentMember], userID: String, local: Bool) {
        guard self.local != local || self.userID != userID || directory != members else { return }
        self.local = local
        self.userID = userID
        directory = members
        people = CommentMention.choices(members, excluding: userID)
        scope.stringValue = local ? "이 Mac만" : "문서와 동일"
        scope.toolTip = local ? "이 Mac에만 저장" : "문서에 접근할 수 있는 사람이 볼 수 있습니다."
        mention.isEnabled = !local
        mention.toolTip = local ? "공유한 문서에서 멘션할 수 있습니다." : "멤버 멘션"
        needsLayout = true
        updateButtons()
        if query != nil { updateSuggestions() }
    }

    func textDidChange(_ notification: Notification) {
        updateButtons()
        updateSuggestions(typing: true)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        if query != nil { updateSuggestions() }
    }

    private func updateButtons() {
        let body = input.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let tooLarge = body.utf8.count > 16 << 10
        let error = agent?.instructionError(body, members: local ? [] : directory ?? [])
        let mentionsAgent = !tooLarge && chosen.contains { $0.member.isAgent }
            && draft.recipients.contains { $0.member.isAgent }
        // A partially typed name isn't a mention until a member has been chosen.
        send.isEnabled = !body.isEmpty && !tooLarge && query == nil && error == nil
        textWidth = input.singleLineWidth
        hint.textColor = tooLarge || error != nil ? .systemRed : .secondaryLabelColor
        if let error { hint.stringValue = error }
        else if tooLarge { hint.stringValue = "16 KiB를 초과했습니다" }
        else if agent != nil { hint.stringValue = "이 행만 인용 · 답변 공유" }
        else if hasSuggestions && index < 0 { hint.stringValue = "멤버가 바뀌었습니다. ↑↓로 다시 선택" }
        else if hasSuggestions { hint.stringValue = "\(index + 1) / \(matches.count)" }
        else if query != nil { hint.stringValue = people.isEmpty ? "다른 멤버 없음 · Esc 닫기" : "일치하는 멤버 없음 · Esc 닫기" }
        else if editing && mentionsAgent { hint.stringValue = "AI 호출은 새 답글에서만 가능합니다" }
        else if mentionsAgent { hint.stringValue = "AI 변경 제안은 확인 후 적용" }
        else { hint.stringValue = "" }
        refreshLayout()
    }

    @objc private func showPeople() {
        window?.makeFirstResponder(input)
        guard !input.hasMarkedText() else { return }
        if CommentMention.query(in: input.string, selection: input.selectedRange()) == nil {
            let range = input.selectedRange()
            guard let start = Range(range, in: input.string)?.lowerBound else { return }
            let space = input.string[..<start].last.map { !$0.isWhitespace } == true
            input.insertText(space ? " @" : "@", replacementRange: range)
        }
        updateSuggestions()
    }

    @objc private func submit() {
        guard !input.hasMarkedText(), send.isEnabled else { return }
        onSubmit?()
    }

    func confirm() {
        if hasSuggestions { pick() } else { submit() }
    }

    func escape() {
        if query != nil { dismissSuggestions() }
        else { onCancel?() }
    }

    private func updateSuggestions(typing: Bool = false) {
        guard agent == nil, !local, !input.hasMarkedText(),
              let next = CommentMention.query(in: input.string, selection: input.selectedRange()),
              let range = Range(next, in: input.string) else { dismissSuggestions(); return }
        let term = String(input.string[range].dropFirst())
        let opening = query == nil
        query = next
        let selected = matches.indices.contains(index) ? matches[index].member : nil
        matches = people.filter {
            term.isEmpty || $0.member.email.localizedCaseInsensitiveContains(term)
                || ($0.member.isAgent && $0.token.localizedCaseInsensitiveContains(term))
        }
        // The same agent ID can point to a different model after a refresh.
        let lostSelection = !opening && !typing && (selected != nil || index < 0)
        index = matches.firstIndex {
            $0.member.userID == selected?.userID && $0.member.agentRevision == selected?.agentRevision
        } ?? (lostSelection ? -1 : 0)
        if opening { onMention?() }
        showSuggestions()
    }

    private func dismissSuggestions() {
        guard query != nil else { return }
        query = nil
        matches.removeAll()
        showSuggestions()
    }

    func step(_ delta: Int) {
        guard !matches.isEmpty else { return }
        if index < 0 { index = delta > 0 ? 0 : matches.count - 1 }
        else { index = (index + delta + matches.count) % matches.count }
        showSuggestions()
    }

    func fitSuggestions(in room: CGFloat) {
        // Keep a line of text visible below the suggestions, even with a two-line sharing notice.
        let limit = isPopup ? 2 : (room >= 210 ? 4 : (room >= 130 ? 2 : 1))
        guard suggestionLimit != limit else { return }
        suggestionLimit = limit
        if hasSuggestions { showSuggestions() }
    }

    private func showSuggestions() {
        suggestions.forEach { $0.removeFromSuperview() }
        suggestions.removeAll(keepingCapacity: true)
        let start = max(0, index - suggestionLimit + 1)
        for row in matches.indices.dropFirst(start).prefix(suggestionLimit) {
            let member = matches[row].member
            let label = (member.isAgent ? "AI · " : "") + member.accountLabel(in: directory ?? [])
            let item = WorkspaceButton(label, target: self, action: #selector(selectPerson(_:)))
            item.refusesFirstResponder = true
            item.tag = row
            item.toolTip = label
            item.setAccessibilityLabel(label + (row == index ? " · 선택됨" : ""))
            item.isBordered = false
            item.alignment = .left
            item.imagePosition = .imageLeading
            let icon = member.isAgent ? "sparkles" : "person.crop.circle"
            item.image = NSImage(systemSymbolName: row == index ? "chevron.right.circle.fill" : icon,
                                 accessibilityDescription: nil)
            item.contentTintColor = row == index ? .controlAccentColor : .secondaryLabelColor
            item.font = .r6Font(ofSize: 13, weight: row == index ? .semibold : .regular)
            item.cell?.lineBreakMode = .byTruncatingMiddle
            suggestions.append(item)
            addSubview(item)
        }
        updateButtons()
    }

    @objc private func selectPerson(_ sender: NSButton) {
        guard suggestions.contains(where: { $0 === sender }) else { return }
        index = sender.tag
        pick()
    }

    func pick() {
        guard matches.indices.contains(index), let query, !input.hasMarkedText(),
              CommentMention.query(in: input.string, selection: input.selectedRange()) == query else { return }
        let person = matches[index]
        let ids = draft.mentions
        guard ids.contains(person.member.userID) || ids.count < 16 else { NSSound.beep(); return }
        // Joining or leaving can switch a picked name between a short label and a full email.
        if !chosen.contains(where: person.isSamePick) { chosen.append(person) }
        window?.makeFirstResponder(input)
        input.insertText(person.token + " ", replacementRange: query)
        let range = NSRange(location: query.location, length: person.token.utf16.count)
        guard let span = Range(range, in: input.string), input.string[span] == person.token else { return }
        if let storage = input.textStorage {
            CommentDraft.mark(range, for: person.member.userID, revision: person.member.agentRevision, in: storage)
            // insertText notifies the delegate before the picked mention has its attributes.
            if person.member.isAgent { updateButtons() }
        }
        dismissSuggestions()
    }
}
