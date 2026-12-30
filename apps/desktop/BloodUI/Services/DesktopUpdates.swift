#if R6_RELEASE
import AppKit

@MainActor
@_cdecl("dp_updates_start")
func desktopUpdatesStart(_ handle: UInt64) {
    let updates = AppUpdates.shared
    updates.session.restartIssue = {
        hg_query(handle, 11) != 0 ? "변경 사항을 먼저 저장하세요." : nil
    }
    // Blood owns the controls. AppUpdates retains Sparkle's delegate and driver.
    updates.addMenuItems(to: NSMenu())
}

@MainActor
func desktopUpdateRows(_ command: UInt64) throws -> Data {
    let u = AppUpdates.shared
    let session = u.session
    switch command {
    case 194: u.checkForUpdates()
    case 195: session.performPrimary()
    case 196: if session.canCancel { session.cancelDownload() }
    case 197: if session.canSkip { session.skip() }
    case 198: if u.canChangeChannel { u.includesBeta.toggle() }
    case 199: if u.canInstallAutomatically { u.installsAutomatically.toggle() }
    default: break
    }
    let title: String
    switch session.phase {
    case .idle: title = "업데이트 확인"
    case .checking: title = "새 버전 확인 중…"
    case .available: title = "다운로드"
    case .downloading: title = "다운로드 중 · " + session.byteLabel
    case .preparing: title = "설치 준비 중…"
    case .downloaded: title = "설치 준비"
    case .ready, .scheduled, .blocked: title = "재시작하여 설치"
    case .restarting: title = "재시작 중…"
    case .failed: title = "다시 시도"
    }
    let action: UInt64 = switch session.phase {
    case .idle: u.canCheckForUpdates ? 194 : 0
    case .checking, .downloading, .preparing, .restarting: 0
    default: 195
    }
    let info = Bundle.main.infoDictionary
    let version = info?["CFBundleShortVersionString"] as? String ?? ""
    let build = info?["CFBundleVersion"] as? String ?? ""
    var rows = [DesktopRow(AppChannel.productName, "버전 \(version) · 빌드 \(build)"),
                DesktopRow(title, session.versionLabel, op: action)]
    if let current = SyncServer.current {
        rows.append(DesktopRow("동기화 서버 · " + current.title, current.address))
        let other: SyncServer = current == .prod ? .beta : .prod
        if SyncServer.canChoose && u.canSwitchServer {
            rows.append(DesktopRow(other.title + " 서버로 전환…", "별도 계정 및 저장소 · 앱 재시작", op: 251,
                                   a: other == .beta ? 1 : 2))
        }
    }
    if !session.message.isEmpty { rows.append(DesktopRow(session.message)) }
    if session.canCancel { rows.append(DesktopRow("다운로드 취소", op: 196)) }
    if session.canSkip { rows.append(DesktopRow(session.skipTitle, op: 197)) }
    rows.append(DesktopRow("베타 버전 포함", u.includesBeta ? "켬" : "끔", op: u.canChangeChannel ? 198 : 0))
    rows.append(DesktopRow("자동 설치", u.installsAutomatically ? "켬" : "끔", op: u.canInstallAutomatically ? 199 : 0))
    return try PanelResult(rows: rows).data()
}

@MainActor
@_cdecl("dp_choose_server")
func desktopChooseServer(_ selection: UInt64) -> Bool {
    guard SyncServer.canChoose, AppUpdates.shared.canSwitchServer,
          DesktopService.shared.phase == .ready || DesktopService.shared.canChangeLoginServer,
          selection == 1 || selection == 2 else { return false }
    let next: SyncServer = selection == 1 ? .beta : .prod
    guard let current = SyncServer.current, current != next else { return false }
    do {
        try next.save(in: .standard)
        return true
    } catch {
        try? current.save(in: .standard)
        return false
    }
}
#endif
