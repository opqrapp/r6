import AppKit
#if R6_RELEASE
import Sparkle
#endif

@MainActor
final class AppUpdates: NSObject {
    // Menu item targets and Sparkle delegates are weak.
    static let shared = AppUpdates(defaults: .standard)
    private static let betaKey = "r6.updates.includesBeta"
    let session = UpdateSession()
    private let defaults: UserDefaults
    private enum Download { case stable, beta }
    private var download: Download? {
        didSet { if oldValue != download { notifySettings() } }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    var includesBeta: Bool {
        get { defaults.bool(forKey: Self.betaKey) }
        set {
            guard canChangeChannel, includesBeta != newValue else { return }
            defaults.set(newValue, forKey: Self.betaKey)
            assert(includesBeta == newValue)
            if !updatePending { session.reset() }
            #if R6_RELEASE
            updater?.resetUpdateCycleAfterShortDelay()
            #endif
            notifySettings()
        }
    }

    var feedURL: String {
        let feed = includesBeta ? "preview" : "prod"
        return "https://opqrapp.github.io/r6/\(feed)/appcast.xml"
    }

    // Sparkle always includes untagged (stable) releases.
    var channels: Set<String> { includesBeta ? ["beta"] : [] }

    // Sparkle can resume a downloaded update even after the active session ends.
    var updatePending: Bool { download != nil }
    var betaUpdatePending: Bool { download == .beta }
    var canChangeChannel: Bool { !sessionInProgress && !betaUpdatePending }
    var canSwitchServer: Bool { !sessionInProgress && !updatePending }

    func recordDownload(channel: String?) {
        download = channel == "beta" ? .beta : .stable
    }

    func clearPendingDownload() {
        download = nil
    }

    private func notifySettings() {
        #if R6_BLOOD_DESKTOP
        NotificationCenter.default.post(name: UpdateSession.changed, object: session)
        #else
        NotificationCenter.default.post(name: AppSettings.changed, object: nil)
        #endif
    }

    #if R6_RELEASE
    private var updater: SPUUpdater?
    private var observations: [NSKeyValueObservation] = []
    #if !R6_BLOOD_DESKTOP
    private var panel: NSPanel?
    #endif

    func addMenuItems(to menu: NSMenu) {
        precondition(updater == nil)
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        self.updater = updater
        session.check = { [weak updater] in
            guard let updater, updater.canCheckForUpdates, !updater.sessionInProgress else { return false }
            updater.checkForUpdates()
            return true
        }
        session.onSkip = { [weak self] in self?.clearPendingDownload() }
        observations = [\SPUUpdater.sessionInProgress, \.canCheckForUpdates].map { keyPath in
            updater.observe(keyPath) { [weak self] _, _ in
                Task { @MainActor in self?.notifySettings() }
            }
        }
        do { try updater.start() }
        catch {
            session.failed(error.localizedDescription)
            return
        }
        menu.addItem(withTitle: "업데이트 확인…", action: #selector(checkForUpdates),
                     keyEquivalent: "").target = self
        menu.addItem(withTitle: "업데이트 자동 설치", action: #selector(toggleAutomaticUpdates(_:)),
                     keyEquivalent: "").target = self
    }

    private var sessionInProgress: Bool { updater?.sessionInProgress == true }
    var canCheckForUpdates: Bool {
        if session.phase != .idle { return session.phase != .restarting }
        return updater?.canCheckForUpdates == true
    }
    var canInstallAutomatically: Bool { updater?.allowsAutomaticUpdates == true }

    @objc func checkForUpdates() {
        guard canCheckForUpdates else { return }
        if !sessionInProgress && updater?.canCheckForUpdates == true {
            session.checking()
            updater?.checkForUpdates()
        }
        showUpdateInFocus()
    }

    func showUpdateInFocus() {
        guard session.phase != .idle, session.phase != .restarting else { return }
        #if R6_BLOOD_DESKTOP
        NotificationCenter.default.post(name: UpdateSession.changed, object: session)
        #else
        if let owner = NSApp.mainWindow?.windowController as? WorkspaceWindow,
           owner.detail.updateButton.present() {
            panel?.close()
            return
        }
        // Login and standalone documents have no workspace status bar.
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let content = UpdatePopoverContent(session: session, inPanel: true)
        let window = NSPanel(contentRect: content.view.bounds, styleMask: [.titled, .closable],
                             backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "파도파도 업데이트"
        window.contentViewController = content
        content.onDismiss = { [weak window] in window?.close() }
        panel = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        #endif
    }

    var installsAutomatically: Bool {
        get { updater?.automaticallyDownloadsUpdates == true }
        set {
            guard canInstallAutomatically else { return }
            updater?.automaticallyDownloadsUpdates = newValue
            notifySettings()
        }
    }
    #else
    private let sessionInProgress = false
    let canCheckForUpdates = false
    let canInstallAutomatically = false
    var installsAutomatically: Bool {
        get { false }
        set {}
    }

    func checkForUpdates() {}
    #endif
}

#if R6_RELEASE
extension AppUpdates: NSMenuItemValidation {
    @objc private func toggleAutomaticUpdates(_ sender: NSMenuItem) {
        installsAutomatically.toggle()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(checkForUpdates) { return canCheckForUpdates }
        menuItem.state = installsAutomatically ? .on : .off
        return canInstallAutomatically
    }
}
#endif
