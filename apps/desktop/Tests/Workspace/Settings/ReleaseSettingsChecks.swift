import AppKit

@MainActor
func checkReleaseSettings() {
    let suite = "r6.release." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let updates = AppUpdates(defaults: defaults)
    let prod = ReleaseSettings(updates: updates, current: .prod, version: "1.2.3")
    let other = ReleaseSettings(updates: updates, current: .beta, version: "1.2.4-beta.1")
    precondition(prod.subscription.selectedSegment == 0 && other.status.stringValue.contains("복귀"))
    precondition(prod.server.selectedSegment == 0 && other.server.selectedSegment == 1)

    func select(_ picker: NSSegmentedControl, _ index: Int) {
        precondition(picker.isEnabled)
        picker.selectedSegment = index
        precondition(picker.sendAction(picker.action, to: picker.target))
    }

    var requested: [SyncServer] = []
    prod.onChangeServer = { requested.append($0) }
    other.onChangeServer = { requested.append($0) }
    select(prod.subscription, 1)
    precondition(updates.includesBeta && other.subscription.selectedSegment == 1)
    precondition(requested.isEmpty && prod.server.selectedSegment == 0 && other.server.selectedSegment == 1)
    select(prod.server, 0)
    select(prod.server, 1)
    select(other.server, 0)
    precondition(requested == [.beta, .prod] && updates.includesBeta)
    // A cancelled switch must not leave the target server selected.
    precondition(prod.server.selectedSegment == 0 && other.server.selectedSegment == 1)
    updates.recordDownload(channel: "beta")
    precondition(!prod.subscription.isEnabled && !other.server.isEnabled)
    updates.clearPendingDownload()
    precondition(other.subscription.isEnabled && prod.server.isEnabled)
    select(other.subscription, 0)
    precondition(!updates.includesBeta && prod.subscription.selectedSegment == 0)
    precondition(prod.status.stringValue.contains("정식") && other.status.stringValue.contains("복귀"))
    precondition(!updates.installsAutomatically && !other.check.isEnabled)
    print("두 창에서 구독 변경 반영, 정식 복귀 안내와 서버 전환 취소 통과")
}
