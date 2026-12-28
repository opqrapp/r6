import AppKit

/// One contiguous text selection may cross a collapsed branch. Only its visible
/// lines participate. Inline formatting excludes the paragraph separators.
@MainActor
struct SelectionFormatting {
    typealias Action = SelectionFormatBar.Action
    private static let bits: [Action: Int] = [
        .bold: InlineStyle.bold, .italic: InlineStyle.italic,
        .strike: InlineStyle.strike, .code: InlineStyle.code
    ]
    private(set) var rowStyle: RowStyle?
    private(set) var states: [Action: NSControl.StateValue] = [:]
    private(set) var disabled: [Action: String] = [:]
    private(set) var link: String?
    let range: NSRange
    private var spans: [(row: Int, range: NSRange)] = []

    init?(_ editor: OutlineEditor) {
        guard editor.canEditVisibleRows, editor.canFollow, !editor.isOutlineMode,
              editor.selectedRanges.count == 1, let storage = editor.textStorage else { return nil }
        let selection = editor.selectedRange()
        guard selection.length > 0, editor.validSelection([selection], in: storage.mutableString) else { return nil }
        range = selection
        let lines = editor.lineRange(selection)
        rowStyle = editor.lines[lines.lowerBound].controls.style
        var all = InlineStyle.mask
        var any = 0
        var length = 0
        var linked = 0
        var mixedLinks = false
        var blockReason: String?
        for i in lines {
            let line = editor.lines[i]
            let row = editor.outline.rows[line.row]
            if row.style != rowStyle { rowStyle = nil }
            if row.style == .code {
                blockReason = "코드 블록에서는 글자 서식을 사용할 수 없습니다."
                if row.text.contains("\u{2028}") {
                    for style in RowStyle.allCases where style != .code {
                        disabled[.row(style)] = "여러 줄 코드 블록은 행을 나눈 뒤 변경하세요."
                    }
                }
            } else if !row.runs.isEmpty {
                disabled[.row(.code)] = "이 행의 글자 서식을 먼저 해제하세요."
            }
            let overlap = NSIntersectionRange(selection, editor.textRange(i...i))
            let local = NSRange(location: max(0, overlap.location - line.start), length: overlap.length)
            spans.append((line.row, local))
            guard local.length > 0 else { continue }
            length += local.length
            var covered = 0
            for run in row.runs {
                let count = NSIntersectionRange(run.range, local).length
                guard count > 0 else { continue }
                covered += count
                all &= run.style.marks
                any |= run.style.marks
                if let href = run.style.href {
                    if let link, link != href { mixedLinks = true }
                    link = href
                    linked += count
                }
            }
            if covered != local.length { all = 0 }
        }
        guard length > 0 else { return nil }
        if editor.workspace?.hasAttachments == true {
            storage.enumerateAttribute(.attachment, in: selection) { attachment, _, stop in
                if attachment != nil {
                    blockReason = "첨부를 제외하고 글자를 선택하세요."
                    stop.pointee = true
                }
            }
        }
        for (action, bit) in Self.bits {
            states[action] = all & bit != 0 ? .on : (any & bit != 0 ? .mixed : .off)
            disabled[action] = blockReason
        }
        if mixedLinks || linked != length { link = nil }
        states[.link] = link != nil ? .on : (linked > 0 ? .mixed : .off)
        disabled[.link] = blockReason
    }

    // Scan the row so a selected URL prefix never looks like a complete address.
    func automaticLink(in editor: OutlineEditor) -> String? {
        guard disabled[.link] == nil, spans.count == 1, let span = spans.first,
              span.range.length == range.length else { return nil }
        let row = editor.outline.rows[span.row]
        let runs = states[.link] == .off ? row.runs : row.styling(span.range) { InlineStyle(marks: $0.marks) }
        let links = DetectedWebLink.detect(in: row.text, excluding: runs)
        // Removing a manual link on part of a URL can restore the whole URL.
        if states[.link] == .on {
            return links.first { NSIntersectionRange($0.range, span.range) == span.range }?.href
        }
        return links.first { $0.range == span.range }?.href
    }

    // Publish once for all rows. A repeated choice leaves both undo stacks intact.
    func applying(_ action: Action, to editor: OutlineEditor, href: String? = nil) throws {
        guard disabled[action] == nil, action != .comment else { return }
        let original = editor.outline
        let tree = try original.copying()
        var changed = false
        for span in spans {
            let row = original.rows[span.row]
            if case .row(let style) = action {
                guard row.style != style else { continue }
                try tree.setStyle(style, at: span.row)
            } else {
                let runs = row.styling(span.range) { old in
                    var style = old
                    if let bit = Self.bits[action] {
                        if states[action] == .on { style.marks &= ~bit }
                        else { style.marks |= bit }
                    } else if action == .link { style.href = href }
                    return style
                }
                guard runs != row.runs else { continue }
                try tree.setRuns(runs, at: span.row)
            }
            changed = true
        }
        guard changed else { return }
        let name = if case .row = action { "행 서식" } else { "글자 서식" }
        editor.replaceTree(tree, at: editor.selection(), name: name, scrollToCaret: false,
                           contentRow: spans.count == 1 ? spans.first?.row : nil)
    }
}
