import AppKit

@MainActor
func checkLiveEditorFont() throws {
    let configured = AppSettings.editorFont
    defer { AppSettings.editorFont = configured }
    AppSettings.editorFont = EditorFont()
    let rows = [
        WorkspaceRow(depth: 0, content: [.init(type: .style, style: .heading1), .init(type: .text, text: "제목")]),
        WorkspaceRow(depth: 1, content: [.init(type: .text, text: "접힌 자식")]),
        WorkspaceRow(depth: 0, content: [.init(type: .style, style: .checked), .init(type: .text, text: "Do"),
                                         .init(type: .text, text: "n", marks: InlineStyle.bold),
                                         .init(type: .text, text: "e", marks: InlineStyle.code)]),
        WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code, language: "swift"),
                                         .init(type: .text, text: "let x = 1")])
    ]
    try editor.loadWorkspace(rows)
    editor.collapseRow(nil)
    precondition(editor.lines.map(\.row) == [0, 2, 3])
    let storage = editor.textStorage!
    func font(at line: Int, offset: Int = 0) -> NSFont {
        let index = editor.lines[line].start.advanced(by: offset)
        return storage.attribute(.font, at: index, effectiveRange: nil) as! NSFont
    }
    func checkParagraph(_ view: OutlineEditor, at line: Int, minimum: CGFloat, spacing: CGFloat) {
        let start = view.lines[line].start
        let storage = view.textStorage!
        let value = start == storage.length ? view.typingAttributes[.paragraphStyle]
            : storage.attribute(.paragraphStyle, at: start, effectiveRange: nil)
        let style = value as! NSParagraphStyle
        precondition(style.maximumLineHeight == 0)
        precondition(abs(style.minimumLineHeight - minimum) < 0.01, "줄 높이 \(style.minimumLineHeight) ≠ \(minimum)")
        precondition(abs(style.paragraphSpacing - spacing) < 0.01, "문단 간격 \(style.paragraphSpacing) ≠ \(spacing)")
    }
    let selections = [NSRange(location: 0, length: 1), NSRange(location: editor.lines[1].start, length: 2)]
    editor.setSelectedRanges(selections.map(NSValue.init(range:)), affinity: .downstream, stillSelecting: false)
    AppSettings.editorFont = EditorFont(size: 20)
    precondition(abs(font(at: 0).pointSize - 35.56) < 0.01)
    checkAppFont(font(at: 1), size: 20, hangul: "NanumSquareNeo-bRg")
    let family = "Menlo"
    AppSettings.editorFont = EditorFont(family: family, size: 20)
    precondition(font(at: 1).familyName == family && font(at: 1).pointSize == 20)
    precondition(font(at: 1, offset: 2) == .r6Font(ofSize: 20, weight: .bold, family: family))
    precondition(font(at: 1, offset: 3) == .monospacedSystemFont(ofSize: 18, weight: .regular))
    let hangul = CTFontCreateForString(font(at: 1), "한" as CFString, CFRange(location: 0, length: 1)) as NSFont
    precondition(hangul.fontName == "NanumSquareNeo-bRg")
    precondition(font(at: 2) == .monospacedSystemFont(ofSize: 16, weight: .regular))
    precondition(storage.attribute(.strikethroughStyle, at: editor.lines[1].start, effectiveRange: nil) != nil)
    precondition(editor.lines.map(\.row) == [0, 2, 3] && editor.selectedRanges.map(\.rangeValue) == selections)
    let unchanged = try editor.workspaceRows()
    precondition(unchanged == rows && window.undoManager?.canUndo == false)

    let other = OutlineEditor(frame: editor.frame)
    precondition(other.rowFont == font(at: 1))
    AppSettings.editorFont = EditorFont(size: 12)
    try other.loadWorkspace(rows)
    checkParagraph(other, at: 1, minimum: 16, spacing: 6)
    checkParagraph(editor, at: 1, minimum: 16, spacing: 38)
    AppSettings.editorFont = EditorFont(size: 24)
    checkParagraph(other, at: 1, minimum: 32, spacing: 8)
    checkParagraph(editor, at: 0, minimum: 32, spacing: 8)
    checkParagraph(editor, at: 1, minimum: 32, spacing: 38)
    checkParagraph(editor, at: 2, minimum: 24, spacing: 14)
    AppSettings.editorFont = EditorFont()
    checkParagraph(other, at: 1, minimum: 24, spacing: 6)

    try editor.load(Outline().data())
    AppSettings.editorFont = EditorFont(size: 16)
    checkAppFont(editor.typingAttributes[.font] as? NSFont, size: 16, hangul: "NanumSquareNeo-bRg")
    checkParagraph(editor, at: 0, minimum: 21.33, spacing: 6)
    type("A")
    mark("ㅎ")
    let marked = editor.markedRange()
    let caret = editor.selectedRange()
    AppSettings.editorFont = EditorFont(size: 19)
    AppSettings.editorFont = EditorFont(size: 22)
    precondition(editor.hasMarkedText() && editor.markedRange() == marked && editor.selectedRange() == caret)
    precondition(font(at: 0).pointSize == 16 && editor.string == "Aㅎ")
    precondition(other.rowFont.pointSize == 22)
    checkParagraph(editor, at: 0, minimum: 21.33, spacing: 6)
    checkParagraph(other, at: 1, minimum: 29.33, spacing: 7.33)
    mark("한")
    type("한")
    precondition(!editor.hasMarkedText() && editor.string == "A한")
    try check("A한")
    checkAppFont(font(at: 0), size: 22, hangul: "NanumSquareNeo-bRg")
    precondition(storage.attribute(.font, at: 1, effectiveRange: nil) as? NSFont == font(at: 0))
    checkParagraph(editor, at: 0, minimum: 29.33, spacing: 7.33)
    print("편집기 글꼴과 줄 높이 변경, 접기와 다중 선택 유지, 한글 조합 후 반영 통과")
}
