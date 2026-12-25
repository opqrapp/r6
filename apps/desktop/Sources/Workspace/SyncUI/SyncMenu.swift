import AppKit

extension WorkspaceWindow: NSMenuItemValidation {
    @objc func configureSync(_ sender: Any?) { syncUI.configure() }
    @objc func retrySync(_ sender: Any?) { syncUI.retry() }

    @objc func toggleSync(_ sender: Any?) {
        if syncUI.paused { syncUI.retry() } else { syncUI.pause() }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleSync(_:)):
            menuItem.title = syncUI.paused ? "동기화 재개" : "동기화 일시 정지"
            return syncUI.binding != nil
        case #selector(retrySync(_:)):
            return syncUI.binding != nil && !syncUI.paused
        default: return true
        }
    }
}
