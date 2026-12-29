// Exercise the same session as the Sparkle driver without launching an app.
private let stable = UpdateVersion(number: "0.1.4", build: "101", channel: nil)
private let beta = UpdateVersion(number: "0.1.4", build: "101", channel: "beta")
private let newer = UpdateVersion(number: "0.1.4", build: "102", channel: nil)

@MainActor
private func requestDownload() -> UpdateSession {
    let session = UpdateSession()
    var dismissed = false
    session.found(stable, stage: .available) { dismissed = $0 == .dismiss }
    precondition(dismissed && session.phase == .available)
    var checks = 0
    session.check = { checks += 1; return true }
    session.performPrimary()
    session.performPrimary()
    // Sparkle signals the start of this manual check before returning the matching item.
    session.checking()
    precondition(checks == 1 && session.phase == .checking)
    return session
}

@MainActor
private func checkEligibilityAndConsent() {
    precondition(stable.isNewer(than: "100", includesBeta: false))
    precondition(!stable.isNewer(than: "101", includesBeta: true))
    precondition(!beta.isNewer(than: "100", includesBeta: false))
    precondition(beta.isNewer(than: "100", includesBeta: true))
    precondition(!beta.isNewer(than: "102", includesBeta: true))
    let unknown = UpdateVersion(number: "0.1.4", build: "101", channel: "dev")
    precondition(!unknown.isNewer(than: "100", includesBeta: true))
    precondition(!stable.isNewer(than: "invalid", includesBeta: false))
    for replacement in [newer, beta] {
        let session = requestDownload()
        var replies = [UpdateSession.Decision]()
        session.found(replacement, stage: .available) { replies.append($0) }
        precondition(session.phase == .available && !session.message.isEmpty && replies == [.dismiss])
        precondition(session.versionLabel == replacement.label)
        session.performPrimary()
        session.found(replacement, stage: .available) { replies.append($0) }
        precondition(session.phase == .downloading && replies == [.dismiss, .install])
    }
}

@MainActor
private func checkDownloadAndRestart() {
    let session = requestDownload()
    var replies = [UpdateSession.Decision]()
    session.found(stable, stage: .available) { replies.append($0) }
    session.beginDownload { preconditionFailure("준비 중에는 다운로드를 취소할 수 없어야 합니다.") }
    session.receive(21)
    precondition(session.progress == nil && !session.byteLabel.isEmpty)
    session.expect(50)
    precondition(session.progress == 0.42)
    session.receive(29)
    precondition(session.progress == 1 && session.phase == .downloading)
    session.prepare()
    session.cancelDownload()
    session.performPrimary()
    precondition(session.phase == .preparing && !session.canCancel && session.progress == nil)
    session.ready { replies.append($0) }
    session.ready { _ in preconditionFailure("두 번째 준비 알림이 기존 승인을 대체했습니다.") }
    precondition(session.phase == .ready && replies == [.install])

    session.restartIssue = { "저장 필요" }
    session.performPrimary()
    precondition(session.phase == .blocked && session.message == "저장 필요" && replies == [.install])
    session.restartIssue = { nil }
    session.performPrimary()
    session.performPrimary()
    precondition(session.phase == .restarting && replies == [.install, .install])
    var retries = 0
    session.installing { retries += 1 }
    session.restartCancelled()
    precondition(session.phase == .blocked && retries == 0 && !session.canSkip)
    session.performPrimary()
    session.performPrimary()
    precondition(retries == 1 && session.phase == .restarting && replies.count == 2)
}

@MainActor
private func checkCancelAndRetry() {
    let session = requestDownload()
    var cancelled = 0
    session.found(stable, stage: .available) { precondition($0 == .install) }
    session.beginDownload { cancelled += 1 }
    session.expect(1)
    session.receive(2)
    precondition(session.progress == nil)
    session.expect(.max)
    session.receive(.max)
    precondition(session.progress == nil)
    session.cancelDownload()
    session.cancelDownload()
    session.receive(1)
    session.prepare()
    session.ready { _ in preconditionFailure("취소한 다운로드의 응답이 남았습니다.") }
    precondition(session.phase == .available && cancelled == 1 && !session.canCancel)

    session.check = { false }
    session.performPrimary()
    precondition(session.phase == .available && !session.message.isEmpty)
    session.check = { true }
    session.performPrimary()
    session.failed("연결 끊김")
    precondition(session.phase == .failed && session.message == "연결 끊김")
    session.performPrimary()
    session.found(stable, stage: .available) { precondition($0 == .install) }
    precondition(session.phase == .downloading)
}

@MainActor
private func checkScheduled() {
    // The same version may already be installing when a download is requested.
    let session = requestDownload()
    var replies = [UpdateSession.Decision]()
    session.found(stable, stage: .scheduled) { replies.append($0) }
    precondition(session.phase == .scheduled && replies.isEmpty)
    session.performPrimary()
    precondition(session.phase == .restarting && replies == [.install])

    for item in [stable, newer] {
        let pending = UpdateSession()
        pending.scheduled(stable)
        pending.check = { true }
        pending.performPrimary()
        precondition(pending.phase == .checking)
        var resumed = false
        pending.found(item, stage: .scheduled) { resumed = $0 == .install }
        if item != stable {
            precondition(!resumed && pending.phase == .scheduled)
            pending.performPrimary()
        }
        precondition(resumed && pending.phase == .restarting)
    }
}

@MainActor
private func checkSkip() {
    let changed = UpdateSession()
    changed.scheduled(beta)
    changed.check = { true }
    changed.skip()
    var replacement = [UpdateSession.Decision]()
    changed.found(stable, stage: .scheduled) { replacement.append($0) }
    precondition(replacement.isEmpty && changed.phase == .scheduled)
    changed.skip()
    precondition(replacement == [.skip])

    for stage in [UpdateSession.Phase.scheduled, .downloaded, .ready] {
        let session = UpdateSession()
        var skipped = 0
        session.onSkip = { skipped += 1 }
        var replies = [UpdateSession.Decision]()
        if stage == .scheduled {
            session.scheduled(beta)
            session.check = { true }
            session.skip()
            precondition(session.phase == .checking && skipped == 0)
            session.found(beta, stage: .scheduled) { replies.append($0) }
        } else {
            session.found(beta, stage: .downloaded) { replies.append($0) }
            if stage == .ready {
                session.performPrimary()
                precondition(session.phase == .preparing && replies == [.install])
                session.ready { replies.append($0) }
            }
            precondition(session.canSkip)
            session.skip()
        }
        session.skip()
        precondition(session.phase == .idle && !session.canSkip && skipped == 1)
        precondition(replies == (stage == .ready ? [.install, .skip] : [.skip]))
    }
}

checkEligibilityAndConsent()
checkDownloadAndRestart()
checkCancelAndRetry()
checkScheduled()
checkSkip()
print("업데이트 구독과 재확인, 다운로드·재시작 분리, 취소와 재시도, 예약 설치 검사 통과")
