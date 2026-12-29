import AppKit

// These extensions are compiled alongside the private types only in this demo target.
// The session uses the loopback fixture's one-hour lifetime and never writes to the keychain.
extension AuthSession {
    convenience init(demo library: WorkspaceLibrary) {
        self.init()
        precondition(WorktreeProfile.current?.server?.address == library.api.server)
        active = library.api
        profile = library.profile
        expiresAt = Date().addingTimeInterval(3590)
    }
}

extension WorkspaceApplication {
    convenience init(demo library: WorkspaceLibrary) {
        let session = AuthSession(demo: library)
        self.init(session: session, documents: AuthDocumentController(session: session))
        self.library = library
    }
}
