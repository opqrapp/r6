import Foundation

// Preserve pause settings from older app versions. Session secrets live in the account keychain.
struct SyncLocation {
    let account: String
    var pauseKey: String { "r6.sync.paused." + account }

    @MainActor
    init(store: WorkspaceStore, binding: SyncBinding) {
        self.init(url: store.url, localID: store.id, binding: binding)
    }

    init(url: URL, localID: String, binding: SyncBinding) {
        let directory = url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        let path = directory.appendingPathComponent(url.lastPathComponent).path
        account = SyncEvent.hash([path, localID, binding.server, binding.workspace].joined(separator: "\0"))
    }

}
