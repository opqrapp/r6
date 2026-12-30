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
        try check(initial.map(\.name) == ["노트", "첫 노트", "스페이서 가이드", "스페이서 소개", "개요 작성하기", "회사에서 시작하기"])
        try check(initial.filter { $0.kind == .folder }.map(\.id) == [initial[0].id, initial[2].id])
        try check(initial[0].parent == nil && initial[2].parent == nil && initial[1].parent == initial[0].id)
        try check(initial.dropFirst(3).allSatisfy { $0.parent == initial[2].id })
        let note = try fresh.load(initial[1].id).rows
        try check(note.count == 1 && note[0].content.first?.text == "")
        try check(fresh.load(initial[3].id).rows.map(\.depth) == [0, 0, 1, 0, 1])
        try check(fresh.load(initial[4].id).rows.map(\.depth) == [0, 1, 1, 0, 0, 0])
        try check(fresh.load(initial[5].id).rows.map(\.depth) == [0, 1, 1, 0, 1, 1])
        try fresh.update(initial[2].id, name: "도움말", parent: nil)
        do {
            try fresh.createWelcomeDocument()
            throw WorkspaceStoreError.corrupt
        } catch WorkspaceStoreError.conflict {}
        try check(fresh.entries().map(\.id) == initial.map(\.id) && fresh.entries()[2].name == "도움말")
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
