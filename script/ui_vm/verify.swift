import AppKit
import SystemConfiguration

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data("UI 확인 실패. \(reason)\n".utf8))
    exit(EXIT_FAILURE)
}

@MainActor
func wait(seconds: Int, until complete: () -> Bool) -> Bool {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while !complete() {
        guard ContinuousClock.now < deadline else { return false }
        // Launch Services delivers application state changes on the main run loop.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    }
    return true
}

func executable(_ pid: pid_t) -> String? {
    var path = [UInt8](repeating: 0, count: 4096)
    let length = path.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
    guard length > 0 else { return nil }
    return String(decoding: path.prefix(Int(length)), as: UTF8.self)
}

func serverPID(for app: pid_t, path: String) -> pid_t? {
    var children = [pid_t](repeating: 0, count: 32)
    let count = children.withUnsafeMutableBytes { proc_listchildpids(app, $0.baseAddress, Int32($0.count)) }
    guard count > 0 else { return nil }
    return children.prefix(Int(count)).first { $0 > 0 && executable($0) == path }
}

func visibleWindow(for pid: pid_t, sync: Bool) -> Bool {
    let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
    guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return false }
    // Inspect only geometry. Local mode opens a workspace, while sync mode opens a login panel.
    return windows.contains { window in
        guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
              window[kCGWindowLayer as String] as? Int == 0,
              let alpha = window[kCGWindowAlpha as String] as? Double, alpha > 0,
              let bounds = window[kCGWindowBounds as String] as? [String: Double],
              let width = bounds["Width"], let height = bounds["Height"] else { return false }
        // A normal workspace must never satisfy the login-window check.
        if sync { return (400..<630).contains(width) && (250..<340).contains(height) }
        return width >= 630 && height >= 340
    }
}

@MainActor
func open(_ bundle: URL) -> NSRunningApplication {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.environment = ["CFFIXED_USER_HOME": bundle.deletingLastPathComponent().path]
    configuration.createsNewApplicationInstance = true
    configuration.activates = true
    configuration.promptsUserIfNeeded = false
    configuration.addsToRecentItems = false
    var result: NSRunningApplication?
    var failure: Error?
    Task { @MainActor in
        do {
            result = try await NSWorkspace.shared.openApplication(at: bundle, configuration: configuration)
        } catch {
            failure = error
        }
    }
    guard wait(seconds: 15, until: { result != nil || failure != nil }) else {
        fail("15초 안에 앱을 열지 못했습니다.")
    }
    guard let result else { fail(failure?.localizedDescription ?? "앱 실행 오류") }
    return result
}

@MainActor
func verifyApp(previous: NSRunningApplication) {
    let folder = URL.currentDirectory().resolvingSymlinksInPath()
    let parent = folder.deletingLastPathComponent()
    let native = parent.lastPathComponent == ".build" && folder.lastPathComponent.hasPrefix("verify.")
    let guest = parent.path == FileManager.default.homeDirectoryForCurrentUser.path &&
        folder.lastPathComponent.hasPrefix("r6-ui.") && guestShare
    guard native || guest else { fail("검증용 임시 폴더를 확인하세요.") }
    let bundle = folder.appending(path: "Dev.app")
    let prefix = "com.opqrapp.r6.dev."
    guard bundle.resolvingSymlinksInPath().path == bundle.path,
          let id = Bundle(url: bundle)?.bundleIdentifier, id.hasPrefix(prefix) else {
        fail("검증용 Dev.app이 없습니다.")
    }
    let sync = id.hasSuffix(".sync")
    guard UUID(uuidString: String(id.dropFirst(prefix.count).dropLast(sync ? 5 : 0))) != nil,
          NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else {
        fail("사용 중이지 않은 검증용 앱 식별자가 필요합니다.")
    }
    let app = open(bundle)
    let pid = app.processIdentifier
    guard pid > 0, app.bundleIdentifier == id,
          app.bundleURL?.resolvingSymlinksInPath().path == bundle.path,
          executable(pid) == bundle.appending(path: "Contents/MacOS/r6").path else {
        fail("실행된 앱이 검증용 Dev.app과 다릅니다.")
    }
    let helper = bundle.appending(path: "Contents/Helpers/r6-sync-server").path
    var server: pid_t?
    let ready = wait(seconds: 15) {
        if app.isTerminated { return true }
        server = serverPID(for: pid, path: helper)
        return server != nil && app.isFinishedLaunching && app.isActive &&
            NSWorkspace.shared.frontmostApplication?.processIdentifier == pid && visibleWindow(for: pid, sync: sync)
    }
    let exited = app.isTerminated
    let foreground = app.isActive && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    if native && foreground && !previous.isTerminated { _ = previous.activate(options: []) }
    if !app.isTerminated { _ = app.terminate() }
    guard wait(seconds: 5, until: {
        guard app.isTerminated else { return false }
        guard let server else { return true }
        return executable(server) != helper
    }) else { fail("앱 또는 전용 서버가 5초 안에 종료되지 않았습니다.") }
    guard !exited else { fail("창을 확인하기 전에 앱이 종료되었습니다.") }
    guard let server else { fail("앱의 자식 프로세스에서 전용 서버를 찾지 못했습니다.") }
    guard foreground else { fail("앱이 전면에 표시되지 않았습니다.") }
    guard ready else { fail("앱이 15초 안에 첫 창을 표시하지 않았습니다.") }
    print("Dev.app(\(pid)) 전면 창과 전용 서버(\(server)) 실행·종료 확인")
}

var uid: uid_t = 0
let guestShare = FileManager.default.fileExists(atPath: "/Volumes/My Shared Files/r6-ui")
guard SCDynamicStoreCopyConsoleUser(nil, &uid, nil) != nil, uid == getuid(), uid != 0,
      !NSScreen.screens.isEmpty, let front = NSWorkspace.shared.frontmostApplication,
      front.bundleIdentifier != "com.apple.loginwindow" else {
    fail("로그인한 사용자 화면이 필요합니다.")
}
switch Array(CommandLine.arguments.dropFirst()) {
case ["ready"]:
    guard guestShare else { fail("게스트 공유 폴더가 필요합니다.") }
case ["app"]: verifyApp(previous: front)
default: fail("usage: verify ready|app")
}
