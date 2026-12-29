#if R6_RELEASE
import AppKit
import Sparkle

private extension UpdateVersion {
    init(_ item: SUAppcastItem) {
        self.init(number: item.displayVersionString, build: item.versionString, channel: item.channel)
    }
}

private extension UpdateSession.Decision {
    var choice: SPUUserUpdateChoice {
        switch self {
        case .install: .install
        case .dismiss: .dismiss
        case .skip: .skip
        }
    }
}

extension AppUpdates: SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? { feedURL }
    func allowedChannels(for updater: SPUUpdater) -> Set<String> { channels }

    func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate item: SUAppcastItem) -> Bool {
        false
    }

    func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        recordDownload(channel: item.channel)
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock: @escaping () -> Void) -> Bool {
        recordDownload(channel: item.channel)
        session.scheduled(UpdateVersion(item))
        // Keep Sparkle's on-quit schedule. An explicit restart resumes the prepared item.
        return false
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        clearPendingDownload()
        let cause = error as NSError
        if cause.domain == SUSparkleErrorDomain && cause.code == Int(SUError.noUpdateError.rawValue) {
            session.reset()
        } else if session.phase == .checking || session.phase == .restarting {
            session.failed(error.localizedDescription)
        }
    }
}

extension AppUpdates: SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        // A recheck has already recorded which build and action were approved.
        session.checking()
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        let version = UpdateVersion(item)
        guard let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              version.isNewer(than: installed, includesBeta: includesBeta),
              !item.isInformationOnlyUpdate, item.signingValidationStatus != .failed else {
            session.reset()
            reply(.dismiss)
            return
        }
        let stage: UpdateSession.Phase
        switch state.stage {
        case .notDownloaded: stage = .available
        case .downloaded: stage = .downloaded
        case .installing: stage = .scheduled
        @unknown default:
            session.reset()
            reply(.dismiss)
            return
        }
        if stage == .available { clearPendingDownload() }
        else { recordDownload(channel: item.channel) }
        session.found(version, stage: stage) { reply($0.choice) }
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        let manual = session.phase == .checking && session.versionLabel.isEmpty
        session.reset()
        if manual {
            let alert = NSAlert()
            alert.messageText = error.localizedDescription
            alert.informativeText = (error as NSError).localizedRecoverySuggestion ?? ""
            alert.runModal()
        }
        acknowledgement()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        session.failed(error.localizedDescription)
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        session.beginDownload(cancel: cancellation)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        session.expect(expectedContentLength)
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) { session.receive(length) }
    func showDownloadDidStartExtractingUpdate() { session.prepare() }
    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        session.ready { reply($0.choice) }
    }

    func showInstallingUpdate(withApplicationTerminated terminated: Bool,
                              retryTerminatingApplication retry: @escaping () -> Void) {
        if !terminated { session.installing(retry: retry) }
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        clearPendingDownload()
        session.reset()
        acknowledgement()
    }

    func dismissUpdateInstallation() {
        // Sparkle also dismisses the check after we retain only its candidate or failure.
        if [.downloading, .preparing, .restarting].contains(session.phase) {
            clearPendingDownload()
            session.reset()
        }
    }
}
#endif
