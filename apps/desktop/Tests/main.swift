import AppKit

final class TestEditor: OutlineEditor {
    private let board = NSPasteboard.withUniqueName()
    override var editingPasteboard: NSPasteboard { board }
}

let app = NSApplication.shared
let isWorktreeCheck = CommandLine.arguments.contains("--check-worktree")
if !isWorktreeCheck {
    try registerEditorTestFonts()
    // The checks process can inherit a saved split from an earlier run.
    // Migration has dedicated defaults suites. Window checks start with one explorer.
    SidebarLayoutModel().save()
}
checkAppBrand(bundled: isWorktreeCheck)
if !isWorktreeCheck, CommandLine.arguments.contains(where: { $0.hasPrefix("--workspace-seed") }),
   !Set(CommandLine.arguments).isDisjoint(with: ["--history-memory", "--explorer-benchmark", "--panes"]) {
    FileHandle.standardError.write(Data("--workspace-seed는 단독 검사 옵션과 함께 쓸 수 없습니다.\n".utf8))
    exit(2)
}
if !isWorktreeCheck, CommandLine.arguments.contains("--history-memory") {
    try benchmarkRetainedHistory()
    exit(EXIT_SUCCESS)
}
// NSDocumentController is a process singleton. Register our subclass before any document activity.
let testSession = AuthSession()
let testDocuments = AuthDocumentController(session: testSession)
precondition(NSDocumentController.shared === testDocuments)
if !isWorktreeCheck, CommandLine.arguments.contains("--explorer-benchmark") {
    checkExplorerPerformance()
    exit(EXIT_SUCCESS)
}
if !isWorktreeCheck, CommandLine.arguments.contains("--panes") {
    Task { @MainActor in
        do {
            try await checkWorkspacePanes()
            if CommandLine.arguments.contains("--benchmark") { try checkPanePerformance() }
            exit(EXIT_SUCCESS)
        } catch {
            FileHandle.standardError.write(Data("패널 검사 실패 \(error)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }
    RunLoop.main.run()
}
if isWorktreeCheck {
    checkEditorFonts(in: OutlineEditor(frame: .zero))
    Task { @MainActor in
        do {
            try await checkWorktreeProfile(session: testSession, documents: testDocuments)
            exit(EXIT_SUCCESS)
        } catch {
            FileHandle.standardError.write(Data("워크트리 검사 실패 \(error)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }
    RunLoop.main.run()
}
checkSeededWorkspace()
checkMainMenu(testDocuments)
checkScrollbarFade()
checkAppScrollView()
try checkCore()
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 480),
                      styleMask: .titled, backing: .buffered, defer: false)
let editor = TestEditor(frame: window.contentView!.bounds)
defer { editor.editingPasteboard.releaseGlobally() }
editor.allowsMotion = !CommandLine.arguments.contains("--no-motion")
window.contentView = editor
window.makeFirstResponder(editor)
let here = NSRange(location: NSNotFound, length: 0)
@MainActor func type(_ text: String) { editor.insertText(text, replacementRange: here) }
@MainActor func mark(_ text: String) {
    editor.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0), replacementRange: here)
}
@MainActor func check(_ text: String, line: UInt = #line) throws {
    let data = try editor.fileData()
    let stored = try Outline(data: data).rows.map(\.text).joined(separator: "\n")
    precondition(stored.utf8.elementsEqual(text.utf8), "line \(line), expected \(text.debugDescription), got \(stored.debugDescription), view \(editor.string.debugDescription)")
}

precondition(editor.textLayoutManager != nil)
try check("")
type("보류")
try check("보류")
editor.insertNewline(nil)
type("결정")
editor.insertNewline(nil)
editor.insertTab(nil)
type("목요일 발")
mark("ㅅ")
mark("소")
mark("송")
try check("보류\n결정\n목요일 발")
type("송")
let meeting = "보류\n결정\n목요일 발송"
try check(meeting)
editor.insertNewline(nil)
try check(meeting + "\n")
editor.undo(nil)
try check(meeting)
editor.redo(nil)
try check(meeting + "\n")
editor.undo(nil)
editor.setSelectedRange(NSRange(location: 5, length: 0))
editor.collapseRow(nil)
precondition(editor.string == "보류\n결정")
editor.moveRowUp(nil)
precondition(editor.string == "결정\n보류")
editor.expandRow(nil)
try check("결정\n목요일 발송\n보류")
editor.undo(nil)
try check(meeting)
precondition(editor.string == meeting)
editor.collapseRow(nil)
editor.setSelectedRange(NSRange(location: 0, length: 5))
type("합친 제목")
try check("합친 제목\n목요일 발송")
editor.undo(nil)
try check(meeting)
print("한글 입력, 줄바꿈, 실행 취소, 접기, 이동 통과")

// Editing through a folded gap must reveal the child without deleting anything.
editor.setSelectedRange(NSRange(location: 3, length: 0))
editor.toggleOutlineMode(nil)
editor.moveRowUp(nil)
editor.toggleOutlineMode(nil)
editor.collapseRow(nil)
precondition(editor.string == "결정\n보류")
editor.setSelectedRange(NSRange(location: 1, length: 3))
type("덮어쓰기")
try check("결정\n목요일 발송\n보류")
precondition(editor.string == "결정\n목요일 발송\n보류")
precondition(window.subtitle.contains("펼쳤습니다"))
editor.setSelectedRange(NSRange(location: 3, length: 8))
type("덮어쓰기")
try check("결정\n덮어쓰기류")
editor.undo(nil)
precondition(editor.selectedRange() == NSRange(location: 3, length: 8))
try check("결정\n목요일 발송\n보류")
editor.setSelectedRange(NSRange(location: 0, length: 0))
editor.collapseRow(nil)
editor.setSelectedRange(NSRange(location: 1, length: 3))
mark("ㄱ")
precondition(!editor.hasMarkedText() && editor.string == "결정\n목요일 발송\n보류")
try check("결정\n목요일 발송\n보류")

try editor.load(Outline().data())
type("회의")
editor.setSelectedRange(NSRange(location: 0, length: 2))
mark("회의")
type("會議")
try check("會議")
editor.undo(nil)
try check("회의")
editor.redo(nil)
try check("會議")
editor.setSelectedRange(NSRange(location: 2, length: 0))
mark("값")
editor.finishComposition()
try check("會議값")
editor.deleteBackward(nil)
try check("會議")
type("\r\n가가👩🏽‍💻\n")
try check("會議\n가가👩🏽‍💻\n")
editor.selectAll(nil)
type("메모")
try check("메모")
editor.undo(nil)
try check("會議\n가가👩🏽‍💻\n")
print("한자 교체, 조합 확정, 여러 행 편집 보호 통과")

try editor.load(Outline().data())
type("A\nB")
editor.setSelectedRange(NSRange(location: 1, length: 0))
mark("ㄱ")
mark("가")
type("가")
try check("A가\nB")
editor.undo(nil)
try check("A\nB")
editor.setSelectedRange(NSRange(location: 3, length: 0))
editor.insertText("한", replacementRange: NSRange(location: 0, length: 1))
try check("한\nB")
editor.undo(nil)
try check("A\nB")
precondition(editor.selectedRange().location == 3)

try editor.load(Outline().data())
type("앞가\n나뒤\n끝")
let spanning = NSRange(location: 1, length: 3)
editor.setSelectedRange(spanning)
mark("ㄱ")
precondition(editor.string == "앞ㄱ뒤\n끝")
mark("고")
precondition(editor.string == "앞고뒤\n끝")
try check("앞가\n나뒤\n끝")
type("고")
try check("앞고뒤\n끝")
editor.undo(nil)
try check("앞가\n나뒤\n끝")
precondition(editor.selectedRange() == spanning)
editor.redo(nil)
try check("앞고뒤\n끝")
precondition(editor.selectedRange() == NSRange(location: 2, length: 0))

try editor.load(Outline().data())
type("발")
mark("ㅅ")
mark("송")
type("송")
editor.insertNewline(nil)
editor.undo(nil)
try check("발송")
editor.undo(nil)
try check("")
editor.redo(nil)
try check("발송")
type("일")
try check("발송일")
type("정")
editor.undo(nil)
try check("발송일")
print("연속 입력을 묶고 줄바꿈과 저장 경계에서 실행 취소 분리 통과")

try editor.load(Outline().data())
type("\n자식")
editor.insertTab(nil)
editor.setSelectedRange(NSRange(location: 0, length: 0))
editor.collapseRow(nil)
precondition(editor.string.isEmpty)
try check("\n자식")
editor.expandRow(nil)
precondition(editor.string == "\n자식")

@MainActor func checkDocument() throws {
    let url = try WorktreeProfile.outlineDirectory().appending(component: UUID().uuidString + ".r6")
    defer { try? FileManager.default.removeItem(at: url) }
    let type = "com.opqrapp.r6.outline"
    let document = OutlineDocument()
    let data = try editor.fileData()
    try document.read(from: data, ofType: type)
    precondition(document.editor.enclosingScrollView?.documentView === document.editor)
    try document.writeSafely(to: url, ofType: type, for: .saveAsOperation)
    let reopened = OutlineDocument()
    try reopened.read(from: url, ofType: type)
    do {
        try reopened.read(from: Data("{}".utf8), ofType: type)
        preconditionFailure("손상된 파일 허용")
    } catch CocoaError.fileReadCorruptFile {}
    let result = try reopened.data(ofType: type)
    precondition(result == data)

    let changed = try Outline()
    try changed.setText("가", at: 0)
    try document.read(from: changed.data(), ofType: type)
    try changed.setText("가", at: 0)
    do {
        try document.editor.verifySaved(changed.data())
        preconditionFailure("저장 검증에서 자모 분해를 허용함")
    } catch CocoaError.fileWriteUnknown {}
    try document.writeSafely(to: url, ofType: type, for: .autosaveInPlaceOperation)
    try document.editor.verifySaved(Data(contentsOf: url))
}
try checkDocument()
print("로컬 파일 저장과 재열기, 손상 파일 거부 통과")

// Untouched paragraphs keep their attributes, even across a structural undo.
try editor.load(Outline().data())
type("앞\n부모\n끝")
let tag = NSAttributedString.Key("test.paragraph")
let storage = editor.textStorage!
storage.addAttribute(tag, value: 1, range: NSRange(location: 0, length: 1))
storage.addAttribute(tag, value: 2, range: NSRange(location: 5, length: 1))
editor.setSelectedRange(NSRange(location: 2, length: 0))
editor.insertNewline(nil)
try check("앞\n\n부모\n끝")
precondition(storage.attribute(tag, at: 0, effectiveRange: nil) as? Int == 1)
precondition(storage.attribute(tag, at: 6, effectiveRange: nil) as? Int == 2)
editor.undo(nil)
try check("앞\n부모\n끝")
precondition(storage.attribute(tag, at: 5, effectiveRange: nil) as? Int == 2)

try checkMarkdownRows()
try checkInputReplacementRules()
try checkEditorInputReplacements()
checkWebLinkDetection()
try checkEditorWebLinks()
checkSelectionFormatPlacement()
try checkSelectionFormatting()
try checkWorkspaceInlineStyles()
try checkPageCommand()
try checkRowFormatting()
try checkVisibleLines()
try checkCodeInput()
try checkCodeBlock()
try checkFocus()
try checkBike()
try checkCaret()
try checkCommentAnchors()
if CommandLine.arguments.contains("--benchmark") { try benchmark() }

try checkWorkspaceStore()
try checkWorkspaceContent()
try checkClipboardImage()
try checkEditorNavigation()
try checkWorkspaceNavigation()
try checkWorkspaceSidebar()
try checkFindMatcher()
try checkWorkspaceWindow()
try checkWorkspacePages()
try checkCommentInbox()
try checkCommentPanel()
try checkCommentPlacement()
try checkWorkspaceApplication()
checkAppUpdates()
checkUpdatePopover()
checkServerDocumentLinks()
try checkWorkspaceSyncUI()
try checkWorkspaceSyncStore()
try checkSyncOutboxEncoding()
try checkWorkspaceSplices()
try checkRowRanks()
try checkWorkspaceRankMigration()
try checkSyncEndpoint()
Task { @MainActor in
    do {
        try await checkBackgroundAssetImport()
        try await checkClipboardImageStore()
        try await checkWorkspaceImagePaste()
        try await checkWorkspacePanes()
        if CommandLine.arguments.contains("--benchmark") { try checkPanePerformance() }
        try await checkWorkspaceNavigationWindow(testDocuments)
        try await checkWorkspaceFind()
        try checkBloodGrammar()
        if CommandLine.arguments.contains("--benchmark") { try await benchmarkAutosave() }
        try await checkStructuralAutosave()
        try await checkCodeSyntax()
        try await checkCodeAnalysis()
        try await checkCodeLanguage()
        try await checkCommentSyntax()
        try await checkOutlineFiles()
        try await checkAuth(testDocuments)
        if CommandLine.arguments.contains("--sync") { try await checkSyncRoundTrip() }
        exit(EXIT_SUCCESS)
    } catch {
        FileHandle.standardError.write(Data("구문 강조·인증·동기화 검사 실패 \(error)\n".utf8))
        exit(EXIT_FAILURE)
    }
}
RunLoop.main.run()
