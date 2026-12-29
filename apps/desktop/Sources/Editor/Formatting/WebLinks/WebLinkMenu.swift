import AppKit

/// A context click targets the glyph, independently of the text selected before AppKit opens its menu.
private struct WebLinkMenuTarget {
    weak var outline: Outline?
    let edit: WebLinkEdit
    let index: Int
    let selection: NSRange
}

extension OutlineEditor: NSTextViewDelegate {
    func textView(_ textView: NSTextView, willDisplayToolTip tooltip: String, forCharacterAt index: Int) -> String? {
        guard canEditWebLink(at: index) else { return tooltip }
        return tooltip + "\n우클릭으로 " + WebLinkCommands.edit.current.toolTip
    }

    func webLinkMenuItems(at point: NSPoint) -> [NSMenuItem] {
        guard let index = webLinkButtonIndex(at: point) ?? webLinkText(at: point)?.index,
              canEditWebLink(at: index), let edit = WebLinkEdit(self, at: index) else { return [] }
        let hit = WebLinkMenuTarget(outline: outline, edit: edit, index: index, selection: selectedRange())
        let items = [
            WebLinkCommands.edit.current.menuItem(action: #selector(editWebLink(_:))),
            NSMenuItem(title: "링크 해제", action: #selector(unlinkWebLink(_:)), keyEquivalent: "")
        ]
        for item in items {
            item.target = self
            item.representedObject = hit
        }
        return items
    }

    func validateWebLinkCommand(_ sender: Any?) -> Bool {
        guard let hit = (sender as? NSMenuItem)?.representedObject as? WebLinkMenuTarget else {
            return canEditWebLink(at: nil)
        }
        // Folds and in-place edits can change the link at the same offset without replacing the tree.
        return hit.outline === outline && canEditWebLink(at: hit.index) && WebLinkEdit(self, at: hit.index) == hit.edit
    }

    @objc func editWebLink(_ sender: Any?) {
        guard let edit = webLinkTarget(for: sender) else { return }
        selectionTools?.beginWebLinkEdit(edit)
    }

    @objc func unlinkWebLink(_ sender: NSMenuItem) {
        guard let edit = webLinkTarget(for: sender),
              let selection = SelectionFormatting(self, target: edit.range) else { return }
        do {
            try selection.applying(.link, to: self, href: nil)
        } catch { warn(error.localizedDescription) }
    }

    private func webLinkTarget(for sender: Any?) -> WebLinkEdit? {
        guard window?.firstResponder === self, validateWebLinkCommand(sender) else { return nil }
        guard let hit = (sender as? NSMenuItem)?.representedObject as? WebLinkMenuTarget else {
            let edit = WebLinkEdit(self, range: selectedRange())
            if edit == nil { warn("편집할 링크 하나를 선택하세요.") }
            return edit
        }
        if hit.selection != selectedRange(), let storage = textStorage,
           validSelection([hit.selection], in: storage.mutableString) {
            setSelectedRange(hit.selection)
        }
        return hit.edit
    }
}
