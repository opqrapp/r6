import AppKit

@objc(R6Document)
final class OutlineDocument: NSDocument, NSWindowDelegate {
    private static let initialFrame = NSRect(x: 0, y: 0, width: 760, height: 640)
    let editor = OutlineEditor(frame: initialFrame)

    override class var autosavesInPlace: Bool { true }

    override func read(from data: Data, ofType typeName: String) throws {
        // NSDocument reads on the main thread unless concurrent opening is enabled.
        try MainActor.assumeIsolated { try editor.load(data) }
    }

    override func data(ofType typeName: String) throws -> Data {
        try editor.fileData()
    }

    override func write(to url: URL, ofType typeName: String) throws {
        try super.write(to: url, ofType: typeName)
        // Check AppKit's staged file before the safe-save operation replaces the original.
        let data = try Data(contentsOf: url)
        try MainActor.assumeIsolated { try editor.verifySaved(data) }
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
        if let profile = WorktreeProfile.current { window.subtitle = profile.name }
        window.contentMinSize = NSSize(width: 360, height: 220)
        let scroll = NSScrollView(frame: Self.initialFrame)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = editor
        window.contentView = scroll
        window.initialFirstResponder = editor
        window.center()
        addWindowController(NSWindowController(window: window))
    }
}
