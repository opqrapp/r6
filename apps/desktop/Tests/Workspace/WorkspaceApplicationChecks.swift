import AppKit

@MainActor
func checkWorkspaceApplication() throws {
    let files = FileManager.default
    let suite = "r6.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let root = URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent(".build/" + suite)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    let package = root.appendingPathComponent("com.opqrapp.r6/나의 워크스페이스.r6workspace")
    let recentKey = "r6.recentWorkspaces"

    func launch() -> WorkspaceWindow {
        let delegate = WorkspaceApplication(defaults: defaults, applicationSupport: root)
        let opened = delegate.applicationOpenUntitledFile(NSApp)
        return withExtendedLifetime(delegate) {
            let windows = NSApp.windows.filter { $0.isVisible && $0.canBecomeMain }
            guard opened, windows.count == 1, let controller = windows.first?.windowController as? WorkspaceWindow else {
                preconditionFailure("시작 시 환영 창 없이 워크스페이스 창 하나만 열려야 함")
            }
            return controller
        }
    }

    let other = try WorkspaceStore(url: root.appendingPathComponent("회의.r6workspace"), create: true)
    defer { UserDefaults.standard.removeObject(forKey: "r6.document." + other.id) }
    defaults.set([other.url.path], forKey: recentKey)
    let recent = launch()
    precondition(recent.store.id == other.id && !files.fileExists(atPath: package.path))
    recent.window?.close()

    defaults.removeObject(forKey: recentKey)
    let first = launch()
    defer { UserDefaults.standard.removeObject(forKey: "r6.document." + first.store.id) }
    precondition(first.store.url.path == package.path && defaults.stringArray(forKey: recentKey) == [package.path])
    precondition(first.entries.count == 1 && first.activeEntry?.name == "제목 없음")
    let editor = first.editor!
    precondition(first.window?.firstResponder === editor)
    editor.insertText("첫 메모", replacementRange: NSRange(location: NSNotFound, length: 0))
    first.window?.performClose(nil)

    for clearHistory in [false, true] {
        if clearHistory { defaults.removeObject(forKey: recentKey) }
        let restored = launch()
        defer { restored.window?.close() }
        precondition(restored.store.id == first.store.id && restored.currentID == first.currentID)
        precondition(restored.entries.count == 1 && restored.editor?.string == "첫 메모")
        precondition(defaults.stringArray(forKey: recentKey) == [package.path])
    }
    print("워크스페이스 최근 기록 우선, 최초 생성, 입력 초점과 재실행 복원 통과")
}
