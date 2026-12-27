import AppKit
#if R6_RELEASE
import Sparkle
#endif

@MainActor
final class AppUpdates: NSObject {
    // Menu item targets and Sparkle delegates are weak.
    static let shared = AppUpdates(defaults: .standard)
    private static let betaKey = "r6.updates.includesBeta"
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
            #if R6_RELEASE
            controller?.updater.resetUpdateCycleAfterShortDelay()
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
        NotificationCenter.default.post(name: AppSettings.changed, object: nil)
    }

    #if R6_RELEASE
    private var controller: SPUStandardUpdaterController?
    private var observations: [NSKeyValueObservation] = []

    func addMenuItems(to menu: NSMenu) {
        precondition(controller == nil)
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil
        )
        self.controller = controller
        observations = [\SPUUpdater.sessionInProgress, \.canCheckForUpdates].map { keyPath in
            controller.updater.observe(keyPath) { [weak self] _, _ in
                Task { @MainActor in self?.notifySettings() }
            }
        }
        controller.startUpdater()
        menu.addItem(withTitle: "업데이트 확인…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
                     keyEquivalent: "").target = controller
        menu.addItem(withTitle: "업데이트 자동 설치", action: #selector(toggleAutomaticUpdates(_:)),
                     keyEquivalent: "").target = self
    }

    private var sessionInProgress: Bool { controller?.updater.sessionInProgress == true }
    var canCheckForUpdates: Bool { controller?.updater.canCheckForUpdates == true }
    var canInstallAutomatically: Bool { controller?.updater.allowsAutomaticUpdates == true }

    func checkForUpdates() {
        guard canCheckForUpdates else { return }
        controller?.checkForUpdates(nil)
    }

    var installsAutomatically: Bool {
        get { controller?.updater.automaticallyDownloadsUpdates == true }
        set {
            guard canInstallAutomatically else { return }
            controller?.updater.automaticallyDownloadsUpdates = newValue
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
extension AppUpdates: SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? { feedURL }
    func allowedChannels(for updater: SPUUpdater) -> Set<String> { channels }

    func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        recordDownload(channel: item.channel)
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
                 forUpdate item: SUAppcastItem, state: SPUUserUpdateState) {
        if choice == .skip { clearPendingDownload() }
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        clearPendingDownload()
    }
}

extension AppUpdates: NSMenuItemValidation {
    @objc private func toggleAutomaticUpdates(_ sender: NSMenuItem) {
        installsAutomatically.toggle()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.state = installsAutomatically ? .on : .off
        return canInstallAutomatically
    }
}
#endif
