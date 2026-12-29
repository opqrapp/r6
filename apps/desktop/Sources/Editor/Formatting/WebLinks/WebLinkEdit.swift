import AppKit

/// The link may be larger than the selection, or in a different row after a context click.
/// Keep the real selection for typing, undo, and shared cursors.
struct WebLinkEdit: Equatable {
    let rowID: UInt64
    let link: WebLinkTarget
    let range: NSRange

    @MainActor
    init?(_ editor: OutlineEditor, at index: Int) {
        guard let source = editor.textStorage?.mutableString, (0..<source.length).contains(index) else { return nil }
        self.init(editor, range: source.rangeOfComposedCharacterSequence(at: index))
    }

    @MainActor
    init?(_ editor: OutlineEditor, range: NSRange) {
        guard let storage = editor.textStorage, editor.validSelection([range], in: storage.mutableString) else { return nil }
        let line = editor.lines[editor.line(at: range.location)]
        let row = editor.outline.rows[line.row]
        let local = NSRange(location: line.start.distance(to: range.location), length: range.length)
        guard let link = WebLinkTarget.resolve(in: row, selection: local) else { return nil }
        self.link = link
        rowID = row.id
        self.range = NSRange(location: line.start.advanced(by: link.range.location), length: link.range.length)
        assert(self.range.length > 0 && NSMaxRange(self.range) <= storage.length)
    }

    @MainActor
    func replaceAddressText(_ value: String, in editor: OutlineEditor) throws {
        let index = editor.lines[editor.line(at: range.location)].row
        let original = editor.outline.rows[index]
        assert(original.id == rowID && link.isAutomatic)
        let (updated, replaced) = try link.replacingAutomatic(in: original, with: value)
        guard !updated.text.utf8.elementsEqual(original.text.utf8) else { return }
        guard updated.hasValidRuns,
              try OutlineBuffer.validate(text: updated.text, style: updated.style, language: updated.language) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        let end = link.range.location.advanced(by: value.utf16.count)
        assert(end <= updated.text.utf16.count && updated.id == rowID)
        editor.changeText(updated.text, at: index, before: editor.selection(), restore: .init(rowID, end),
                          replacing: replaced, restoringRuns: updated.runs)
    }
}

extension OutlineEditor {
    // Menu validation can run between keystrokes. Use the rendered destination.
    func canEditWebLink(at index: Int?) -> Bool {
        guard canEditVisibleRows, canFollow, !isOutlineMode, selectedRanges.count == 1,
              selectionTools != nil, let storage = textStorage else { return false }
        func linked(_ offset: Int) -> Bool {
            (0..<storage.length).contains(offset) && storage.attribute(.webLink, at: offset, effectiveRange: nil) != nil
        }
        if let index { return linked(index) }
        let selection = selectedRange()
        if selection.length == 0 {
            return linked(selection.location) || (selection.location > 0 && linked(selection.location.advanced(by: -1)))
        }
        return linked(selection.location) && linked(NSMaxRange(selection).advanced(by: -1))
    }
}
