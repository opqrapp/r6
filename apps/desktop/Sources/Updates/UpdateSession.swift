import Foundation

struct UpdateVersion: Equatable {
    let number: String
    let build: String
    let channel: String?

    var label: String {
        let name = channel == "beta" ? "베타" : "정식"
        return "\(name) \(number) · 빌드 \(build)"
    }

    func isNewer(than installed: String, includesBeta: Bool) -> Bool {
        guard channel == nil || (channel == "beta" && includesBeta),
              let current = UInt64(installed), let next = UInt64(build) else { return false }
        return next > current
    }
}

/// One session for all windows. A download decision never carries over to a restart.
@MainActor
final class UpdateSession: NSObject {
    enum Phase {
        case idle, checking, available, downloading, preparing, downloaded
        case ready, scheduled, restarting, failed, blocked
    }
    enum Decision { case install, dismiss, skip }
    private enum Request { case download, restart, skip }
    static let changed = Notification.Name("r6.updateSession.changed")
    private(set) var phase: Phase = .idle
    private(set) var message = ""
    private var version: UpdateVersion?
    private var request: Request?
    private var decision: ((Decision) -> Void)?
    private var cancel: (() -> Void)?
    private var retryTermination: (() -> Void)?
    private var received: UInt64 = 0
    private var expected: UInt64 = 0
    private var prepared = false
    private var retryDownload = false
    var check: (() -> Bool)?
    var restartIssue: (() -> String?)?
    var onSkip: (() -> Void)?

    var versionLabel: String { version?.label ?? "" }
    var canCancel: Bool { phase == .downloading && cancel != nil }
    var canSkip: Bool {
        phase == .scheduled || (decision != nil && [.downloaded, .ready, .blocked].contains(phase))
    }
    var skipTitle: String { prepared ? "설치 취소" : "이 버전 건너뛰기" }

    var progress: Double? {
        guard phase == .downloading, expected > 0, received <= expected else { return nil }
        return Double(received) / Double(expected)
    }

    var byteLabel: String {
        let count = ByteCountFormatter.string(fromByteCount: Int64(clamping: received), countStyle: .file)
        guard progress != nil else { return count }
        let total = ByteCountFormatter.string(fromByteCount: Int64(clamping: expected), countStyle: .file)
        return count + " / " + total
    }

    private func show(_ next: Phase, _ detail: String = "") {
        phase = next
        message = detail
        assert(cancel == nil || phase == .downloading)
        assert(request == nil || phase == .checking)
        assert(phase != .idle || (version == nil && decision == nil))
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    func reset() {
        version = nil
        clearActions()
        show(.idle)
    }

    private func clearActions() {
        request = nil
        decision = nil
        retryTermination = nil
        cancel = nil
        prepared = false
        received = 0
        expected = 0
    }

    func checking() {
        guard phase == .idle || phase == .available || phase == .failed else { return }
        version = nil
        request = nil
        show(.checking)
    }

    // Automatic installation has already been scheduled. A manual check resumes it in Sparkle.
    func scheduled(_ item: UpdateVersion) {
        clearActions()
        version = item
        show(.scheduled)
    }

    func found(_ item: UpdateVersion, stage: Phase, reply: @escaping (Decision) -> Void) {
        precondition(stage == .available || stage == .downloaded || stage == .scheduled)
        let changed = version != nil && item != version
        let approved = changed ? nil : request
        clearActions()
        version = item
        let detail = changed ? "받을 버전이 바뀌었습니다. 새 버전을 확인해 주세요." : ""
        if stage == .available {
            if approved == .download {
                show(.downloading)
                reply(.install)
            } else {
                // Holding a scheduled check open would lock the channel and server pickers.
                show(.available, detail)
                reply(.dismiss)
            }
            return
        }
        decision = reply
        if approved == .skip && stage == .scheduled {
            skipPending()
        } else if approved == .restart && stage == .scheduled {
            restart()
        } else {
            show(stage, detail)
        }
    }

    func performPrimary() {
        switch phase {
        case .available: recheck(.download)
        case .failed: recheck(retryDownload ? .download : nil)
        case .downloaded:
            guard let decision else { return }
            self.decision = nil
            show(.preparing)
            decision(.install)
        case .scheduled where decision == nil: recheck(.restart)
        case .scheduled, .ready, .blocked: restart()
        default: break
        }
    }

    private func recheck(_ action: Request?) {
        let previous = phase
        request = action
        show(.checking)
        if check?() == true { return }
        request = nil
        show(previous, "업데이트 확인이 끝나면 다시 시도해 주세요.")
    }

    func beginDownload(cancel: @escaping () -> Void) {
        self.cancel = cancel
        received = 0
        expected = 0
        show(.downloading)
    }

    func expect(_ bytes: UInt64) {
        guard phase == .downloading else { return }
        expected = bytes
        show(.downloading)
    }

    func receive(_ bytes: UInt64) {
        guard phase == .downloading else { return }
        let sum = received.addingReportingOverflow(bytes)
        guard !sum.overflow else {
            expected = 0
            show(.downloading)
            return
        }
        let previous = progress.map { Int($0 * 100) }
        received = sum.partialValue
        if previous == nil || previous != progress.map({ Int($0 * 100) }) { show(.downloading) }
    }

    func cancelDownload() {
        guard canCancel, let cancel else { return }
        self.cancel = nil
        show(.available)
        cancel()
    }

    func prepare() {
        guard phase == .downloading || phase == .preparing else { return }
        cancel = nil
        show(.preparing)
    }

    func ready(_ reply: @escaping (Decision) -> Void) {
        guard phase == .preparing else { return }
        prepared = true
        decision = reply
        show(.ready)
    }

    func skip() {
        guard canSkip else { return }
        if decision == nil { recheck(.skip) }
        else { skipPending() }
    }

    private func skipPending() {
        guard let decision else { return }
        reset()
        onSkip?()
        decision(.skip)
    }

    private func restart() {
        guard decision != nil || retryTermination != nil else { return }
        if let issue = restartIssue?() {
            show(.blocked, issue)
            return
        }
        let reply = decision
        decision = nil
        show(.restarting)
        if let reply { reply(.install) }
        else { retryTermination?() }
    }

    func installing(retry: @escaping () -> Void) {
        retryTermination = retry
    }

    func restartCancelled() {
        guard phase == .restarting else { return }
        show(.blocked, "종료하지 못했습니다. 저장이나 편집을 마친 뒤 다시 시도해 주세요.")
    }

    func failed(_ reason: String) {
        retryDownload = request == .download || phase == .downloading || phase == .preparing
        clearActions()
        show(.failed, reason)
    }
}
