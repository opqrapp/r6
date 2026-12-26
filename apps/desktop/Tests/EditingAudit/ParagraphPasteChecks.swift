import AppKit

// Select complete paragraphs in two documents. The following row is never
// part of the replacement, even when it is empty or contains several code lines.
@MainActor
func checkParagraphPastes() throws {
    let workspace = view.workspaceID
    let motion = view.allowsMotion
    view.workspaceID = UUID().uuidString
    view.allowsMotion = false
    defer {
        view.workspaceID = workspace
        view.allowsMotion = motion
    }

    func row(_ style: RowStyle, _ text: String, depth: Int = 0, file: Bool = false) -> WorkspaceRow {
        var parts: [WorkspacePart] = []
        if style != .normal {
            parts.append(.init(type: .style, style: style, language: style == .code ? "swift" : nil))
        }
        if !text.isEmpty { parts.append(.init(type: .text, text: text)) }
        if file { parts.append(.init(type: .file, assetID: "file", name: "자료.pdf")) }
        return WorkspaceRow(depth: depth, content: parts)
    }

    func paragraphs(_ rows: [WorkspaceRow]) -> [ClosedRange<Int>] {
        let end = rows.count - 1
        return (0..<end).flatMap { start in (start..<end).map { start...$0 } }
    }

    func paste(_ inserted: ArraySlice<WorkspaceRow>, into target: [WorkspaceRow],
               replacing range: ClosedRange<Int>) throws {
        try view.loadWorkspace(target)
        let selected = view.textRange(range, includingBreak: true)
        view.setSelectedRange(selected)
        view.paste(nil)
        let saved = try view.workspaceRows()
        let prefix = target[..<range.lowerBound]
        let suffix = target[(range.upperBound + 1)...]
        let expected = Array(prefix) + inserted + suffix
        precondition(saved.map(\.content) == expected.map(\.content))
        precondition(saved.prefix(prefix.count).elementsEqual(prefix))
        precondition(saved.suffix(suffix.count).map(\.id) == suffix.map(\.id))
        precondition(Set(saved.map(\.id)).count == saved.count)
        let caret = NSRange(location: view.lines[saved.count - suffix.count].start, length: 0)
        precondition(view.selectedRange() == caret)
        view.undo(nil)
        let restored = try view.workspaceRows()
        precondition(restored == target && view.selectedRange() == selected)
        view.redo(nil)
        let repeated = try view.workspaceRows()
        precondition(repeated == saved && view.selectedRange() == caret)
    }

    var cases = 0
    for depth in [0, 1] {
        let source = [
            row(.heading2, "시작"), row(.code, "x\n\tB", depth: depth, file: true), row(.quote, "    인용"),
            row(.checked, "검토", depth: depth), row(.code, "끝\n"), row(.normal, "본문")
        ]
        for last in [row(.normal, "마지막"), row(.code, "Y\nZ"), row(.checked, "")] {
            let target = [
                row(.heading2, "제목"), row(.code, "X\nA", depth: depth, file: true),
                row(.checked, "완료"), row(.normal, "내용", depth: depth), last
            ]
            for from in paragraphs(source) {
                try view.loadWorkspace(source)
                view.setSelectedRange(view.textRange(from, includingBreak: true))
                view.copy(nil)
                for to in paragraphs(target) {
                    try autoreleasepool { try paste(source[from], into: target, replacing: to) }
                    cases += 1
                }
            }
        }
    }
    precondition(cases == 900)
    print("문서 간 문단 붙여넣기와 실행 취소·복귀 \(cases)건 통과")
}
