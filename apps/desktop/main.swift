import AppKit

final class R6Application: NSApplication {
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            if let window = keyWindow, event.window === window {
                if let editor = window as? ShortcutEditor {
                    if editor.handle(event) { return }
                } else if let owner = window.windowController as? WorkspaceWindow,
                          owner.commandChord.handle(event, in: owner, using: .shared) { return }
            }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            (keyWindow?.windowController as? WorkspaceWindow)?.commandChord.cancel()
        default: break
        }
        super.sendEvent(event)
    }

    override func terminate(_ sender: Any?) {
        let updates = AppUpdates.shared.session
        // A draft can appear between confirming the restart and Sparkle sending its quit event.
        if updates.phase == .restarting, workspaceApp.updateRestartIssue() != nil {
            updates.restartCancelled()
            return
        }
        guard workspaceApp.prepareToQuit() else {
            if updates.phase == .restarting { updates.restartCancelled() }
            return
        }
        // AppKit checks for unsaved edits before calling applicationShouldTerminate.
        let pending = DispatchGroup()
        for case let document as OutlineDocument in NSDocumentController.shared.documents {
            pending.enter()
            document.afterCommittingInput { pending.leave() }
        }
        pending.notify(queue: .main) {
            super.terminate(sender)
            // AppKit may return control if a standalone document cancels the quit request.
            updates.restartCancelled()
        }
    }
}

// Reject a mismatched or unfinished build before AppKit opens the user's defaults.
let identifier = Bundle.main.bundleIdentifier
let releaseChannel = identifier == AppChannel.beta.bundleIdentifier || identifier == AppChannel.prod.bundleIdentifier
#if R6_RELEASE
guard identifier == AppChannel.prod.bundleIdentifier,
      Bundle.main.object(forInfoDictionaryKey: "R6StagedBuild") == nil else {
    FileHandle.standardError.write(Data("배포 준비 중인 앱입니다. GitHub Releases에서 설치하세요.\n".utf8))
    exit(EXIT_FAILURE)
}
#else
guard !releaseChannel else {
    FileHandle.standardError.write(Data("개발 빌드로 베타 또는 정식 앱을 실행할 수 없습니다.\n".utf8))
    exit(EXIT_FAILURE)
}
#endif

let app = R6Application.shared
do {
    guard identifier != nil else {
        throw WorkspaceIssue("빌드한 앱 번들을 실행하세요. ./script/build_and_run.sh")
    }
    _ = try WorktreeProfile.startup.get()
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    NSAlert(error: error).runModal()
    exit(EXIT_FAILURE)
}
AppSettings.applyAppearance()
let session = AuthSession()
let documents = AuthDocumentController(session: session)
let workspaceApp = WorkspaceApplication(session: session, documents: documents)
app.delegate = workspaceApp
AppUpdates.shared.session.restartIssue = { workspaceApp.updateRestartIssue() }
app.setActivationPolicy(.regular)
precondition(NSDocumentController.shared === documents)
documents.autosavingDelay = 2
let menus = makeMainMenu(for: workspaceApp, sync: WorktreeProfile.current?.isSync != false)
DesktopCommandCenter.shared.install(in: menus.main)
app.mainMenu = menus.main
app.windowsMenu = menus.windows
app.run()
