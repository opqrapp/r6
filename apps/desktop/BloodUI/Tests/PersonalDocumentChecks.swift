#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    func checkPersonalDocuments(_ fixture: WorkspaceStore) throws {
        let root = fixture.url.deletingLastPathComponent()
        let fresh = try WorkspaceStore(url: root.appending(component: "첫 공간.r6workspace"), create: true)
        try fresh.keepLegacyPersonalDocuments()
        try check(fresh.explorerEntries().isEmpty && fresh.existingPrivateTabStore() == nil)
        try fresh.createWelcomeDocument()
        let initial = try fresh.explorerEntries()
        try check(initial.count == 1 && initial[0].name == "스페이서 소개")
        try check(fresh.load(initial[0].id).rows.map(\.depth) == [0, 1, 1, 0, 1, 1, 0])
        let collection = try fresh.create(.folder, name: "기록", parent: nil)
        let body = [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "이전 기기의 기록")])]
        let personal = try fresh.createDraft(name: "개인 문서", parent: collection.id, rows: body, saved: true)
        try check(fresh.privateTabStore().draftFolder() == nil)
        try check(fresh.explorerEntries().contains(personal))
        try check((try? fresh.transferSelection([collection])) == nil)
        try fresh.updateDraft(personal.id, name: personal.name, parent: nil)
        try check(fresh.explorerEntries().last?.parent == nil)
        try check(fresh.privateTabStore().load(personal.id).rows == body)

        let store = try WorkspaceStore(url: root.appending(component: "이전 공간.r6workspace"), create: true)
        let ordinary = try store.create(.document, name: "기록", parent: nil)
        try store.prepareDraftFolder()
        let repository = try store.privateTabStore()
        guard let folder = try repository.draftFolder() else { throw WorkspaceStoreError.corrupt }
        let legacy = try store.createDraft(name: "기록", parent: folder.id, rows: body)
        try repository.recordPrivateTab(legacy.id, PrivateTabVersion(local: legacy.revision, remote: 7))
        try store.keepLegacyPersonalDocuments()
        let visible = try store.explorerEntries()
        guard let restored = visible.first(where: { $0.id == legacy.id }) else { throw WorkspaceStoreError.corrupt }
        try check(visible.count == 2 && restored.visibility == .personal && restored.name != ordinary.name)
        try check(restored.parent == nil && repository.load(legacy.id).rows == body)
        try check(repository.pendingSavedDocuments().map(\.id) == [legacy.id])
        try check(repository.privateTabVersion(legacy.id).remote == 7)
        try check(store.entries() == [ordinary] && store.privateRevision(legacy.id) == nil)
        try store.keepLegacyPersonalDocuments()
        try check(store.explorerEntries() == visible)
    }
}
#endif
