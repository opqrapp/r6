import AppKit

final class CommentComposer: NSView, NSTextViewDelegate {
    let input = CommentInput(frame: .zero)
    private let scroll = AppScrollView()
    private let placeholder = NSTextField(labelWithString: "")
    private let mention = WorkspaceButton()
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
    private var needsHint = false
    private var editing = false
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
    private var suggestionHeight: CGFloat {
        guard !suggestions.isEmpty else { return 0 }
        return CGFloat(suggestions.count) * suggestionRowHeight + CGFloat(suggestions.count - 1) + 8
    }
    var preferredHeight: CGFloat { (isPopup ? 84 : 94) + suggestionHeight }
    var compactPopupHeight: CGFloat? { !needsHint && !hasSuggestions ? 34 : nil }
    // The shortest split leaves 54pt below the header for one choice and the input.
    var compactPaneHeight: CGFloat { needsHint ? suggestionRowHeight + 29 : 34 }

    func paneHeight(in room: CGFloat, hint: CGFloat) -> CGFloat {
        let fieldHeight = room - suggestionHeight - hint - 40
        if fieldHeight < 24 || (room < 134 && !needsHint) {
            return compactPaneHeight
        }
        return min(room, preferredHeight + hint)
    }

    override var isFlipped: Bool { true }

    // Keep long hints visible above the buttons on a narrow sidebar.
    func hintRowHeight(for width: CGFloat) -> CGFloat {
        guard !isPopup, needsHint, hint.fittingSize.width > width - 77 else { return 0 }
        return 32
    }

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
        for view in [placeholder, scroll, mention, hint, send] { addSubview(view) }
        for (button, symbol, title, action) in [
            (mention, "at", "멤버 멘션", #selector(showPeople)),
            (send, "arrow.up.circle.fill", "전송 (Return)", #selector(submit))
        ] {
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

    override func layout() {
        super.layout()
        let width = bounds.width
        let compact = (isPopup ? compactPopupHeight : compactPaneHeight) == bounds.height
        let changed = scroll.hasVerticalScroller == compact
        let y = compact ? (needsHint ? suggestionRowHeight : 3) : bounds.height - 33
        mention.frame = NSRect(x: 5, y: y, width: 28, height: 28)
        send.frame = NSRect(x: width - 36, y: y, width: 30, height: 28)
        hint.isHidden = compact && (hasSuggestions || !needsHint)
        // A legacy scrollbar appearing after layout can rewrap the caret below the only visible line.
        if changed { scroll.hasVerticalScroller = !compact }
        input.toolTip = compact ? hint.stringValue : nil
        input.setAccessibilityHelp(input.toolTip)
        for (row, button) in suggestions.enumerated() {
            let offset = CGFloat(row) * (suggestionRowHeight + 1)
            button.frame = NSRect(x: 6, y: offset, width: max(0, width - 12), height: suggestionRowHeight)
        }
        if compact {
            hint.frame = NSRect(x: 6, y: 0, width: max(0, width - 12), height: suggestionRowHeight)
            let x = mention.frame.maxX
            scroll.frame = NSRect(x: x, y: y, width: max(0, send.frame.minX - x), height: 28)
        } else {
            let top = suggestionHeight
            let extra = hintRowHeight(for: width)
            scroll.frame = NSRect(x: 1, y: top + 5, width: max(0, width - 2),
                                  height: max(0, bounds.height - top - 40 - extra))
            hint.frame = extra > 0 ? NSRect(x: 9, y: y - extra, width: max(0, width - 18), height: extra)
                                 : NSRect(x: 37, y: y + 6, width: max(0, width - 77), height: 17)
        }
        placeholder.frame = NSRect(x: scroll.frame.minX + 9, y: scroll.frame.minY + 4,
                                   width: max(0, scroll.frame.width - 20), height: 20)
        if changed && !input.hasMarkedText() { input.scrollRangeToVisible(input.selectedRange()) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !isPopup else { return }
        let y = scroll.frame.minY - 5
        let rect = NSRect(x: 0, y: y, width: bounds.width, height: bounds.height - y)
        let outline = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 11, yRadius: 11)
        NSColor.separatorColor.setStroke()
        outline.stroke()
    }

    func restore(_ draft: CommentDraft, reply: Bool, editing: Bool = false) {
        if input.hasMarkedText() { input.unmarkText() }
        self.editing = editing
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
        placeholder.stringValue = editing ? "댓글 수정…" : (reply ? "답글 남기기…" : "댓글 남기기…")
        input.setAccessibilityLabel(editing ? "댓글 수정" : (reply ? "답글" : "새 댓글"))
        send.toolTip = editing ? "수정 저장 (Return)" : "전송 (Return)"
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

    private func updateButtons(suggestionCountChanged: Bool = false) {
        let body = input.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let tooLarge = body.utf8.count > 16 << 10
        let mentionsAgent = !tooLarge && chosen.contains { $0.member.isAgent }
            && draft.recipients.contains { $0.member.isAgent }
        // A partially typed name isn't a mention until a member has been chosen.
        send.isEnabled = !body.isEmpty && !tooLarge && query == nil
        placeholder.isHidden = !input.string.isEmpty
        let previousHint = hint.stringValue
        hint.textColor = tooLarge ? .systemRed : .secondaryLabelColor
        if tooLarge { hint.stringValue = "16 KiB를 초과했습니다" }
        else if hasSuggestions && index < 0 { hint.stringValue = "멤버가 바뀌었습니다. ↑↓로 다시 선택" }
        else if hasSuggestions { hint.stringValue = "↑↓ 선택 \(index + 1)/\(matches.count) · Return 확정" }
        else if query != nil { hint.stringValue = people.isEmpty ? "다른 멤버 없음 · Esc 닫기" : "일치하는 멤버 없음 · Esc 닫기" }
        else if editing && mentionsAgent { hint.stringValue = "AI 호출은 새 답글에서만 가능합니다" }
        else if mentionsAgent { hint.stringValue = "AI 변경 제안은 확인 후 적용" }
        else { hint.stringValue = local ? "이 Mac에만 저장" : "⇧Return 줄바꿈" }
        // Even a query with zero matches needs space for its explanation.
        needsHint = tooLarge || query != nil || mentionsAgent
        if suggestionCountChanged || hint.stringValue != previousHint {
            superview?.needsLayout = true
            needsLayout = true
            onHeightChange?()
        }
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
        if input.hasMarkedText() { input.unmarkText() }
        if send.isEnabled { onSubmit?() }
    }

    func confirm() {
        if hasSuggestions { pick() } else { submit() }
    }

    func escape() {
        if query != nil { dismissSuggestions() }
        else { onCancel?() }
    }

    private func updateSuggestions(typing: Bool = false) {
        guard !local, !input.hasMarkedText(),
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
        let previousCount = suggestions.count
        suggestions.forEach { $0.removeFromSuperview() }
        suggestions.removeAll(keepingCapacity: true)
        let start = max(0, index - suggestionLimit + 1)
        for row in matches.indices.dropFirst(start).prefix(suggestionLimit) {
            let member = matches[row].member
            let label = (member.isAgent ? "AI · " : "") + member.accountLabel(in: directory ?? [])
            let item = WorkspaceButton(label, target: self, action: #selector(selectPerson(_:)))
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
        needsLayout = true
        needsDisplay = true
        updateButtons(suggestionCountChanged: suggestions.count != previousCount)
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
