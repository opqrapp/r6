import AppKit

/// Finder and AppKit restoration send standalone .r6 files here instead of to the app delegate.
@MainActor
final class AuthDocumentController: NSDocumentController {
    private let session: AuthSession
    typealias Completion = (NSDocument?, Bool, Error?) -> Void
    private struct Request {
        let target: URL?
        let source: URL
        let restoring: Bool
        let display: Bool
        let completion: Completion
    }
    private var pending = [Request]()

    init(session: AuthSession) {
        self.session = session
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func newDocument(_ sender: Any?) {
        if session.isAuthenticated { super.newDocument(sender) }
    }

    override func openDocument(_ sender: Any?) {
        if session.isAuthenticated { super.openDocument(sender) }
    }

    override func openUntitledDocumentAndDisplay(_ displayDocument: Bool) throws -> NSDocument {
        guard session.isAuthenticated else { throw CocoaError(.userCancelled) }
        return try super.openUntitledDocumentAndDisplay(displayDocument)
    }

    override func makeUntitledDocument(ofType typeName: String) throws -> NSDocument {
        guard session.isAuthenticated else { throw CocoaError(.userCancelled) }
        return try super.makeUntitledDocument(ofType: typeName)
    }

    override func makeDocument(withContentsOf url: URL, ofType typeName: String) throws -> NSDocument {
        guard session.isAuthenticated else { throw CocoaError(.userCancelled) }
        return try super.makeDocument(withContentsOf: OutlineFiles.editingURL(url), ofType: typeName)
    }

    override func makeDocument(for url: URL?, withContentsOf source: URL,
                               ofType typeName: String) throws -> NSDocument {
        guard session.isAuthenticated else { throw CocoaError(.userCancelled) }
        let files = try OutlineFiles.restoring(target: url, source: source)
        return try super.makeDocument(for: files.target, withContentsOf: files.source, ofType: typeName)
    }

    override func duplicateDocument(withContentsOf url: URL, copying: Bool,
                                    displayName: String?) throws -> NSDocument {
        guard session.isAuthenticated else { throw CocoaError(.userCancelled) }
        try WorktreeProfile.checkFile(url)
        return try super.duplicateDocument(withContentsOf: url, copying: copying, displayName: displayName)
    }

    override func openDocument(withContentsOf url: URL, display: Bool, completionHandler: @escaping Completion) {
        open(Request(target: url, source: url, restoring: false, display: display, completion: completionHandler))
    }

    override func reopenDocument(for url: URL?, withContentsOf contentsURL: URL,
                                 display: Bool, completionHandler: @escaping Completion) {
        open(Request(target: url, source: contentsURL, restoring: true, display: display, completion: completionHandler))
    }

    private func open(_ request: Request) {
        guard request.source.isFileURL, request.target?.isFileURL != false else {
            request.completion(nil, false, CocoaError(.fileReadUnsupportedScheme))
            return
        }
        guard let api = session.api else {
            guard pending.count < 32 else {
                request.completion(nil, false, CocoaError(.userCancelled))
                return
            }
            pending.append(request)
            return
        }
        let finish: Completion = { [session] document, existing, error in
            guard session.api == api else {
                if !existing { document?.close() }
                request.completion(nil, false, CocoaError(.userCancelled))
                return
            }
            if let document, request.display {
                if document.windowControllers.isEmpty { document.makeWindowControllers() }
                document.showWindows()
            }
            request.completion(document, existing, error)
        }
        // Session changes can happen while NSFileCoordinator is resolving the URL.
        do {
            if request.restoring {
                let files = try OutlineFiles.restoring(target: request.target, source: request.source)
                super.reopenDocument(for: files.target, withContentsOf: files.source,
                                     display: false, completionHandler: finish)
            } else {
                let url = try OutlineFiles.editingURL(request.source)
                super.openDocument(withContentsOf: url, display: false, completionHandler: finish)
            }
        } catch { finish(nil, false, error) }
    }

    @discardableResult
    func resumePending() -> Bool {
        guard session.isAuthenticated else { return false }
        let requests = pending
        pending.removeAll()
        for request in requests { open(request) }
        return !requests.isEmpty
    }

    func cancelPending() {
        let requests = pending
        pending.removeAll()
        for request in requests { request.completion(nil, false, CocoaError(.userCancelled)) }
    }

    // AppKit's recent documents are shared across all accounts in a bundle.
    override func noteNewRecentDocumentURL(_ url: URL) {}

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(newDocument(_:)) || item.action == #selector(openDocument(_:)) {
            return session.isAuthenticated
        }
        return super.validateUserInterfaceItem(item)
    }
}
