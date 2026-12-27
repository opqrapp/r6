import Foundation

@MainActor
func checkAppUpdates() {
    let suite = "r6.updates." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let updates = AppUpdates(defaults: defaults)
    precondition(!updates.includesBeta && updates.channels.isEmpty)
    precondition(updates.feedURL == "https://opqrapp.github.io/r6/prod/appcast.xml")
    precondition(!updates.canCheckForUpdates && !updates.canInstallAutomatically)
    updates.includesBeta = true
    let restored = AppUpdates(defaults: defaults)
    precondition(restored.includesBeta && restored.channels == ["beta"])
    precondition(restored.feedURL == "https://opqrapp.github.io/r6/preview/appcast.xml")
    precondition(!restored.installsAutomatically)

    precondition(restored.canSwitchServer && !restored.updatePending)
    restored.recordDownload(channel: nil)
    precondition(restored.updatePending && !restored.canSwitchServer)
    precondition(!restored.betaUpdatePending && restored.canChangeChannel)
    restored.clearPendingDownload()
    precondition(restored.canSwitchServer && !restored.updatePending)

    restored.recordDownload(channel: "beta")
    precondition(restored.updatePending && !restored.canSwitchServer)
    precondition(restored.betaUpdatePending && !restored.canChangeChannel)
    restored.includesBeta = false
    precondition(restored.includesBeta)
    restored.clearPendingDownload()
    precondition(restored.canSwitchServer && !restored.updatePending)
    precondition(!restored.betaUpdatePending && restored.canChangeChannel)
    restored.includesBeta = false
    precondition(!updates.includesBeta && updates.channels.isEmpty)
    precondition(updates.feedURL == "https://opqrapp.github.io/r6/prod/appcast.xml")
    print("베타 구독·복원, 피드 선택, 설치 대기 중 구독·서버 전환 보호 통과")
}
