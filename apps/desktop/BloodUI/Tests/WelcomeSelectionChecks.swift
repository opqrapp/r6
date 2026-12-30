#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    func checkWelcomeSelection(_ fixture: WorkspaceStore) throws {
        let root = fixture.url.deletingLastPathComponent()
        let store = try WorkspaceStore(url: root.appending(component: "시작 화면.r6workspace"), create: true)
        try store.createWelcomeDocument()
        let desktop = DesktopService()
        desktop.fixture = store
        let initial = try list(desktop.catalog())
        try check(initial.entries.map(\.name) == WorkspaceStore.welcomeNames)
        try check(initial.selected == initial.entries[1].id)
        let guide = initial.entries[3].id
        _ = try desktop.openDocument(guide, reload: false)
        try check(list(desktop.catalog()).selected == guide)
        let entries = try store.explorerEntries()
        try check(WorkspaceStore.welcomeOrder(entries.reversed())?.map(\.name) == WorkspaceStore.welcomeNames)
        let note = try desktop.entry(initial.selected)
        try store.update(note.id, name: note.name, parent: desktop.entry(guide).parent)
        try check(WorkspaceStore.welcomeOrder(store.explorerEntries()) == nil)
        try check(list(desktop.catalog()).selected == guide)
    }
}
#endif
