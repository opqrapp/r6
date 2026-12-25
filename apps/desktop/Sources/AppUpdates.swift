#if R6_RELEASE
import AppKit
import Sparkle

@MainActor
final class AppUpdates: NSObject, NSMenuItemValidation {
    // Menu item targets are weak. Keep the updater alive between scheduled checks.
    static let shared = AppUpdates()
    private let controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil
    )

    func addMenuItems(to menu: NSMenu) {
        menu.addItem(withTitle: "업데이트 확인…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
                     keyEquivalent: "").target = controller
        menu.addItem(withTitle: "업데이트 자동 설치", action: #selector(toggleAutomaticUpdates(_:)),
                     keyEquivalent: "").target = self
    }

    @objc private func toggleAutomaticUpdates(_ sender: NSMenuItem) {
        controller.updater.automaticallyDownloadsUpdates.toggle()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.state = controller.updater.automaticallyDownloadsUpdates ? .on : .off
        return controller.updater.allowsAutomaticUpdates
    }
}
#endif
