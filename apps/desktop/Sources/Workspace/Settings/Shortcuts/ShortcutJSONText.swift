import AppKit

/// AppKit can finish composition and then forward the same Return or Escape.
final class ShortcutJSONInput: NSTextView {
    private let history = UndoManager()
    override var undoManager: UndoManager? { history }
    private var composingAtKeyDown = false
    var onCancel: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        composingAtKeyDown = hasMarkedText()
        defer { composingAtKeyDown = false }
        super.keyDown(with: event)
    }

    override func doCommand(by selector: Selector) {
        if composingAtKeyDown || hasMarkedText() {
            switch selector {
            case #selector(insertNewline(_:)):
                if hasMarkedText() { unmarkText() }
            case #selector(cancelOperation(_:)):
                if hasMarkedText() { insertText("", replacementRange: markedRange()) }
            default: super.doCommand(by: selector)
            }
            return
        }
        if selector == #selector(cancelOperation(_:)) { onCancel?() }
        else { super.doCommand(by: selector) }
    }
}

@MainActor
func shortcutJSONScroll(_ view: NSTextView, editable: Bool) -> AppScrollView {
    let scroll = AppScrollView(frame: NSRect(x: 0, y: 0, width: 480, height: 88))
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    view.frame.size = scroll.contentSize
    view.minSize = .zero
    view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    view.autoresizingMask = [.width]
    view.isVerticallyResizable = true
    view.isHorizontallyResizable = false
    view.textContainer?.widthTracksTextView = true
    view.textContainerInset = NSSize(width: 8, height: 8)
    view.drawsBackground = false
    view.isRichText = false
    view.importsGraphics = false
    view.isEditable = editable
    view.isSelectable = true
    view.allowsUndo = editable
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.isAutomaticTextReplacementEnabled = false
    view.isAutomaticSpellingCorrectionEnabled = false
    view.isContinuousSpellCheckingEnabled = false
    view.isGrammarCheckingEnabled = false
    view.isAutomaticLinkDetectionEnabled = false
    view.isAutomaticDataDetectionEnabled = false
    view.font = editable ? .monospacedSystemFont(ofSize: 13, weight: .regular) : .r6Font(ofSize: 12)
    view.textColor = .padoInk
    scroll.documentView = view
    return scroll
}

var shortcutJSONGuide: String {
    """
    배열 안에 단축키를 추가하세요. 명령 ID 앞에 -를 붙이면 해당 기본 단축키를 해제합니다.
    [
      {"key":"cmd+d", "command":"-pane.splitRight"},
      {"key":"cmd+j cmd+d", "command":"pane.splitRight", "when":"editorTextFocus && !editorReadonly"}
    ]
    when을 생략하면 항상 적용됩니다. !, &&, ||, 괄호를 조합하거나 ==, !=, <, <=, >, >=, =~ 로 비교하세요.
    공백이 있는 값은 작은따옴표로 묶으세요. 예를 들어 editorHasSelection && canEdit는 편집 가능한 본문의 선택 영역에 적용됩니다.
    JSON으로 저장하면 주석과 들여쓰기가 유지됩니다. 표에서 변경하면 들여쓰기를 정리하고 주석을 해당 규칙 위로 모읍니다.

    사용할 수 있는 조건 키
    \(CommandWhen.keys.sorted().joined(separator: ", "))
    """
}
