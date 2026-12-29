import AppKit

extension CommentPanel {
    func clearTargets() {
        quote = nil
        quotes.removeAll(keepingCapacity: true)
        selectedRow = nil
        matchedRow = nil
    }

    func refreshQuotes(in editor: OutlineEditor, change: WorkspaceChange = .all) {
        if quotes.isEmpty { quote?.refresh(in: editor, change: change) }
        for item in quotes { item.refresh(in: editor, change: change) }
    }

    func configureHeader() {
        resolve.isBordered = false
        resolve.font = .r6Font(ofSize: 12, weight: .medium)
        resolve.revealOnHover(in: self)
        expand.revealOnHover(in: self)
        for (button, symbol, title) in [(back, "chevron.left", "토의 목록으로"),
                                        (expand, "sidebar.right", "토의에서 이어 보기"),
                                        (close, "xmark", "토의 닫기"),
                                        (retry, "arrow.clockwise", "댓글 전송 다시 시도")] {
            button.isBordered = false
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageOnly
            button.toolTip = title
            button.setAccessibilityLabel(title)
            button.contentTintColor = .secondaryLabelColor
        }
    }

    func setHeader(listing: Bool, editing: Bool, canEdit: Bool, resolved: Bool?) {
        back.isHidden = listing || (!editing && (isPopup || selectedRow != nil))
        back.toolTip = editing ? "수정 취소" : "토의 목록으로"
        back.setAccessibilityLabel(back.toolTip)
        close.isHidden = isPopup
        resolve.isHidden = !canEdit || resolved == nil || selectedRow != nil
        guard let resolved else { return }
        resolve.title = resolved ? " 다시 열기" : " 해결"
        resolve.toolTip = resolved ? "토의 다시 열기" : "토의 해결"
        resolve.setAccessibilityLabel(resolve.toolTip)
        resolve.image = NSImage(systemSymbolName: resolved ? "arrow.uturn.backward.circle" : "checkmark.circle",
                                accessibilityDescription: nil)
        resolve.contentTintColor = resolved ? .controlAccentColor : .secondaryLabelColor
    }

    func placeHeader(_ title: NSTextField, width w: CGFloat) -> (CGFloat, CGFloat) {
        let narrow = w < Self.regularWidth
        let y: CGFloat = isPopup ? 9 : 5
        back.frame = NSRect(x: narrow ? 4 : 7, y: y, width: 26, height: 25)
        let margin: CGFloat = narrow ? 4 : 12
        close.frame = NSRect(x: w - margin - 26, y: y, width: 26, height: 25)
        expand.frame = close.frame
        resolve.imagePosition = narrow || isPopup || selectedRow != nil ? .imageOnly : .imageLeading
        let actionWidth = resolve.imagePosition == .imageOnly ? 26 : resolve.fittingSize.width + 4
        let trailing = close.frame.minX
        resolve.frame = NSRect(x: trailing - (narrow ? 2 : 6) - actionWidth, y: y, width: actionWidth, height: 25)
        let x: CGFloat = back.isHidden ? 16 : (narrow ? 32 : 38)
        let end = resolve.isHidden ? trailing : resolve.frame.minX
        title.frame = NSRect(x: x, y: y + 2, width: max(0, end - x - 4), height: 23)
        return (x, end)
    }

    func endEditingForReadOnly(returningTo editor: OutlineEditor?) {
        if composer.input.hasMarkedText() { composer.input.unmarkText() }
        if window?.firstResponder === composer.input { window?.makeFirstResponder(editor) }
    }

    func focusInput(_ focus: Bool, returningTo editor: OutlineEditor?) {
        if focus && !composer.isHidden {
            window?.makeFirstResponder(composer.input)
        } else if !isPopup && (focus || editor?.isHiddenOrHasHiddenAncestor == true) {
            window?.makeFirstResponder(self)
        } else {
            window?.makeFirstResponder(editor?.isHiddenOrHasHiddenAncestor == true ? nil : editor)
        }
    }

    func collapseReply(in screen: CommentScreen) -> Bool {
        guard case .thread = screen, window?.firstResponder === composer.input else { return false }
        window?.makeFirstResponder(self)
        return composer.focusReply()
    }
}
