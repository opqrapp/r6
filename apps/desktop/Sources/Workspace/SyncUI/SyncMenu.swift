import AppKit

extension WorkspaceWindow {
    @objc func configureSync(_ sender: Any?) { syncUI.configure() }
    @objc func retrySync(_ sender: Any?) { syncUI.retry() }

    @objc func toggleSync(_ sender: Any?) {
        if syncUI.paused { syncUI.retry() } else { syncUI.pause() }
    }
}
