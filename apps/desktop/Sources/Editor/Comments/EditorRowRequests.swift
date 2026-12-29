import AppKit

/// A picker exists only for a typed @ in this editor. Revisiting, pasting or undoing text never opens one.
@MainActor
final class EditorRowRequests {
    var onOpen: (() -> Void)?
    var canPick: ((CommentMention) -> Bool)?
    var onPick: ((CommentAnchor, CommentMention) -> Void)? {
        didSet { if onPick == nil { close() } }
    }
    private(set) var uniqueAgents = [CommentMention]()
    var choices = [CommentMention]() {
        didSet {
            guard choices != oldValue else { return }
            uniqueAgents = CommentMention.uniqueAgents(in: choices)
            if picker != nil { update(typing: false) }
        }
    }

    private var picker: RowRequestPicker?
    private var matches = [CommentMention]()
    private var index: Int?
    private var requiresSelection = false
    private(set) var handlingMarkedKey = false
    var isOpen: Bool { picker != nil }
    var selected: CommentMention? { index.map { matches[$0] } }
    var buttons: [WorkspaceButton] { picker?.buttons ?? [] }

    func start(in editor: OutlineEditor, input: Any, replacing range: NSRange) -> Int? {
        guard onPick != nil, let input = (input as? String) ?? (input as? NSAttributedString)?.string,
              input == "@", editor.canFollow, editor.selectedRanges.count == 1 else { return nil }
        let caret = editor.selectedRange()
        guard caret.length == 0, range.location == NSNotFound || range == caret else { return nil }
        return caret.location
    }

    func open(in editor: OutlineEditor, at start: Int) {
        guard editor.rowRequestQuery(at: start) != nil else { return }
        close()
        let picker = RowRequestPicker(in: editor, at: start)
        self.picker = picker
        editor.addSubview(picker, positioned: .above, relativeTo: nil)
        update()
        if isOpen { onOpen?() }
    }

    func close() {
        picker?.superview?.needsDisplay = true
        picker?.removeFromSuperview()
        picker = nil
        index = nil
        requiresSelection = false
        matches.removeAll()
    }

    // Keep the trigger for the committed Korean syllable, but never accept a pick during composition.
    func suspend() { picker?.isHidden = true }

    // AppKit can commit marked text and then dispatch Return for the same physical key.
    func handleMarkedKey(_ input: () -> Void) {
        let outer = handlingMarkedKey
        handlingMarkedKey = true
        defer { handlingMarkedKey = outer }
        input()
    }

    func update(typing: Bool = true) {
        guard let picker, let editor = picker.superview as? OutlineEditor else { return }
        guard !editor.hasMarkedText(), editor.composition.pending == nil else { return }
        guard let query = editor.rowRequestQuery(at: picker.start) else { close(); return }
        let term = String(query.token.dropFirst())
        let prior = selected
        matches = choices.filter {
            term.isEmpty || $0.member.email.localizedCaseInsensitiveContains(term)
                || ($0.member.isAgent && $0.token.localizedCaseInsensitiveContains(term))
        }
        // A refresh must not silently select someone else or an updated model.
        index = prior.flatMap { previous in matches.firstIndex { $0.member == previous.member } }
        if typing { requiresSelection = false }
        else if prior != nil && index == nil { requiresSelection = true }
        if index == nil && !requiresSelection { index = matches.indices.first }
        picker.isHidden = false
        picker.show(matches, selected: index, directory: choices.map(\.member))
    }

    func step(up: Bool) -> Bool {
        if handlingMarkedKey { return true }
        guard let picker, !picker.isHidden, !matches.isEmpty else { return false }
        requiresSelection = false
        let last = matches.count - 1
        if let index {
            self.index = up ? (index == 0 ? last : index - 1) : (index == last ? 0 : index + 1)
        } else {
            index = up ? last : 0
        }
        picker.show(matches, selected: index, directory: choices.map(\.member))
        return true
    }

    @discardableResult
    func pick(_ button: WorkspaceButton? = nil) -> Bool {
        if handlingMarkedKey { return true }
        guard let picker, let editor = picker.superview as? OutlineEditor else { return false }
        guard !picker.isHidden, !editor.hasMarkedText(), editor.composition.pending == nil else { return true }
        if let button {
            guard buttons.contains(where: { $0 === button }), matches.indices.contains(button.tag) else { return true }
            index = button.tag
        }
        guard !matches.isEmpty else { close(); return false }
        guard let selected else {
            editor.warn("멤버가 바뀌었습니다. ↑↓로 다시 선택하세요.")
            return true
        }
        guard canPick?(selected) != false, self.picker === picker,
              self.selected?.member == selected.member, let onPick,
              let query = editor.rowRequestQuery(at: picker.start) else {
            close()
            editor.warn("문서 또는 멤버가 바뀌었습니다. 다시 선택하세요.")
            return true
        }
        close()
        if let anchor = editor.insertRowMention(selected, at: query.range) {
            onPick(anchor, selected)
        }
        return true
    }
}

extension OutlineEditor {
    fileprivate func rowRequestQuery(at start: Int) -> (range: NSRange, token: String)? {
        let caret = selectedRange()
        guard canFollow, canEditVisibleRows, !isOutlineMode, workspace != nil, window?.firstResponder === self,
              selectedRanges.count == 1, caret.length == 0, start >= 0, caret.location > start,
              caret.location - start <= 513, caret.location <= textStorage?.length ?? 0 else { return nil }
        let line = lines[line(at: start)]
        let row = outline.rows[line.row]
        let local = NSRange(location: caret.location - line.start, length: 0)
        guard row.style != .code, let query = CommentMention.query(in: row.text, selection: local),
              query.location == start - line.start,
              !row.runs.contains(where: {
                  ($0.style.href != nil || $0.style.marks & InlineStyle.code != 0)
                      && NSIntersectionRange($0.range, query).length > 0
              })
        else { return nil }
        return (NSRange(location: start, length: query.length), (row.text as NSString).substring(with: query))
    }

    fileprivate func insertRowMention(_ selected: CommentMention, at query: NSRange) -> CommentAnchor? {
        let line = lines[line(at: query.location)]
        let row = outline.rows[line.row]
        guard let workspace, let id = workspace.ids[row.id] else { return nil }
        guard row.text.utf16.count - query.length <= CommentAnchor.maxBytes else {
            warn("인용할 행을 16 KiB 이내로 줄여 주세요.")
            return nil
        }
        let source = workspace.commentText(row)
        let local = NSRange(location: query.location - line.start, length: query.length)
        guard let span = Range(local, in: source) else { return nil }
        // Apply the same word boundary as a comment mention, including the lookahead after a dot.
        let following = source[span.upperBound...].prefix(2)
        let needsSpace = selected.matches(in: selected.token + following).isEmpty
        let replacement = selected.token + (needsSpace ? " " : "")
        let quote = source.replacingCharacters(in: span, with: replacement)
        let tag = NSRange(location: local.location, length: selected.token.utf16.count)
        guard let anchor = selected.rowAnchor(rowID: id, text: quote, range: tag) else {
            warn("인용할 수 없는 행입니다. 16 KiB 이내로 줄여 주세요.")
            return nil
        }
        do { replace(query, with: try workspace.literal(replacement)) }
        catch { warn(error.localizedDescription); return nil }
        guard let current = currentRowCommentAnchor, current.segments.first?.rowID == id,
              current.quote.utf8.elementsEqual(quote.utf8) else { return nil }
        assert(anchor.withoutSelection == nil)
        return anchor
    }
}
