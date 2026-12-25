import AppKit

@MainActor
func checkWorktreeResume(_ copy: WorkspaceStore, sender: WorkspaceSync, document: String) async throws {
    let initial = WorkspaceWindow(store: copy)
    try initial.start()
    try initial.syncUI.authorize(sender.endpoint)
    initial.syncUI.pause()
    initial.window?.close()
    for (paused, name) in [(true, "일시 정지 후 재개"), (false, "창을 다시 열어 자동 연결")] {
        try sender.store.update(document, name: name, parent: nil)
        try await sender.synchronize()
        let window = WorkspaceWindow(store: copy)
        defer { window.window?.close() }
        try window.start()
        try window.syncUI.authorize(sender.endpoint)
        precondition(window.syncUI.paused == paused && window.activeEntry?.name != name)
        if paused { window.syncUI.retry() }
        for _ in 0..<240 {
            if window.activeEntry?.name == name { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard window.activeEntry?.name == name, try copy.syncCursor() == sender.store.syncCursor() else {
            throw WorkspaceIssue("워크트리 전용 서버 재연결 후 창이 갱신되지 않았습니다.")
        }
    }
}
