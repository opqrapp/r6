import AppKit

@objc(R6Document)
final class OutlineDocument: NSDocument, NSWindowDelegate {
    private static let initialFrame = NSRect(x: 0, y: 0, width: 760, height: 640)
    let editor = OutlineEditor(frame: initialFrame)
    private let scroll: NSScrollView
    private let selectionTools = SelectionFormatController()

    override init() {
        scroll = editor.makeScrollView()
        super.init()
    }

    override class var autosavesInPlace: Bool { true }

    override func read(from url: URL, ofType typeName: String) throws {
        try WorktreeProfile.checkFile(url)
        try super.read(from: url, ofType: typeName)
    }

    override func read(from data: Data, ofType typeName: String) throws {
        // NSDocument reads on the main thread unless concurrent opening is enabled.
        try MainActor.assumeIsolated { try editor.load(data) }
    }

    override func data(ofType typeName: String) throws -> Data {
        try editor.fileData()
    }

    override func write(to url: URL, ofType typeName: String) throws {
        guard try OutlineFiles.editsInPlace(url) || !FileManager.default.fileExists(atPath: url.path) ||
              OutlineFiles.isRecovery(url) else { throw CocoaError(.fileWriteFileExists) }
        try super.write(to: url, ofType: typeName)
        // Check AppKit's staged file before the safe-save operation replaces the original.
        let data = try Data(contentsOf: url)
        try MainActor.assumeIsolated { try editor.verifySaved(data) }
    }

    private nonisolated func canSave(_ url: URL, for operation: SaveOperationType) throws -> Bool {
        try OutlineFiles.editsInPlace(url) ||
            (operation == .autosaveElsewhereOperation && OutlineFiles.isRecovery(url))
    }

    override func writeSafely(to url: URL, ofType typeName: String, for operation: SaveOperationType) throws {
        guard try canSave(url, for: operation) else {
            throw WorkspaceIssue("이 앱에서는 외부 원본에 덮어쓸 수 없습니다. 새 이름으로 저장하세요.")
        }
        try super.writeSafely(to: url, ofType: typeName, for: operation)
    }

    override func save(to url: URL, ofType typeName: String, for operation: SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        do {
            if try canSave(url, for: operation) {
                super.save(to: url, ofType: typeName, for: operation, completionHandler: completionHandler)
                return
            }
            guard operation == .saveAsOperation || operation == .saveToOperation ||
                  (operation == .saveOperation && fileURL == nil) else {
                throw WorkspaceIssue("외부 원본은 수정하지 않습니다. 새 이름으로 저장하세요.")
            }
            let data = try editor.fileData()
            try editor.verifySaved(data)
            guard let copy = try OutlineFiles.export(data, to: url, continueEditing: operation != .saveToOperation) else {
                completionHandler(nil)
                return
            }
            super.save(to: copy, ofType: typeName, for: .saveAsOperation, completionHandler: completionHandler)
        } catch { completionHandler(error) }
    }

    override func move(to url: URL, completionHandler: ((Error?) -> Void)?) {
        do {
            guard try OutlineFiles.editsInPlace(url) else {
                throw WorkspaceIssue("사본을 내보내려면 다른 이름으로 저장하세요.")
            }
            super.move(to: url, completionHandler: completionHandler)
        } catch { completionHandler?(error) }
    }

    func afterCommittingInput(_ action: @escaping () -> Void) {
        editor.finishComposition()
        // The first undo group can trigger an asynchronous AppKit save-safety check.
        performActivity(withSynchronousWaiting: false) { done in
            done()
            action()
        }
    }

    override func save(_ sender: Any?) {
        afterCommittingInput { super.save(sender) }
    }

    override func saveAs(_ sender: Any?) {
        afterCommittingInput { super.saveAs(sender) }
    }

    override func canClose(withDelegate delegate: Any, shouldClose shouldCloseSelector: Selector?,
                           contextInfo: UnsafeMutableRawPointer?) {
        afterCommittingInput {
            super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
        }
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        undoManager
    }

    override func makeWindowControllers() {
        let window = NSWindow(contentRect: Self.initialFrame,
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.delegate = self
        if AppChannel.current != .prod { window.subtitle = AppChannel.current.name + " · 전용 사본" }
        window.contentMinSize = NSSize(width: 360, height: 220)
        let body = NSView(frame: Self.initialFrame)
        window.contentView = body
        scroll.autoresizingMask = [.width, .height]
        body.addSubview(scroll)
        selectionTools.observe(editor, in: body)
        window.initialFirstResponder = editor
        window.center()
        addWindowController(NSWindowController(window: window))
    }
}
