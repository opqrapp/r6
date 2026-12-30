import Foundation

@MainActor
final class DesktopPrivateTabs: PrivateTabContext {
    let store: WorkspaceStore
    private weak var service: DesktopService?
    private let tabs: TabStore
    private(set) var notice: String?
    lazy var privateSync = PrivateTabSync(space: self)

    init(store: WorkspaceStore, service: DesktopService, tabs: TabStore? = nil) {
        self.store = store
        self.service = service
        self.tabs = tabs ?? service.tabs
    }

    var hasPrivateEntries: Bool {
        (try? store.existingPrivateTabStore()?.entries().isEmpty) == false
    }

    func hasOrdinaryEntry(_ id: String) throws -> Bool { try store.privateRevision(id) != nil }
    func privateOpenIDs() -> [String] { tabs.privateIDs }

    // An open, clean draft may receive updates. The editor reports unsaved changes,
    // including marked text, synchronously before returning control to the main actor.
    func checkPrivateEdits(_ id: String, automatic: Bool) throws {
        try checkTransferDrafts([id])
    }

    func checkTransferDrafts(_ ids: Set<String>) throws {
        guard service != nil, ids.isDisjoint(with: tabs.editing) else { throw SyncFailure.busy }
    }

    func privateTabUpdates() {
        service?.background[store.id]?.invalidated = true
        service?.changed = true
    }

    func displayPrivateNotice(_ message: String?, replacing previous: String?) {
        guard notice == nil || notice == previous else { return }
        notice = message
    }

    func showPrivateBackup(_ backup: String) {
        notice = "다른 기기와 변경이 겹쳐 이 Mac의 내용을 ‘\(backup)’에 보관했습니다."
    }
}
